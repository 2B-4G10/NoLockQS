#!/usr/bin/env bash
# Looks up known vulnerabilities in the OSV database (osv.dev, free and keyless; it carries the
# GitHub Advisory Database), so that the weekly update check never releases an update with one.
#
#   .github/scripts/check-vulns.sh package "<name>" <version>
#       One update, by the name check-updates.sh and bump-version.sh give it ("Kotlin",
#       "AndroidX Core", ...), or by the Maven artifact or Gradle plugin id Dependabot gives it.
#   .github/scripts/check-vulns.sh runtime
#       Every library in the release APK: the app's resolved releaseRuntimeClasspath, transitive
#       ones included.
#
# Prints one line per advisory, "<package>@<version> <advisory id> <summary>", sorted, so that two
# runs can be compared. Exits 0 when there is none, 1 when there is one or more, and 2 when the
# check could not be done (OSV did not answer, or the name is unknown): an update that was not
# checked is never treated as clean.
#
# Expects: the repository's root as the working directory, curl, jq and python3.
set -euo pipefail
shopt -s inherit_errexit

OSV=https://api.osv.dev/v1

fail() { echo "::error::check-vulns.sh: $*" >&2; exit 2; }

# The OSV packages ("<ecosystem>|<name>") that hold the advisories of an update.
packages_of() {
  case $1 in
    # OSV has Gradle's own advisories under Bitnami's catalogue (GitHub lists them with no package).
    Gradle) echo "Bitnami|gradle" ;;
    "Android Gradle Plugin") echo "Maven|com.android.tools.build:gradle" ;;
    Kotlin) printf '%s\n' "Maven|org.jetbrains.kotlin:kotlin-gradle-plugin" "Maven|org.jetbrains.kotlin:kotlin-stdlib" ;;
    "AndroidX Core") echo "Maven|androidx.core:core-ktx" ;;
    "AndroidX AppCompat") echo "Maven|androidx.appcompat:appcompat" ;;
    "AndroidX ConstraintLayout") echo "Maven|androidx.constraintlayout:constraintlayout" ;;
    "Material Components") echo "Maven|com.google.android.material:material" ;;
    "Foojay toolchains plugin") echo "Maven|org.gradle.toolchains:foojay-resolver" ;;
    libxposed) printf '%s\n' "Maven|io.github.libxposed:api" "Maven|io.github.libxposed:service" ;;
    # A Maven artifact as Dependabot names it, or a Gradle plugin id (its marker artifact).
    *:*) echo "Maven|$1" ;;
    *.*) echo "Maven|$1:$1.gradle.plugin" ;;
    *) return 1 ;;
  esac
}

# Reads "<ecosystem>|<name>|<version>" lines and prints the advisories that affect them.
query() {
  local queries answer ids details id
  queries=$(jq -Rn '[inputs | select(length > 0) | split("|")
    | {package: {ecosystem: .[0], name: .[1]}, version: .[2]}] | {queries: .}')
  if [ "$(jq '.queries | length' <<< "$queries")" -eq 0 ]; then
    fail "nothing to check"
  fi
  answer=$(curl -fsS --retry 3 --retry-all-errors --max-time 60 -H 'Content-Type: application/json' \
    -d "$queries" "$OSV/querybatch") || fail "OSV did not answer ($OSV/querybatch)"
  if [ "$(jq '.results | length' <<< "$answer")" != "$(jq '.queries | length' <<< "$queries")" ]; then
    fail "OSV answered $(jq '.results | length' <<< "$answer") of $(jq '.queries | length' <<< "$queries") queries"
  fi
  if jq -e 'any(.results[]; .next_page_token)' <<< "$answer" > /dev/null; then
    fail "OSV answered with more pages than this check reads"
  fi
  # One line per affected package and advisory, then each advisory's summary.
  ids=$(jq -r --argjson q "$queries" '.results | to_entries[] | .key as $i
    | (.value.vulns // [])[] | "\($q.queries[$i].package.name)@\($q.queries[$i].version) \(.id)"' <<< "$answer")
  [ -n "$ids" ] || return 0
  while read -r package id; do
    details=$(curl -fsS --retry 3 --retry-all-errors --max-time 60 "$OSV/vulns/$id") \
      || fail "OSV did not return advisory $id"
    printf '%s %s %s\n' "$package" "$id" "$(jq -r '.summary // (.details // "" | split("\n")[0]) | .[0:160]' <<< "$details")"
  done <<< "$ids" | sort -u
}

case ${1:-} in
  package)
    [ $# -eq 3 ] || fail "usage: check-vulns.sh package <name> <version>"
    list=$(packages_of "$2") || fail "no OSV package is known for \"$2\"; add it to packages_of()"
    found=$(while IFS='|' read -r ecosystem name; do echo "$ecosystem|$name|$3"; done <<< "$list" | query)
    ;;
  runtime)
    [ $# -eq 1 ] || fail "usage: check-vulns.sh runtime"
    tree=$(.github/scripts/gradle.sh -q :app:dependencies --configuration releaseRuntimeClasspath) \
      || fail "Gradle could not resolve the release runtime classpath"
    # "+--- group:artifact:requested -> resolved", "group:artifact -> resolved" or "group:artifact:version".
    coords=$(python3 -c '
import re, sys
seen = set()
for line in sys.stdin:
    m = re.search(r"--- ([^\s:]+):([^\s:]+)(?::(\S+))?(?: -> (\S+))?", line)
    if not m or "(n)" in line:
        continue
    version = m.group(4) or m.group(3)
    if version:
        seen.add(f"Maven|{m.group(1)}:{m.group(2)}|{version}")
print("\n".join(sorted(seen)))
' <<< "$tree")
    [ -n "$coords" ] || fail "found no libraries in the release runtime classpath"
    echo "Checked $(wc -l <<< "$coords") libraries in the release APK." >&2
    found=$(query <<< "$coords")
    ;;
  *) fail "usage: check-vulns.sh package <name> <version> | runtime" ;;
esac

if [ -n "$found" ]; then
  echo "$found"
  exit 1
fi
