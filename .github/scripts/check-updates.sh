#!/usr/bin/env bash
# Weekly check for the updates that follow new Android and toolchain releases:
#  - the Gradle wrapper, with the distribution checksum pinned,
#  - the Android Gradle Plugin and Kotlin, to their newest stable releases,
#  - compileSdk and targetSdk, to the newest stable Android SDK platform (compileSdk to its newest
#    minor version too),
#  - the app's AndroidX and Material libraries and the Foojay toolchains plugin,
#  - libxposed (api and service, kept on one version), with targetApiVersion in module.prop when
#    its API level changes.
# Each update is applied on top of the previous ones and kept only if it has no known vulnerability
# and the debug and release builds and Android lint still pass. Known vulnerabilities are looked up
# in the OSV database by .github/scripts/check-vulns.sh, for the updated package itself and for
# every library the release APK then carries; nothing is released while the APK would carry one.
# The ones that pass are released: .github/scripts/bump-version.sh bumps the version, sets the
# README's release badge and writes the version's CHANGELOG.md section, which lists them and
# becomes the release notes. All of it is committed together, for
# .github/scripts/push-updates.sh to push to main, where Android CI publishes the release on GitHub
# and in the Xposed Modules Repository. No update, no release. An update that can't be applied is
# left out and reported as a GitHub issue, and a new Android or libxposed API level, whose hooks can
# only be tested on a device, gets an issue with what to check.
#
# With DRY_RUN=true nothing is committed and no issue is opened: the run shows what it would
# release, its release notes included. If nothing needs an update, it shows a release of a made-up
# one, so the release part is still tried.
#
# Expects: a checkout of main, SDKMANAGER (from setup-toolchain.sh), gh with GH_TOKEN and GH_REPO
# (allowed to open issues), RUNNER_TEMP and GITHUB_OUTPUT.
set -euo pipefail

BUILD_FILE=app/build.gradle.kts
WRAPPER=gradle/wrapper/gradle-wrapper.properties
CATALOG=gradle/libs.versions.toml
SETTINGS=settings.gradle.kts
MODULE_PROP=app/src/main/resources/META-INF/xposed/module.prop
DRY_RUN=${DRY_RUN:-false}
updated=()       # "<name> <version>" of each update that builds
changes=()       # the same as "<name>|<old>|<new>", for bump-version.sh
failed=()        # "<name> <version>" of each update that was left out
device_tests=()  # new API levels to test on a device

# The known vulnerabilities in the libraries of the release APK as main has them now. An update
# that adds one is left out; one already there holds back the release (see the end). A check that
# can't be done fails the run: nothing unchecked is ever released.
status=0
runtime_vulns=$(.github/scripts/check-vulns.sh runtime) || status=$?
if [ "$status" -gt 1 ]; then
  echo "::error::Could not look up known vulnerabilities in the app's libraries, so nothing is updated or released this week."
  exit 1
fi
if [ -n "$runtime_vulns" ]; then
  echo "::warning::The release APK on main carries libraries with known vulnerabilities:"
  echo "$runtime_vulns"
else
  echo "No known vulnerabilities in the libraries of the release APK."
fi

# True when version $1 is newer than version $2.
newer() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]; }

# The stable versions (digits and dots only) in a Maven metadata file, one per line, or nothing if
# it can't be read. <release> is not used: Google's repository points it at previews.
stable_versions() {
  { curl -fsS --retry 3 "$1" || true; } \
    | { grep -oE '<version>[0-9]+(\.[0-9]+)*</version>' || true; } \
    | sed 's/<[^>]*>//g' | sort -u
}

newest() { sort -V | tail -1; }

