#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)
MANIFEST="$REPO_ROOT/manifests/skills.lock.json"
INSTALLER="$REPO_ROOT/install-macos.sh"
DOCTOR="$REPO_ROOT/doctor-macos.sh"

die() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

command -v bash >/dev/null 2>&1 || die "bash is required"
command -v python3 >/dev/null 2>&1 || die "python3 is required"

for file in "$INSTALLER" "$DOCTOR" "$MANIFEST"; do
  [ -f "$file" ] || die "missing required file: $file"
done

bash -n "$INSTALLER"
bash -n "$DOCTOR"
bash -n "$0"

python3 - "$REPO_ROOT" "$MANIFEST" "$INSTALLER" "$DOCTOR" "$0" <<'PY'
import ast
import json
import os
import re
import sys
from pathlib import PurePosixPath

repo_root, manifest_path, installer_path, doctor_path, check_path = sys.argv[1:]

def fail(message):
    raise SystemExit("FAIL: " + message)

def safe_relative(value, label):
    if not isinstance(value, str) or not value or "\\" in value:
        fail(label + " must be a non-empty POSIX relative path")
    path = PurePosixPath(value)
    if path.is_absolute() or any(part in ("", ".", "..") for part in path.parts):
        fail(label + " is unsafe: " + value)

with open(manifest_path, "r", encoding="utf-8-sig") as handle:
    manifest = json.load(handle)

upstreams = manifest.get("upstreams")
skills = manifest.get("skills")
if not isinstance(upstreams, dict) or len(upstreams) != 7:
    fail("manifest must contain exactly 7 upstream repositories")
if not isinstance(skills, list) or len(skills) != 38:
    fail("manifest must contain exactly 38 skills")

for key, item in upstreams.items():
    if not isinstance(item, dict):
        fail("upstream %s is not an object" % key)
    if not re.fullmatch(r"[0-9a-fA-F]{40}", str(item.get("commit", ""))):
        fail("upstream %s is not pinned to a full commit" % key)
    if not isinstance(item.get("repository"), str) or not item["repository"].startswith("https://github.com/"):
        fail("upstream %s repository is not an HTTPS GitHub URL" % key)
    if not item.get("license_spdx") or not item.get("license_status"):
        fail("upstream %s lacks license metadata" % key)

seen = set()
overlay_count = 0
reference_count = 0
for item in skills:
    name = item.get("name")
    if not isinstance(name, str) or not re.fullmatch(r"[a-z0-9][a-z0-9-]*", name):
        fail("invalid skill name: %r" % name)
    if name in seen:
        fail("duplicate skill name: " + name)
    seen.add(name)
    if item.get("upstream") not in upstreams:
        fail("%s references an unknown upstream" % name)
    safe_relative(item.get("source_path"), name + ".source_path")
    mode = item.get("install_mode")
    if mode == "upstream-fetch":
        if item.get("reference_files"):
            fail("%s unexpectedly declares reference_files" % name)
    elif mode == "original-overlay":
        overlay_count += 1
        safe_relative(item.get("overlay_path"), name + ".overlay_path")
        overlay_dir = os.path.join(repo_root, *item["overlay_path"].split("/"))
        skill_file = os.path.join(overlay_dir, "SKILL.md")
        if not os.path.isfile(skill_file):
            fail("overlay SKILL.md missing for " + name)
        refs = item.get("reference_files")
        if not isinstance(refs, list) or not refs:
            fail("overlay %s has no reference_files" % name)
        for ref in refs:
            safe_relative(ref.get("source_path"), name + " reference source")
            safe_relative(ref.get("target_path"), name + " reference target")
            if not ref["target_path"].startswith("references/"):
                fail("%s reference target is outside references/" % name)
            reference_count += 1
        with open(skill_file, "r", encoding="utf-8-sig") as handle:
            lines = handle.read().replace("\r\n", "\n").splitlines()
        if not lines or lines[0].strip() != "---":
            fail("overlay frontmatter missing for " + name)
        try:
            closing = next(i for i in range(1, len(lines)) if lines[i].strip() == "---")
        except StopIteration:
            fail("overlay frontmatter is unterminated for " + name)
        values = {}
        for line in lines[1:closing]:
            match = re.match(r"^(name|description):\s*(.*)$", line)
            if match:
                value = match.group(2).strip()
                try:
                    value = ast.literal_eval(value)
                except Exception:
                    value = value.strip("'\"")
                values[match.group(1)] = value
        if values.get("name") != name:
            fail("overlay name mismatch for " + name)
        if not isinstance(values.get("description"), str) or not values["description"].strip():
            fail("overlay description missing for " + name)
    else:
        fail("unsupported install_mode for %s: %r" % (name, mode))

if overlay_count != 5:
    fail("expected 5 overlays, found %d" % overlay_count)
if reference_count != 7:
    fail("expected 7 reference files, found %d" % reference_count)

for path in (installer_path, doctor_path, check_path):
    with open(path, "rb") as handle:
        content = handle.read()
    if b"\r\n" in content:
        fail(os.path.basename(path) + " contains CRLF line endings")
    text = content.decode("utf-8")
    banned = (
        r"\bdeclare\s+-A\b",
        r"\bmapfile\b",
        r"\breadarray\b",
        r"\bcoproc\b",
        r"\$\{[^}]+,,[^}]*\}",
    )
    for pattern in banned:
        if re.search(pattern, text):
            fail(os.path.basename(path) + " uses a Bash 4+ construct: " + pattern)

with open(installer_path, "r", encoding="utf-8") as handle:
    installer = handle.read()
for token in (
    "--target-root", "--dry-run", "--force", "skills.lock.json",
    "git clone", "reference_files", ".agents/skills", ".codex/skills",
    "skill-backups", "trap cleanup EXIT",
):
    if token not in installer:
        fail("installer is missing required behavior marker: " + token)

with open(doctor_path, "r", encoding="utf-8") as handle:
    doctor = handle.read()
if "38 expected" not in doctor or "reference_files" not in doctor:
    fail("doctor does not validate all 38 entries and overlay references")

print("PASS: 38 skills, 7 pinned upstreams, 5 overlays, and 7 reference files validated")
print("PASS: macOS scripts parse and avoid known Bash 4+ constructs")
PY

"$INSTALLER" --help >/dev/null
"$DOCTOR" --help >/dev/null
printf 'PASS: command-line help checks completed\n'
