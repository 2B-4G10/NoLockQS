#!/usr/bin/env bash
# Checks that the MAINTENANCE_TOKEN secret can push to this repository, and if it can't, says why
# in GitHub's own words: no secret, a token GitHub doesn't accept (expired, revoked or mistyped),
# a token without access to this repository, or one without write access. push-updates.sh runs
# it before pushing, and the weekly update check runs it every week, so a broken token shows up
# as a failed run before an update or a new badge needs it.
#
# Expects: MAINTENANCE_TOKEN, GITHUB_REPOSITORY, GITHUB_REPOSITORY_OWNER and gh.
set -euo pipefail

help="save a fine-grained personal access token of $GITHUB_REPOSITORY_OWNER, with access to $GITHUB_REPOSITORY and Contents and Workflows set to read and write, as the MAINTENANCE_TOKEN secret (Settings > Secrets and variables > Actions), then run this workflow again"

fail() {
  echo "::error::The MAINTENANCE_TOKEN secret can't push to $GITHUB_REPOSITORY: $1. To fix it, $help."
  exit 1
}

[ -n "${MAINTENANCE_TOKEN:-}" ] || fail "there is no such secret"

if ! answer=$(GH_TOKEN="$MAINTENANCE_TOKEN" gh api "repos/$GITHUB_REPOSITORY" --jq '.permissions.push' 2>&1); then
  case "$answer" in
    *"HTTP 401"*) fail "GitHub doesn't accept the token; it has expired, been revoked or regenerated, or was saved wrongly ($answer)" ;;
    *"HTTP 404"*) fail "the token has no access to this repository; add $GITHUB_REPOSITORY to its repositories ($answer)" ;;
    *) fail "GitHub answered: $answer" ;;
  esac
fi
[ "$answer" = true ] || fail "the token can read the repository but not write to it; set Contents to read and write"
echo "MAINTENANCE_TOKEN can push to $GITHUB_REPOSITORY."
