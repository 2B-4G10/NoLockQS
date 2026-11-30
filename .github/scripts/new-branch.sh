#!/usr/bin/env bash
# Creates and switches to a branch with a random name: 10 lowercase hex characters with at least
# two digits and two letters, the only form the "No AI traces and secrets" check accepts for a
# pull request's branch (Dependabot's own dependabot/... branches excepted). Run it from the
# repository: .github/scripts/new-branch.sh [start-point]
set -euo pipefail

while :; do
  name=$(od -An -N5 -tx1 /dev/urandom | tr -d ' \n')
  digits=$(tr -cd '0-9' <<<"$name" | wc -c)
  [ "$digits" -ge 2 ] && [ "$digits" -le 8 ] && break
done
git switch -c "$name" ${1:+"$1"}
