#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
MANIFEST="$SCRIPT_DIR/manifests/skills.lock.json"
DRY_RUN=0
FORCE=0
TARGET_ROOT_ARG=""
TEMP_ROOT=""
ACTIVE_DEST=""
ACTIVE_BACKUP=""
ACTIVE_INCOMING=""

usage() {
  cat <<'EOF'
Usage: ./install-macos.sh [--target-root PATH] [--dry-run] [--force]

Installs the 38 pinned skills from manifests/skills.lock.json.

Options:
  --target-root PATH  Install into PATH instead of automatic detection.
  --dry-run           Fetch, stage, and compare without changing the target.
  --force             Back up and replace conflicting installed skills.
  -h, --help          Show this help.
EOF
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  if [ -n "$ACTIVE_INCOMING" ] && [ -e "$ACTIVE_INCOMING" ]; then
    rm -rf -- "$ACTIVE_INCOMING"
  fi
  if [ -n "$ACTIVE_BACKUP" ] && [ -e "$ACTIVE_BACKUP" ] && [ -n "$ACTIVE_DEST" ] && [ ! -e "$ACTIVE_DEST" ]; then
    mv -- "$ACTIVE_BACKUP" "$ACTIVE_DEST" 2>/dev/null || true
  fi
  if [ -n "$TEMP_ROOT" ] && [ -d "$TEMP_ROOT" ]; then
    rm -rf -- "$TEMP_ROOT"
  fi
}

on_signal() {
  trap - EXIT HUP INT TERM
  cleanup
  exit 130
}

trap cleanup EXIT
trap on_signal HUP INT TERM

while [ "$#" -gt 0 ]; do
  case "$1" in
    --target-root)
      [ "$#" -ge 2 ] || die "--target-root requires a path"
      TARGET_ROOT_ARG=$2
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --force)
      FORCE=1
      shift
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

for command_name in git python3 mktemp cp diff awk; do
  command -v "$command_name" >/dev/null 2>&1 || die "required command not found: $command_name"
done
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

TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/codex-skills.XXXXXX")
UPSTREAMS_TSV="$TEMP_ROOT/upstreams.tsv"
SKILLS_TSV="$TEMP_ROOT/skills.tsv"
REFERENCES_TSV="$TEMP_ROOT/references.tsv"

python3 - "$MANIFEST" "$UPSTREAMS_TSV" "$SKILLS_TSV" "$REFERENCES_TSV" <<'PY'
import json
import re
import sys
from pathlib import PurePosixPath

manifest_path, upstreams_path, skills_path, references_path = sys.argv[1:]
with open(manifest_path, "r", encoding="utf-8-sig") as handle:
    data = json.load(handle)

def fail(message):
    raise SystemExit("manifest error: " + message)

def text(value, label):
    if not isinstance(value, str) or not value or any(c in value for c in "\t\r\n"):
        fail(label + " must be a non-empty single-line string")
    return value

def relative_path(value, label):
    value = text(value, label)
    if "\\" in value:
        fail(label + " must use POSIX separators")
    path = PurePosixPath(value)
    if path.is_absolute() or any(part in ("", ".", "..") for part in path.parts):
        fail(label + " must be a safe relative path")
    return value

upstreams = data.get("upstreams")
skills = data.get("skills")
if not isinstance(upstreams, dict) or not upstreams:
    fail("upstreams must be a non-empty object")
if not isinstance(skills, list) or len(skills) != 38:
    fail("skills must contain exactly 38 entries")

upstream_rows = []
for index, (key, item) in enumerate(upstreams.items(), 1):
    text(key, "upstream key")
    if not isinstance(item, dict):
        fail("upstream %s must be an object" % key)
    repository = text(item.get("repository"), "%s.repository" % key)
    commit = text(item.get("commit"), "%s.commit" % key)
    if not re.fullmatch(r"[0-9a-fA-F]{40}", commit):
        fail("%s.commit must be a full 40-character Git commit" % key)
    text(item.get("license_spdx"), "%s.license_spdx" % key)
    text(item.get("license_status"), "%s.license_status" % key)
    match = re.search(r"github\.com[/:]([^/]+)/([^/]+?)(?:\.git)?$", repository)
    origin = "%s/%s" % match.groups() if match else key
    upstream_rows.append((str(index), key, repository, commit.lower(), origin))