# "a", "a and b", "a, b and c".
join_and() {
  local out=$1
  shift
  while [ $# -gt 1 ]; do out+=", $1"; shift; done
  if [ $# -eq 1 ]; then out+=" and $1"; fi
  printf '%s' "$out"
}

# Opens an issue unless an open one with the same title exists, or, in a dry run, only shows it.
open_issue() {
  local titles
  if [ "$DRY_RUN" = true ]; then
    printf '::group::Dry run: would open the issue "%s"\n%s\n::endgroup::\n' "$1" "$2"
    return 0
  fi
  titles=$(gh issue list --state open --limit 200 --json title --jq '.[].title') || titles=""
  if grep -Fxq -- "$1" <<< "$titles"; then
    echo "Issue already open: $1"
  else
    gh issue create --title "$1" --body "$2"
  fi
}

# Updates <name> from <old> to <new> with the command that follows, then builds. The update is
# kept if <new> has no known vulnerability, the debug and release builds and Android lint pass,
# and the release APK then carries no library with a known vulnerability that it didn't carry
# before; otherwise the files go back to the last state that was kept and an issue reports it.
# Returns whether the update was kept.
try_update() {
  local name=$1 new=$2 old=$3 log="$RUNNER_TEMP/update.log" problem details="" status=0 vulns added
  shift 3
  : > "$log"
  # An Android SDK platform is not a package with advisories; its update is still built.
  if [ "$name" != "Android API" ]; then
    vulns=$(.github/scripts/check-vulns.sh package "$name" "$new" 2>> "$log") || status=$?
  fi
  if [ "$status" -eq 1 ]; then
    problem="$name $new has known vulnerabilities"
    printf 'Known vulnerabilities (osv.dev):\n%s\n' "$vulns" >> "$log"
  elif [ "$status" -gt 1 ]; then
    problem="its known vulnerabilities could not be looked up"
  elif ! "$@" >> "$log" 2>&1; then
    problem="applying it failed"
  elif git diff --quiet; then
    problem="the version was not where the check expects it"
  elif ! .github/scripts/gradle.sh :app:assembleDebug :app:assembleRelease :app:lintDebug --stacktrace >> "$log" 2>&1; then
    problem="the build or Android lint failed"
  elif vulns=$(.github/scripts/check-vulns.sh runtime 2>> "$log"); status=$?; [ "$status" -gt 1 ]; then
    problem="the known vulnerabilities of the app's libraries could not be looked up"
  elif added=$(comm -13 <(printf '%s\n' "$runtime_vulns" | sed '/^$/d') <(printf '%s\n' "$vulns" | sed '/^$/d')); [ -n "$added" ]; then
    problem="the release APK would then carry libraries with known vulnerabilities"
    printf 'Known vulnerabilities it adds (osv.dev):\n%s\n' "$added" >> "$log"
  else
    runtime_vulns=$vulns
    git add -u
    updated+=("$name $new")
    changes+=("$name|$old|$new")
    echo "$name: updated to $new"
    return 0
  fi
  git checkout -q -- .
  failed+=("$name $new")
  echo "::warning::$name $new was left out: $problem."
  if [ -s "$log" ]; then
    details=$'\n\n<details><summary>End of the log</summary>\n\n```\n'"$(tail -n 60 "$log")"$'\n```\n\n</details>'
  fi
  open_issue "Could not update $name to $new" "The weekly update check tried to update $name from $old to $new, but $problem, so this update was left out. Any other update that built was still pushed to main.$details

The check tries again every week, and a newer release often fixes this. Close this issue once $name is updated on main."
  return 1
}

update_gradle() {
  # The first run switches the version; the second regenerates the wrapper files with it.
  for _ in 1 2; do
    .github/scripts/gradle.sh --quiet wrapper --gradle-version "$1" --gradle-distribution-sha256-sum "$2" || return 1
  done
}

set_catalog_version() { sed -i "s/^$1 = \".*\"$/$1 = \"$2\"/" "$CATALOG"; }

# compileSdk takes the platform's major and minor version, written on one line as
# "release(37) { minorApiLevel = 2 }"; targetSdk only has major versions.
set_sdk() {
  local version="release($1)"
  if [ "$2" -gt 0 ]; then version+=" { minorApiLevel = $2 }"; fi
  sed -i -e "s/version = release(.*/version = $version/" \
         -e "s/^\( *targetSdk = \)[0-9]*$/\1$1/" "$BUILD_FILE"
}

# libxposed's major version is its API level, which module.prop declares as targetApiVersion.
# minApiVersion stays: it is the oldest API the module's code needs.
set_libxposed() {
  set_catalog_version libxposed "$1" \
    && sed -i "s/^targetApiVersion=.*/targetApiVersion=${1%%.*}/" "$MODULE_PROP"
}

# 1. Gradle wrapper. First, as a new Android Gradle Plugin can need it.
gradle_now=$(sed -n 's#^distributionUrl=.*/gradle-\(.*\)-bin\.zip$#\1#p' "$WRAPPER")
gradle_latest=$({ curl -fsS --retry 3 https://services.gradle.org/versions/current || true; } \
  | jq -r '.version // empty' 2>/dev/null || true)
echo "Gradle: using $gradle_now, newest ${gradle_latest:-unknown}"
if [ -z "$gradle_latest" ]; then
  echo "::warning::Could not read the newest Gradle version."
elif newer "$gradle_latest" "$gradle_now"; then
  if checksum=$(curl -fsSL --retry 3 "https://services.gradle.org/distributions/gradle-$gradle_latest-bin.zip.sha256"); then
    try_update Gradle "$gradle_latest" "$gradle_now" update_gradle "$gradle_latest" "$checksum" || true
  else
    echo "::warning::Could not read the checksum of Gradle $gradle_latest."
  fi
fi

# Updates the catalog version <key> of <name> to the newest stable release in the Maven metadata at
# <url>.
update_catalog() {
  local name=$1 key=$2 url=$3 now latest
  now=$(sed -n "s/^$key = \"\(.*\)\"$/\1/p" "$CATALOG")
  latest=$(stable_versions "$url" | newest)
  echo "$name: using $now, newest stable ${latest:-unknown}"
  if [ -z "$latest" ]; then
    echo "::warning::Could not read the $name versions from $url."
  elif newer "$latest" "$now"; then
    try_update "$name" "$latest" "$now" set_catalog_version "$key" "$latest" || true
  fi
}

GOOGLE=https://dl.google.com/android/maven2
CENTRAL=https://repo1.maven.org/maven2

# 2. Android Gradle Plugin and Kotlin. Before the SDK, as a new SDK level can need them.
update_catalog "Android Gradle Plugin" agp "$GOOGLE/com/android/tools/build/gradle/maven-metadata.xml"
update_catalog Kotlin kotlin "$CENTRAL/org/jetbrains/kotlin/kotlin-gradle-plugin/maven-metadata.xml"

# 3. Android SDK. Platforms are listed as "android-36" or, since API 37, with a minor version
#    ("android-37.2"); betas, canaries and extension packages carry a suffix and are skipped.
#    Newer command-line tools separate the package path with "/" instead of ";". Levels are
#    compared as "<major>.<minor>", so "android-36" counts as 36.0. Only a new major level changes
#    targetSdk, and with it how the app behaves, so only that one needs a test on a device.
compile_sdk=$(sed -n 's/.*version = release(\([0-9]*\)).*/\1/p' "$BUILD_FILE")
compile_minor=$(sed -n 's/.*version = release([0-9]*) { minorApiLevel = \([0-9]*\) }.*/\1/p' "$BUILD_FILE")
target_sdk=$(sed -n 's/^ *targetSdk = \([0-9]*\)$/\1/p' "$BUILD_FILE")
latest_level=$({ "$SDKMANAGER" --list 2>/dev/null || true; } \
  | sed -En 's/^ *platforms[;\/]android-([0-9]+)(\.([0-9]+))?[[:space:]].*/\1.\3/p' \
  | sed 's/\.$/.0/' | sort -V | tail -1)
compile_level=${compile_sdk:+$compile_sdk.${compile_minor:-0}}
latest_sdk=${latest_level%%.*}
echo "Android SDK: compileSdk ${compile_level:-unknown}, targetSdk ${target_sdk:-unknown}, newest stable ${latest_level:-unknown}"
if [ -z "$compile_level" ] || [ -z "$target_sdk" ]; then
  echo "::warning::Could not read compileSdk and targetSdk from $BUILD_FILE."
elif [ -z "$latest_level" ] || newer "$compile_level" "$latest_level"; then
  echo "::warning::sdkmanager lists no stable platform at or above compileSdk $compile_level; the SDK package naming may have changed."
elif newer "$latest_level" "$compile_level"; then
  if try_update "Android API" "$latest_level" "$compile_level" set_sdk "$latest_sdk" "${latest_level#*.}" \
    && [ "$latest_sdk" != "$compile_sdk" ]; then
    device_tests+=("Android API $latest_sdk")
  fi
fi

# 4. The app's libraries and the toolchain plugin. Dependabot proposes these too, as pull requests
#    that Android CI puts on main once they build; this keeps them current even if pull requests are
#    turned off. Whichever lands an update first, the other finds nothing left to do.
update_catalog "AndroidX Core" coreKtx "$GOOGLE/androidx/core/core-ktx/maven-metadata.xml"
update_catalog "AndroidX AppCompat" appcompat "$GOOGLE/androidx/appcompat/appcompat/maven-metadata.xml"
update_catalog "AndroidX ConstraintLayout" constraintlayout "$GOOGLE/androidx/constraintlayout/constraintlayout/maven-metadata.xml"
update_catalog "Material Components" material "$GOOGLE/com/google/android/material/material/maven-metadata.xml"
foojay_now=$(sed -n 's/.*id("org.gradle.toolchains.foojay-resolver-convention") version "\(.*\)".*/\1/p' "$SETTINGS")
foojay_latest=$(stable_versions https://plugins.gradle.org/m2/org/gradle/toolchains/foojay-resolver-convention/org.gradle.toolchains.foojay-resolver-convention.gradle.plugin/maven-metadata.xml | newest)
echo "Foojay toolchains plugin: using $foojay_now, newest stable ${foojay_latest:-unknown}"
if [ -n "$foojay_latest" ] && newer "$foojay_latest" "$foojay_now"; then
  try_update "Foojay toolchains plugin" "$foojay_latest" "$foojay_now" \
    sed -i "s/\(id(\"org.gradle.toolchains.foojay-resolver-convention\") version \"\)[^\"]*/\1$foojay_latest/" "$SETTINGS" || true
fi

# 5. libxposed. Its api (for the hooks) and service (for the app) share one version, so only a
#    version published for both is used.
xposed_now=$(sed -n 's/^libxposed = "\(.*\)"$/\1/p' "$CATALOG")
xposed_repo=https://repo1.maven.org/maven2/io/github/libxposed
xposed_latest=$(comm -12 <(stable_versions "$xposed_repo/api/maven-metadata.xml") \
  <(stable_versions "$xposed_repo/service/maven-metadata.xml") | newest)
echo "libxposed: using $xposed_now, newest ${xposed_latest:-unknown}"
if [ -z "$xposed_latest" ]; then
  echo "::warning::Could not read the libxposed versions from Maven Central."
elif newer "$xposed_latest" "$xposed_now"; then
  if try_update libxposed "$xposed_latest" "$xposed_now" set_libxposed "$xposed_latest" \
    && [ "${xposed_latest%%.*}" != "${xposed_now%%.*}" ]; then
    device_tests+=("libxposed API ${xposed_latest%%.*}")
  fi
fi

# 6. Updates that Dependabot put on main since the last release. They are built and on main
#    already but not released, so they are released with this week's updates, or on their own.
#    One library updated twice shows once, from its released version to its newest.
latest_tag=$(gh api "repos/$GH_REPO/releases/latest" --jq .tag_name 2>/dev/null || true)
dependabot=()
if [ -z "$latest_tag" ]; then
  echo "::warning::Could not read the latest release, so Dependabot's updates since it are not listed."
elif ! messages=$(gh api "repos/$GH_REPO/compare/$latest_tag...HEAD" --jq '.commits[].commit.message' 2>/dev/null); then
  echo "::warning::Could not compare $latest_tag with main, so Dependabot's updates since it are not listed."
else
  mapfile -t dependabot < <(python3 -c '
import re, sys
names = {
    "com.android.application": "Android Gradle Plugin",
    "androidx.core:core-ktx": "AndroidX Core",
    "androidx.appcompat:appcompat": "AndroidX AppCompat",
    "androidx.constraintlayout:constraintlayout": "AndroidX ConstraintLayout",
    "com.google.android.material:material": "Material Components",
    "org.gradle.toolchains.foojay-resolver-convention": "Foojay toolchains plugin",
}
def name(artifact):
    if artifact.startswith("org.jetbrains.kotlin"):
        return "Kotlin"
    return names.get(artifact, artifact)
found = {}
# Commits come oldest first, so the first old version and the last new one win.
for message in sys.stdin.read().split("From Dependabot"):
    for artifact, old, new in re.findall(r"Updates `([^`]+)` from (\S+?)\.? to (\S+?)\.?$", message, re.M):
        old0 = found.get(name(artifact), (old, new))[0]
        found[name(artifact)] = (old0, new)
for n, (old, new) in found.items():
    print(f"{n}|{old}|{new}")
' <<< "$messages")
fi
for update in "${dependabot[@]}"; do
  echo "Released next with these updates, from Dependabot: ${update//|/ }"
done

# The release lists Dependabot's updates and this week's, one line per library.
if [ ${#dependabot[@]} -gt 0 ]; then
  merged=$(printf '%s\n' "${dependabot[@]}" "${changes[@]}" | python3 -c '
import sys
found = {}
for line in sys.stdin.read().splitlines():
    if not line: continue
    n, old, new = line.split("|")
    found[n] = (found.get(n, (old, new))[0], new)
for n, (old, new) in found.items():
    print(f"{n}|{old}|{new}")
')
  mapfile -t changes <<< "$merged"
fi

# The last gate before a release: each released update, Dependabot's included, and the release
# APK as a whole must have no known vulnerability. Otherwise nothing is committed or released, an
# issue lists them, and the run fails, so that a person decides; the check tries again next week.
# A vulnerable library already on main fails the run this way even in a week with no update.
held=""
released=()
for update in "${changes[@]}"; do
  IFS='|' read -r n o v <<< "$update"
  released+=("$n $v")
  [ "$n" != "Android API" ] || continue
  status=0
  vulns=$(.github/scripts/check-vulns.sh package "$n" "$v") || status=$?
  if [ "$status" -gt 1 ]; then
    echo "::error::Could not look up the known vulnerabilities of $n $v, so nothing is released this week."
    exit 1
  fi
  held+=${vulns:+$vulns$'\n'}
done
held+=${runtime_vulns:+$runtime_vulns$'\n'}
held=$(printf '%s' "$held" | sed '/^$/d' | sort -u)
if [ -n "$held" ]; then
  what=anything
  if [ ${#released[@]} -gt 0 ]; then what=$(join_and "${released[@]}"); fi
  echo "::error::The release is held back: it would ship known vulnerabilities."
  echo "$held"
  open_issue "Release held back: known vulnerabilities in the dependencies" "The weekly update check did not release $what, because the release would carry these known vulnerabilities (from [osv.dev](https://osv.dev), which includes the GitHub Advisory Database):

\`\`\`
$held
\`\`\`

Nothing was pushed to main. The check tries again every week and releases on its own once a fixed version is out. To release before that, update or replace the library on main, or, if a vulnerability can't affect NoLockQS, bump \`version\` and \`versionCode\` in \`$MODULE_PROP\` by hand. Close this issue once it is resolved."
  exit 1
fi

# The release: version, README badge and changelog section, then one commit for push-updates.sh.
notes=()
if [ ${#device_tests[@]} -gt 0 ]; then
  notes+=("Built for $(join_and "${device_tests[@]}"), which can only be fully checked on a phone. If Quick Settings or the power menu still opens on your lock screen, please [open an issue](https://github.com/$GH_REPO/issues).")
fi
if [ ${#changes[@]} -gt 0 ]; then
  .github/scripts/bump-version.sh "${changes[@]}" ${notes[@]+-- "${notes[@]}"}
  release=$(sed -n 's/^version=//p' "$MODULE_PROP" | tr -d '[:space:]')
  if [ ${#updated[@]} -gt 0 ]; then
    title="build: update to $(join_and "${updated[@]}"), release v$release"
  else
    title="build: release v$release with the dependency updates on main"
  fi
  if [ "$DRY_RUN" = true ]; then
    echo "::group::Dry run: would commit \"$title\""
    git --no-pager diff --stat
    git --no-pager diff -- "$MODULE_PROP" README.md CHANGELOG.md
    echo "::endgroup::"
  else
    git add -u
    git commit -q -m "$title" -m "Automated weekly update check; the debug and release builds pass, so the updates are released as v$release.

$(for update in "${changes[@]}"; do IFS='|' read -r n o v <<< "$update"; echo "- $n $v (was $o)"; done)"
    # The next step pushes it, with a token that this step (and so Gradle) never sees.
    echo "Committed: $title"
    echo "updated=true" >> "$GITHUB_OUTPUT"
  fi
elif [ "$DRY_RUN" = true ]; then
  echo "Dry run: nothing to update, so this shows the release a made-up update would get."
  .github/scripts/bump-version.sh "Example library|1.0.0|1.0.1"
  release=$(sed -n 's/^version=//p' "$MODULE_PROP" | tr -d '[:space:]')
  git --no-pager diff -- "$MODULE_PROP" README.md
fi
if [ "$DRY_RUN" = true ] && [ -n "${release:-}" ]; then
  previous=$(gh api "repos/$GH_REPO/releases/latest" --jq .tag_name 2>/dev/null || true)
  echo "::group::Dry run: the release notes of v$release"
  PREVIOUS_TAG="$previous" TARGET=main APK="NoLockQS-v$release.apk" GITHUB_REPOSITORY="$GH_REPO" \
    .github/scripts/release-notes.sh "$release" github
  echo "::endgroup::"
  git checkout -q -- .
fi

if [ ${#device_tests[@]} -gt 0 ]; then
  levels=$(join_and "${device_tests[@]}")
  extra=""
  case " ${device_tests[*]}" in *" Android API"*) extra+=$'\n- [ ] Update "tested on Android …" in the README';; esac
  case " ${device_tests[*]}" in *" libxposed API"*) extra+=$'\n- [ ] Check the libxposed changelog for changes to the hooks the module uses';; esac
  open_issue "Test NoLockQS on $levels" "The weekly update check builds NoLockQS with $levels and puts it on main, but the hooks can only be checked on a phone:

- [ ] Quick Settings can't be pulled down on the lock screen, in portrait and landscape
- [ ] The power menu doesn't open on the lock screen
- [ ] Both work normally once unlocked
- [ ] The module screen shows \"Module active\"$extra

The update was released as v${release:-?} once it built. If a check fails, fix it and bump \`version\` and \`versionCode\` in \`$MODULE_PROP\` to release the fix."
fi

# An update that was left out is already reported in an issue, and the check tries it again next
# week, so it doesn't fail the run.
if [ ${#failed[@]} -gt 0 ]; then
  echo "Left out, see the issues: $(join_and "${failed[@]}")"
fi
if [ ${#updated[@]} -eq 0 ]; then
  echo "Everything is up to date."
fi
