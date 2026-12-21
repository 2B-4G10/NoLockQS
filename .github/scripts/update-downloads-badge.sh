#!/usr/bin/env bash
# Sets the README's downloads badge to the total downloads of every release asset, here and in the
# Xposed Modules Repository (the same APKs; Vector's Store downloads from there), and commits the
# change if the number shown moved. The badge stays a static shields.io badge: dynamic ones that
# ask the GitHub API through shields.io often fail to load, most visibly in the GitHub mobile app.
# The number is rounded like shields.io does (987, 1.7k, 12k, 1.2M), so a commit only happens
# every hundred downloads or so, not on every download.
# Old releases get deleted to keep the lists short; their downloads are kept in BASELINE, a file
# holding one whole number that is added to the total. Add a deleted release's downloads to it.
#
# Expects: a checkout of main with the commit author set, gh with a token that can read releases.
set -euo pipefail

REPOS=("$GITHUB_REPOSITORY" "Xposed-Modules-Repo/io.github.i2b4g10.nolockqs")
README=README.md
# The Arabic and Chinese READMEs show the same badge.
READMES=("$README" README.ar.md README.zh-CN.md)
BASELINE=.github/downloads-baseline
BADGE_RE='https://img\.shields\.io/badge/downloads-[^-]*-'

total=0
for repo in "${REPOS[@]}"; do
  count=0
  for page in $(seq 1 50); do
    # One line per page: how many releases it holds and their downloads.
    read -r n sum < <(gh api "repos/$repo/releases?per_page=100&page=$page" \
      --jq '"\(length) \([.[].assets[].download_count] | add // 0)"')
    count=$((count + sum))
    [ "$n" -lt 100 ] && break
  done
  echo "$repo: $count downloads"
  total=$((total + count))
done
baseline=0
if [ -f "$BASELINE" ]; then
  baseline=$(tr -d '[:space:]' < "$BASELINE")
  if ! [[ "$baseline" =~ ^[0-9]+$ ]]; then
    echo "::error file=$BASELINE::$BASELINE must hold one whole number, the downloads of deleted releases."
    exit 1
  fi
fi
echo "Deleted releases: $baseline downloads"
total=$((total + baseline))
echo "Total: $total downloads"

# shields.io's metric format: one decimal below ten of a unit, none above, no trailing .0.
metric() {
  local n=$1 unit div=0
  if [ "$n" -lt 1000 ]; then echo "$n"; return; fi
  for unit in k M G; do
    div=$((div ? div * 1000 : 1000))
    if [ "$n" -lt $((div * 1000)) ] || [ "$unit" = G ]; then break; fi
  done
  if [ "$n" -lt $((div * 10)) ]; then
    awk -v n="$n" -v d="$div" -v u="$unit" 'BEGIN { s = sprintf("%.1f", int(n / d * 10) / 10); sub(/\.0$/, "", s); print s u }'
  else
    echo "$((n / div))$unit"
  fi
}
shown=$(metric "$total")

if ! grep -qE "$BADGE_RE" "$README"; then
  echo "::error file=$README::The README has no downloads badge (https://img.shields.io/badge/downloads-<count>-...)."
  exit 1
fi
sed -i -E "s#${BADGE_RE}#https://img.shields.io/badge/downloads-${shown}-#" "${READMES[@]}"

if git diff --quiet -- "${READMES[@]}"; then
  echo "The badge already shows $shown."
  echo "updated=false" >> "${GITHUB_OUTPUT:-/dev/null}"
  exit 0
fi
git commit -q -m "README: $shown downloads" -- "${READMES[@]}"
echo "The badge now shows $shown."
echo "updated=true" >> "${GITHUB_OUTPUT:-/dev/null}"