seen = set()
skill_rows = []
reference_rows = []
for item in skills:
    if not isinstance(item, dict):
        fail("each skill must be an object")
    name = text(item.get("name"), "skill.name")
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]*", name):
        fail("invalid skill name: %s" % name)
    if name in seen:
        fail("duplicate skill name: %s" % name)
    seen.add(name)
    upstream = text(item.get("upstream"), "%s.upstream" % name)
    if upstream not in upstreams:
        fail("%s references unknown upstream %s" % (name, upstream))
    source_path = relative_path(item.get("source_path"), "%s.source_path" % name)
    mode = text(item.get("install_mode"), "%s.install_mode" % name)
    if mode not in ("upstream-fetch", "original-overlay"):
        fail("unsupported install mode for %s: %s" % (name, mode))
    overlay_path = ""
    refs = item.get("reference_files", [])
    if mode == "original-overlay":
        overlay_path = relative_path(item.get("overlay_path"), "%s.overlay_path" % name)
        if not isinstance(refs, list) or not refs:
            fail("%s must declare reference_files" % name)
    elif refs:
        fail("%s may only declare reference_files in original-overlay mode" % name)
    for ref in refs:
        if not isinstance(ref, dict):
            fail("%s.reference_files entries must be objects" % name)
        source = relative_path(ref.get("source_path"), "%s reference source_path" % name)
        target = relative_path(ref.get("target_path"), "%s reference target_path" % name)
        if not target.startswith("references/"):
            fail("%s reference target must be below references/" % name)
        reference_rows.append((name, source, target))
    origin_item = upstreams[upstream]["repository"]
    match = re.search(r"github\.com[/:]([^/]+)/([^/]+?)(?:\.git)?$", origin_item)
    origin = "%s/%s" % match.groups() if match else upstream
    skill_rows.append((name, upstream, source_path, mode, overlay_path or "-", origin))

for output_path, rows in (
    (upstreams_path, upstream_rows),
    (skills_path, skill_rows),
    (references_path, reference_rows),
):
    with open(output_path, "w", encoding="utf-8", newline="\n") as handle:
        for row in rows:
            handle.write("\t".join(row) + "\n")
PY

printf 'Target: %s\n' "$TARGET_ROOT"
if [ "$DRY_RUN" -eq 1 ]; then
  while IFS="$(printf '\t')" read -r name upstream source_path install_mode overlay_path origin; do
    printf '[DRY RUN] %s <= %s:%s\n' "$name" "$upstream" "$source_path"
  done < "$SKILLS_TSV"
  printf 'Dry run complete; no files were changed.\n'
  exit 0
fi

printf 'Fetching 7 pinned upstream repositories...\n'
mkdir -p "$TEMP_ROOT/repos" "$TEMP_ROOT/staged"

TAB=$(printf '\t')
while IFS="$TAB" read -r repo_index upstream_key repository commit origin; do
  repo_dir="$TEMP_ROOT/repos/$repo_index"
  printf '  FETCH %-28s %.12s\n' "$upstream_key" "$commit"
  git clone --quiet --no-checkout --filter=blob:none "$repository" "$repo_dir"
  if ! git -C "$repo_dir" cat-file -e "$commit^{commit}" 2>/dev/null; then
    git -C "$repo_dir" fetch --quiet --depth 1 origin "$commit"
  fi
  git -C "$repo_dir" checkout --quiet --detach "$commit"
  actual_commit=$(git -C "$repo_dir" rev-parse HEAD)
  [ "$actual_commit" = "$commit" ] || die "$upstream_key resolved to $actual_commit instead of $commit"
done < "$UPSTREAMS_TSV"

repo_dir_for() {
  repo_index=$(awk -F '\t' -v wanted="$1" '$2 == wanted { print $1; exit }' "$UPSTREAMS_TSV")
  [ -n "$repo_index" ] || die "no checkout found for upstream: $1"
  printf '%s/repos/%s\n' "$TEMP_ROOT" "$repo_index"
}

