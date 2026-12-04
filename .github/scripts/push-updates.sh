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
# check-maintenance-token.sh first makes sure the token can push, and names the problem if not.
set -euo pipefail

.github/scripts/check-maintenance-token.sh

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
