#!/usr/bin/env bash
# Prepares a release of the updates that check-updates.sh found: bumps the version, sets the
# README's release badge to it and writes its CHANGELOG.md section, whose bullets list the updates.
# Android CI then publishes it on GitHub and in the Xposed Modules Repository, as it does any new
# version on main.
#
#   .github/scripts/bump-version.sh "<name>|<old>|<new>" ... [-- "<note>" ...]
#
# Each update is "<name>|<old version>|<new version>"; each note after "--" (a new API level, say)
# becomes a line of a note under the list.
#
# The version is bumped only when it has been released (its tag exists): "2.10" becomes "2.11" and
# versionCode goes up by one. A version that is not released yet (its release failed, or a person
# bumped it and it is still on its way) keeps its number, and the updates are added to its section,
# so a version is never skipped.
#
# Expects: the repository's root as the working directory, gh with GH_TOKEN and GH_REPO (or
# GITHUB_REPOSITORY), GNU sed and awk, and python3. Leaves the changes unstaged.
set -euo pipefail

MODULE_PROP=app/src/main/resources/META-INF/xposed/module.prop
CHANGELOG=CHANGELOG.md
README=README.md
repo=${GH_REPO:-${GITHUB_REPOSITORY:-2B-4G10/NoLockQS}}

updates=()
notes=()
while [ $# -gt 0 ]; do
  if [ "$1" = -- ]; then shift; notes=("$@"); break; fi
  updates+=("$1")
  shift
done
if [ ${#updates[@]} -eq 0 ]; then
  echo "bump-version.sh: no updates given" >&2
  exit 1
fi

prop() { sed -n "s/^$1=//p" "$MODULE_PROP" | tr -d '[:space:]'; }
version=$(prop version)
code=$(prop versionCode)
if ! [[ $version =~ ^[0-9]+\.[0-9]+$ ]] || ! [[ $code =~ ^[0-9]+$ ]]; then
  echo "::error::module.prop has version \"$version\" and versionCode \"$code\"; expected <major>.<minor> and a number."
  exit 1
fi

# A tag that can't be looked up (the API is down) must not count as "not released": that would
# leave the version as it is and Android CI would find it released already. Only a clean 404 does.
if out=$(gh api "repos/$repo/git/ref/tags/v$version" 2>&1); then
  released=true
elif grep -q 'HTTP 404' <<< "$out"; then
  released=false
else
  echo "::error::Could not check whether v$version is released: $out"
  exit 1
fi

if [ "$released" = true ]; then
  new_version="${version%%.*}.$(( ${version#*.} + 1 ))"
  new_code=$(( code + 1 ))
  sed -i -e "s/^version=.*/version=$new_version/" -e "s/^versionCode=.*/versionCode=$new_code/" "$MODULE_PROP"
  echo "Version: $version ($code) -> $new_version ($new_code)"
else
  new_version=$version
  new_code=$code
  echo "Version: v$version is not released yet, so it stays and takes these updates too."
fi

# README badge, in the form Android CI and readme-badge.yml check. The Arabic and Chinese READMEs
# carry the same badge and follow along.
sed -i -E "s#(https://img\.shields\.io/badge/release-v)[0-9][0-9.-]*-#\1${new_version//-/--}-#" \
  "$README" README.ar.md README.zh-CN.md
if ! grep -qF "https://img.shields.io/badge/release-v${new_version//-/--}-" "$README"; then
  echo "::error::Could not set the README release badge to v$new_version."
  exit 1
fi

# The bullets: "**Gradle** 9.9.3 → 9.10.0".
bullets=""
for update in "${updates[@]}"; do
  IFS='|' read -r name old new <<< "$update"
  bullets+="- **$name** $old → $new"$'\n'
done
note=""
if [ ${#notes[@]} -gt 0 ]; then
  note=$'> [!NOTE]\n'
  for line in "${notes[@]}"; do note+="> $line"$'\n'; done
fi

section_file=$(mktemp)
trap 'rm -f "$section_file"' EXIT
if [ -z "$(.github/scripts/changelog.sh "$new_version")" ]; then
  # A new section, above the newest one.
  {
    echo "## v$new_version · $(date -u +%F)"
    echo
    echo "> A maintenance release that keeps NoLockQS on the newest toolchain and libraries."
    echo
    echo "### 🧹 Under the hood"
    echo
    printf '%s' "$bullets"
    if [ -n "$note" ]; then echo; printf '%s' "$note"; fi
    echo
  } > "$section_file"
  awk -v file="$section_file" '
    !done && /^## / { while ((getline line < file) > 0) print line; done = 1 }
    { print }
    END { if (!done) { print ""; while ((getline line < file) > 0) print line } }
  ' "$CHANGELOG" > "$CHANGELOG.new"
  mv "$CHANGELOG.new" "$CHANGELOG"
else
  # The unreleased version's section: the updates go after the last bullet of its "Under the hood"
  # group (added at the section's end if it has none), and the note at the section's end.
  printf '%s' "$bullets" > "$section_file"
  HEAD="## v$new_version" BULLETS="$section_file" NOTE="$note" python3 - "$CHANGELOG" <<'PY'
import os, sys
path = sys.argv[1]
lines = open(path, encoding="utf-8").read().split("\n")
head, note = os.environ["HEAD"], os.environ["NOTE"]
bullets = open(os.environ["BULLETS"], encoding="utf-8").read().rstrip("\n").split("\n")
def is_heading(line):
    return line[:len(head)] == head and line[len(head):len(head) + 1] in ("", " ", ":")
start = next(i for i, line in enumerate(lines) if is_heading(line))
end = next((i for i in range(start + 1, len(lines)) if lines[i].startswith("## ")), len(lines))
while end > start + 1 and not lines[end - 1].strip():
    end -= 1  # the section's last line of content is lines[end - 1]
hood = next((i for i in range(start + 1, end)
             if lines[i].startswith("### ") and "Under the hood" in lines[i]), None)
if note:
    lines[end:end] = [""] + note.rstrip("\n").split("\n")
if hood is None:
    lines[end:end] = ["", "### 🧹 Under the hood", ""] + bullets
else:
    group_end = next((i for i in range(hood + 1, end) if lines[i].startswith("### ")), end)
    last = max((i for i in range(hood + 1, group_end) if lines[i].startswith("- ")), default=None)
    if last is None:
        lines[hood + 1:hood + 1] = [""] + bullets
    else:
        lines[last + 1:last + 1] = bullets
open(path, "w", encoding="utf-8").write("\n".join(lines))
PY
fi

echo "version=$new_version" >> "${GITHUB_OUTPUT:-/dev/null}"
echo "Release notes for v$new_version:"
.github/scripts/changelog.sh "$new_version"