reject_symlinks() {
  candidate=$1
  if [ -L "$candidate" ]; then
    die "symbolic links are not allowed in install sources: $candidate"
  fi
  if [ -d "$candidate" ] && [ -n "$(find "$candidate" -type l -print -quit)" ]; then
    die "symbolic links are not allowed in install sources: $candidate"
  fi
}

rewrite_frontmatter() {
  python3 - "$1" "$2" "$3" <<'PY'
import ast
import json
import re
import sys

path, skill_name, origin = sys.argv[1:]
with open(path, "r", encoding="utf-8-sig") as handle:
    raw = handle.read().replace("\r\n", "\n").replace("\r", "\n")

lines = raw.splitlines()
metadata = []
body = lines
if lines and lines[0].strip() == "---":
    try:
        closing = next(i for i in range(1, len(lines)) if lines[i].strip() == "---")
    except StopIteration:
        raise SystemExit("invalid YAML frontmatter in %s" % path)
    metadata = lines[1:closing]
    body = lines[closing + 1:]

description = ""
for index, line in enumerate(metadata):
    match = re.match(r"^description:\s*(.*)$", line)
    if not match:
        continue
    value = match.group(1).strip()
    if value in ("|", ">", "|-", ">-"):
        parts = []
        for continuation in metadata[index + 1:]:
            if continuation and not continuation[0].isspace():
                break
            if continuation.strip():
                parts.append(continuation.strip())
        description = " ".join(parts)
    else:
        try:
            parsed = ast.literal_eval(value)
            description = parsed if isinstance(parsed, str) else value
        except Exception:
            description = value.strip("'\"")
    break

if not description:
    for line in body:
        candidate = line.strip()
        if candidate and not candidate.startswith(("#", "```", "---")):
            description = candidate
            break
if not description:
    description = "Pinned external workflow for Codex."
description = re.sub(r"\s+", " ", description).strip()
prefix = "Codex-adapted external workflow from %s." % origin
if not description.startswith(prefix):
    description = prefix + " " + description

filtered = []
skip_indented = False
for line in metadata:
    if re.match(r"^(name|description):", line):
        skip_indented = True
        continue
    if skip_indented and (not line or line[0].isspace()):
        continue
    skip_indented = False
    filtered.append(line)

new_metadata = ["name: " + skill_name, "description: " + json.dumps(description, ensure_ascii=False)]
new_metadata.extend(filtered)
result = "---\n" + "\n".join(new_metadata) + "\n---\n"
if body:
    result += "\n".join(body).lstrip("\n") + "\n"
with open(path, "w", encoding="utf-8", newline="\n") as handle:
    handle.write(result)
PY
}

validate_frontmatter() {
  python3 - "$1" "$2" <<'PY'
import ast
import re
import sys

path, expected = sys.argv[1:]
with open(path, "r", encoding="utf-8-sig") as handle:
    lines = handle.read().replace("\r\n", "\n").splitlines()
if not lines or lines[0].strip() != "---":
    raise SystemExit("missing YAML frontmatter: " + path)
try:
    closing = next(i for i in range(1, len(lines)) if lines[i].strip() == "---")
except StopIteration:
    raise SystemExit("unterminated YAML frontmatter: " + path)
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
if values.get("name") != expected:
    raise SystemExit("frontmatter name mismatch in %s" % path)
if not isinstance(values.get("description"), str) or not values["description"].strip():
    raise SystemExit("frontmatter description is missing in %s" % path)
PY
}

