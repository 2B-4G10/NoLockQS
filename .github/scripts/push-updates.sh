#!/usr/bin/env bash
# Pushes the commit that check-updates.sh or update-downloads-badge.sh made to main, with the
# MAINTENANCE_TOKEN secret: a fine-grained personal access token of the repository owner with
# Contents and Workflows set to read and write. A push made with it, unlike one made with the
# workflow's own token, starts the workflows that run on main: Android CI (which builds it and
# brings the Xposed Modules Repository up to date, but releases only a version that module.prop
# bumped) and the AI-traces check. The Workflows permission lets an update change files in
# .github/workflows too.
# It runs in a step of its own, after the builds, so that Gradle and its plugins never see the token.
#
# Expects: the commit on top of main (made by the repository owner), MAINTENANCE_TOKEN and gh.
set -euo pipefail

TOKEN_HELP="save a fine-grained personal access token of $GITHUB_REPOSITORY_OWNER, with access to $GITHUB_REPOSITORY and Contents and Workflows set to read and write, as the MAINTENANCE_TOKEN secret"

if [ -z "${MAINTENANCE_TOKEN:-}" ]; then
  echo "::error::The updates were not pushed to main: there is no MAINTENANCE_TOKEN secret. To fix it, $TOKEN_HELP, then run this workflow again."
  exit 1
fi
if [ "$(GH_TOKEN="$MAINTENANCE_TOKEN" gh api "repos/$GITHUB_REPOSITORY" --jq .permissions.push 2>/dev/null)" != true ]; then
  echo "::error::The updates were not pushed to main: GitHub refused the MAINTENANCE_TOKEN secret, or it can't push to $GITHUB_REPOSITORY. It may have been revoked or lost access to this repository. To fix it, $TOKEN_HELP, then run this workflow again."
  exit 1
fi

# The empty http.extraheader drops the workflow's token, which the checkout saved in .git/config.
auth=$(printf 'x-access-token:%s' "$MAINTENANCE_TOKEN" | base64 -w0)
remote() { git -c http.extraheader= -c http.extraheader="AUTHORIZATION: basic $auth" "$@"; }

title=$(git log -1 --format=%s)
# main can move while the builds run, so the commit goes on its newest state, up to three times.
for _ in 1 2 3; do
  remote pull -q --rebase origin main
  if remote push -q origin HEAD:main; then
    echo "Pushed: $title ($(git rev-parse --short HEAD))"
    exit 0
  fi
  echo "main moved; trying again."
done
echo "::error::Could not push the updates to main."
exit 1
