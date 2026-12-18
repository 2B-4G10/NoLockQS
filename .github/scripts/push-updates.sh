#!/usr/bin/env bash
# Pushes the commit that check-updates.sh or update-downloads-badge.sh made to main, with the
# workflow's own token from GH_TOKEN, given to git for each call only (never saved in .git/config,
# where the builds before this could read it). No personal access token is
# needed: main has no branch protection, and an update never changes .github/workflows (the
# workflow's token can't push such a change). A push made with the workflow's token starts no
# workflow, so this script starts the ones a push to main would:
# - Android CI when the commit changes anything it builds. It releases a version that module.prop
#   bumped (an update commit from check-updates.sh always bumps it) and brings the Xposed Modules
#   Repository up to date.
# - The Xposed Modules Repository workflow when only documentation changed (README badge).
# - The AI-traces check every time.
#
# Expects: the commit on top of main (made by the repository owner), GH_TOKEN with contents and
# actions write, and gh.
set -euo pipefail

auth=$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 -w0)
remote() { git -c http.extraheader="AUTHORIZATION: basic $auth" "$@"; }

title=$(git log -1 --format=%s)
pushed=false
# main can move while the builds run, so the commit goes on its newest state, up to three times.
for _ in 1 2 3; do
  remote pull -q --rebase origin main
  if remote push -q origin HEAD:main; then
    pushed=true
    break
  fi
  echo "main moved; trying again."
done
if [ "$pushed" != true ]; then
  echo "::error::Could not push the updates to main."
  exit 1
fi
echo "Pushed: $title ($(git rev-parse --short HEAD))"

# The same paths Android CI ignores and xposed-modules-repo.yml takes on a push.
builds=false
while read -r file; do
  case "$file" in
    *.md | LICENSE | LICENSES/* | .github/assets/* | .github/FUNDING.yml) ;;
    *) builds=true ;;
  esac
done < <(git diff --name-only HEAD~1 HEAD)

start() {
  if gh workflow run "$1" --ref main; then
    echo "Started $1 on main."
  else
    echo "::error::Could not start $1 on main; run it from the Actions tab."
    failed=true
  fi
}
failed=false
if [ "$builds" = true ]; then start android.yml; else start xposed-modules-repo.yml; fi
start repo-checks.yml
[ "$failed" = false ]