printf 'Staging 38 skills...\n'
while IFS="$TAB" read -r name upstream source_path install_mode overlay_path origin; do
  repo_dir=$(repo_dir_for "$upstream")
  staged="$TEMP_ROOT/staged/$name"
  mkdir -p "$staged"

  if [ "$install_mode" = "upstream-fetch" ]; then
    source="$repo_dir/$source_path"
    [ -e "$source" ] || die "$name source not found at pinned commit: $source_path"
    reject_symlinks "$source"
    if [ -d "$source" ]; then
      cp -R "$source"/. "$staged"/
    else
      cp "$source" "$staged/SKILL.md"
    fi
    [ -f "$staged/SKILL.md" ] || die "$name source does not contain SKILL.md"
    rewrite_frontmatter "$staged/SKILL.md" "$name" "$origin"
  else
    overlay="$SCRIPT_DIR/$overlay_path"
    [ -d "$overlay" ] || die "$name overlay not found: $overlay_path"
    reject_symlinks "$overlay"
    cp -R "$overlay"/. "$staged"/
    [ -f "$staged/SKILL.md" ] || die "$name overlay does not contain SKILL.md"

    while IFS="$TAB" read -r ref_name ref_source ref_target; do
      [ "$ref_name" = "$name" ] || continue
      source="$repo_dir/$ref_source"
      target="$staged/$ref_target"
      [ -e "$source" ] || die "$name reference not found at pinned commit: $ref_source"
      reject_symlinks "$source"
      mkdir -p "$(dirname -- "$target")"
      if [ -d "$source" ]; then
        cp -R "$source" "$target"
      else
        cp "$source" "$target"
      fi
    done < "$REFERENCES_TSV"
  fi
  validate_frontmatter "$staged/SKILL.md" "$name"
done < "$SKILLS_TSV"

conflicts=0
changes=0
unchanged=0
while IFS="$TAB" read -r name upstream source_path install_mode overlay_path origin; do
  staged="$TEMP_ROOT/staged/$name"
  destination="$TARGET_ROOT/$name"
  if [ -e "$destination" ]; then
    if [ -d "$destination" ] && diff -qr "$staged" "$destination" >/dev/null 2>&1; then
      printf '  UNCHANGED %s\n' "$name"
      unchanged=$((unchanged + 1))
    elif [ "$FORCE" -eq 1 ]; then
      printf '  REPLACE   %s\n' "$name"
      changes=$((changes + 1))
    else
      printf '  CONFLICT  %s\n' "$name" >&2
      conflicts=$((conflicts + 1))
    fi
  else
    printf '  INSTALL   %s\n' "$name"
    changes=$((changes + 1))
  fi
done < "$SKILLS_TSV"

if [ "$conflicts" -gt 0 ]; then
  die "$conflicts conflicting skill(s) found; rerun with --force to back up and replace them"
fi

if [ "$changes" -eq 0 ]; then
  printf 'All 38 skills are already identical; nothing changed.\n'
  exit 0
fi

mkdir -p "$TARGET_ROOT"
BACKUP_ROOT="$(dirname -- "$TARGET_ROOT")/skill-backups/$(date -u +%Y%m%dT%H%M%SZ)-$$"
backups=0

while IFS="$TAB" read -r name upstream source_path install_mode overlay_path origin; do
  staged="$TEMP_ROOT/staged/$name"
  destination="$TARGET_ROOT/$name"
  if [ -d "$destination" ] && diff -qr "$staged" "$destination" >/dev/null 2>&1; then
    continue
  fi

  incoming="$TARGET_ROOT/.$name.install.$$"
  [ ! -e "$incoming" ] || die "temporary install path already exists: $incoming"
  cp -R "$staged" "$incoming"
  ACTIVE_INCOMING="$incoming"
  ACTIVE_DEST="$destination"
  ACTIVE_BACKUP=""

  if [ -e "$destination" ]; then
    mkdir -p "$BACKUP_ROOT"
    backup="$BACKUP_ROOT/$name"
    [ ! -e "$backup" ] || die "backup path already exists: $backup"
    mv -- "$destination" "$backup"
    ACTIVE_BACKUP="$backup"
    backups=$((backups + 1))
  fi

  if ! mv -- "$incoming" "$destination"; then
    if [ -n "$ACTIVE_BACKUP" ] && [ -e "$ACTIVE_BACKUP" ] && [ ! -e "$destination" ]; then
      mv -- "$ACTIVE_BACKUP" "$destination" || true
    fi
    die "failed to install $name"
  fi
  ACTIVE_DEST=""
  ACTIVE_BACKUP=""
  ACTIVE_INCOMING=""
done < "$SKILLS_TSV"

printf 'Installed 38 skills into %s (%s changed, %s unchanged).\n' "$TARGET_ROOT" "$changes" "$unchanged"
if [ "$backups" -gt 0 ]; then
  printf 'Backed up %s replaced skill(s) under %s\n' "$backups" "$BACKUP_ROOT"
fi
