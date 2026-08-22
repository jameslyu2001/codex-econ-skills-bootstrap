#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
MANIFEST="$SCRIPT_DIR/manifests/skills.lock.json"
TARGET_ROOT_ARG=""

usage() {
  cat <<'EOF'
Usage: ./doctor-macos.sh [--target-root PATH]

Checks all 38 manifest skills, their frontmatter, and overlay references.
EOF
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --target-root)
      [ "$#" -ge 2 ] || die "--target-root requires a path"
      TARGET_ROOT_ARG=$2
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
done

command -v python3 >/dev/null 2>&1 || die "required command not found: python3"
[ -f "$MANIFEST" ] || die "manifest not found: $MANIFEST"

expand_target_path() {
  case "$1" in
    '~') printf '%s\n' "$HOME" ;;
    '~/'*) printf '%s/%s\n' "$HOME" "${1#~/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

if [ -n "$TARGET_ROOT_ARG" ]; then
  TARGET_ROOT=$(expand_target_path "$TARGET_ROOT_ARG")
elif [ -d "$HOME/.agents/skills" ] || [ -d "$HOME/.agents" ]; then
  TARGET_ROOT="$HOME/.agents/skills"
elif [ -d "$HOME/.codex/skills" ]; then
  TARGET_ROOT="$HOME/.codex/skills"
else
  TARGET_ROOT="$HOME/.agents/skills"
fi

TARGET_ROOT=$(python3 - "$TARGET_ROOT" <<'PY'
import os
import sys
print(os.path.abspath(os.path.expanduser(sys.argv[1])))
PY
)

printf 'Checking skills under %s\n' "$TARGET_ROOT"
python3 - "$MANIFEST" "$TARGET_ROOT" <<'PY'
import ast
import json
import os
import re
import sys

manifest_path, target_root = sys.argv[1:]
with open(manifest_path, "r", encoding="utf-8-sig") as handle:
    manifest = json.load(handle)
skills = manifest.get("skills")
if not isinstance(skills, list) or len(skills) != 38:
    raise SystemExit("manifest must contain exactly 38 skills")
names = [item.get("name") for item in skills]
if len(names) != len(set(names)):
    raise SystemExit("manifest contains duplicate skill names")

def frontmatter(path):
    with open(path, "r", encoding="utf-8-sig") as handle:
        lines = handle.read().replace("\r\n", "\n").splitlines()
    if not lines or lines[0].strip() != "---":
        return None, None, "missing YAML frontmatter"
    try:
        closing = next(i for i in range(1, len(lines)) if lines[i].strip() == "---")
    except StopIteration:
        return None, None, "unterminated YAML frontmatter"
    values = {}
    for line in lines[1:closing]:
        match = re.match(r"^(name|description):\s*(.*)$", line)
        if not match:
            continue
        value = match.group(2).strip()
        try:
            value = ast.literal_eval(value)
        except Exception:
            value = value.strip("'\"")
        values[match.group(1)] = value
    return values.get("name"), values.get("description"), None

ok = 0
missing = 0
invalid = 0
for item in skills:
    name = item["name"]
    skill_dir = os.path.join(target_root, name)
    skill_file = os.path.join(skill_dir, "SKILL.md")
    problems = []
    if not os.path.isdir(skill_dir) or not os.path.isfile(skill_file):
        print("MISSING  " + name)
        missing += 1
        continue
    actual_name, description, error = frontmatter(skill_file)
    if error:
        problems.append(error)
    if actual_name != name:
        problems.append("frontmatter name is %r" % actual_name)
    if not isinstance(description, str) or not description.strip():
        problems.append("frontmatter description is missing")
    if item.get("install_mode") == "original-overlay":
        refs = item.get("reference_files")
        if not isinstance(refs, list) or not refs:
            problems.append("manifest reference_files is missing")
        else:
            for ref in refs:
                target = os.path.join(skill_dir, *ref["target_path"].split("/"))
                if not os.path.isfile(target):
                    problems.append("missing " + ref["target_path"])
    if problems:
        print("INVALID  %s: %s" % (name, "; ".join(problems)))
        invalid += 1
    else:
        print("OK       " + name)
        ok += 1

print("Summary: %d OK, %d missing, %d invalid, 38 expected" % (ok, missing, invalid))
if ok != 38:
    raise SystemExit(1)
PY

