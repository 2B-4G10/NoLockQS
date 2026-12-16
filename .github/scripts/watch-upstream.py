#!/usr/bin/env python3
"""Watches what NoLockQS depends on outside this repository and opens an issue when it changes.

Run daily by .github/workflows/upstream-watch.yml. It watches:

- Magisk and Vector releases, pre-releases included (GitHub releases of topjohnwu/Magisk and
  JingMatrix/Vector);
- Android Developers Blog posts about a new Android version, beta, developer preview, QPR or
  platform stability;
- new Android release branches in AOSP, such as android17-qpr3-release or android18-release;
- the AOSP source of every class NoLockQS hooks. The classes and method names are read from
  NoLockXposedModule.kt, so a new hook is watched without touching this script. When the latest
  Android release in AOSP changes one of those files, or a hooked method can no longer be found in
  it, one issue lists what changed, with links to both versions of each file.

Each change gets one issue, labeled "upstream". What was already seen is kept in one closed,
locked issue labeled "upstream-watch-state", so nothing is committed. The first run only records
what exists today and opens no issue. An issue with the same title, open or closed, is never
opened twice, so a run that could not save what it saw never repeats itself.

Network errors are retried; a source that still fails keeps what it saw before, the other sources
go on, and the run fails at the end so the failure shows in the Actions tab.

Expects GITHUB_TOKEN and GITHUB_REPOSITORY, as in GitHub Actions. With DRY_RUN=true it only shows
what it would open and save.

Self-test, without network: watch-upstream.py --self-test
"""

import base64
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET

API = "https://api.github.com"
GITILES = "https://android.googlesource.com"
BLOG_FEED = "https://developer.android.com/static/blog/atom.xml"
MODULE = "app/src/main/java/com/example/nolockqs/NoLockXposedModule.kt"

LABEL = "upstream"
STATE_LABEL = "upstream-watch-state"
STATE_TITLE = "Upstream watch: what has been seen"
STATE_RE = re.compile(r"<!-- upstream-watch-state\n(.*?)\n-->", re.S)

ROOT_TOOLS = {"Magisk": "topjohnwu/Magisk", "Vector": "JingMatrix/Vector"}
RELEASE_BRANCH_RE = re.compile(r"^android(\d+)(?:-qpr(\d+))?-release$")
BLOG_TITLE_RE = re.compile(
    r"\bbeta\b|\bQPR\s?\d|developer preview|platform stability|\bin AOSP\b|\bAndroid \d+ is (?:here|out|live)",
    re.I,
)

DRY_RUN = os.environ.get("DRY_RUN") == "true"
failures = []


# ---------------------------------------------------------------------------------------------
# Network
# ---------------------------------------------------------------------------------------------

def fetch(url, data=None, method=None, headers=None, missing_ok=False):
    """Returns the body as bytes; None for a 404 when missing_ok. Retries network errors 3 times."""
    for attempt in range(4):
        req = urllib.request.Request(url, data=data, method=method, headers=headers or {})
        req.add_header("User-Agent", "nolockqs-upstream-watch")
        try:
            with urllib.request.urlopen(req, timeout=60) as resp:
                return resp.read()
        except urllib.error.HTTPError as e:
            if e.code == 404 and missing_ok:
                return None
            if e.code < 500 and e.code != 429:
                detail = e.read().decode(errors="replace")[:300]
                raise RuntimeError(f"{method or 'GET'} {url}: HTTP {e.code} {detail}") from None
            error = f"HTTP {e.code}"
        except (urllib.error.URLError, TimeoutError, ConnectionError) as e:
            error = str(e)
        if attempt < 3:
            time.sleep(5 * 2 ** attempt)
    raise RuntimeError(f"{url}: {error}")


def github(path, body=None, method=None):
    headers = {
        "Authorization": f"Bearer {os.environ['GITHUB_TOKEN']}",
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    raw = fetch(f"{API}/{path}", data=data, method=method, headers=headers)
    return json.loads(raw) if raw else None


def gitiles_json(path):
    raw = fetch(f"{GITILES}/{path}?format=JSON").decode()
    return json.loads(raw.split("\n", 1)[1] if raw.startswith(")]}'") else raw)


def gitiles_file(project, ref, path):
    """A file's text at a ref, or None when the file doesn't exist there."""
    raw = fetch(f"{GITILES}/{project}/+/refs/heads/{ref}/{path}?format=TEXT", missing_ok=True)
    return None if raw is None else base64.b64decode(raw).decode(errors="replace")


# ---------------------------------------------------------------------------------------------
# Hooked classes, read from the module
# ---------------------------------------------------------------------------------------------

def hooked_classes(source):
    """{class name: sorted method names} from the module's `"class" to setOf(...)` tables."""
    constants = {
        m.group(1): re.findall(r'"(\w+)"', m.group(2))
        for m in re.finditer(r"val ([A-Z_]+)\s*=\s*setOf\(([^)]*)\)", source)
    }
    hooks = {}
    pattern = r'"((?:android|com\.android)\.[\w.]+(?:\\?\$\w+)?)"\s+to\s+(?:setOf\(([^)]*)\)|([A-Z_]+))'
    for m in re.finditer(pattern, source):
        name = m.group(1).replace("\\$", "$")
        methods = re.findall(r'"(\w+)"', m.group(2)) if m.group(2) is not None else constants.get(m.group(3), [])
        hooks.setdefault(name, set()).update(methods)
    return {name: sorted(methods) for name, methods in sorted(hooks.items())}


def source_paths(class_name):
    """Where a class's source lives in platform/frameworks/base, .java first."""
    outer = class_name.split("$")[0]
    rel = outer.replace(".", "/")
    if outer.startswith(("com.android.systemui.", "com.android.keyguard.")):
        base = f"packages/SystemUI/src/{rel}"
    elif outer.startswith("com.android.server."):
        base = f"services/core/java/{rel}"
    else:
        base = f"core/java/{rel}"
    return [base + ".java", base + ".kt"]


def declares(text, method):
    """Whether a Java or Kotlin source declares the method (a call alone doesn't count)."""
    modifiers = r"(?:(?:public|protected|private|static|final|synchronized|abstract|native|default|override|suspend|internal|open|@\w+(?:\([^)]*\))?)\s+)*"
    java = rf"(?!return\b|new\b|else\b|throw\b|case\b)[\w<>\[\]?,.]+(?:<[^>]*>)?\s+"
    kotlin = r"fun\s+(?:<[^>]*>\s*)?(?:[\w.]+\.)?"
    return re.search(rf"(?m)^[ \t]*{modifiers}(?:{kotlin}|{java}){re.escape(method)}\s*\(", text) is not None


# ---------------------------------------------------------------------------------------------
# Sources. Each returns (what it saw, [(title, body)] of issues to open).
# ---------------------------------------------------------------------------------------------

def check_root_tools(old):
    seen, issues = {}, []
    for tool, repo in ROOT_TOOLS.items():
        releases = github(f"repos/{repo}/releases?per_page=20")
        ids = [str(r["id"]) for r in releases if not r.get("draft")]
        seen[tool] = sorted(set(old.get(tool, [])) | set(ids), key=int)[-100:]
        if tool not in old:
            continue
        for r in reversed(releases):
            if r.get("draft") or str(r["id"]) in old[tool]:
                continue
            name = r.get("name") or r["tag_name"]
            kind = "pre-release" if r.get("prerelease") else "release"
            issues.append((
                f"{tool} {r['tag_name']} {'pre-' if r.get('prerelease') else ''}released",
                f"{tool} published a new {kind}: [{name}]({r['html_url']}) ({r['published_at'][:10]}).\n\n"
                "NoLockQS needs a root manager and Vector to run, so check:\n"
                f"- [ ] NoLockQS still loads and blocks Quick Settings on the lock screen with this {tool} build "
                "(rooted emulator or phone).\n"
                "- [ ] The README's install notes (minimum Magisk / Vector versions for Android 17) are still right.\n\n"
                "Close this issue once checked.",
            ))
    return seen, issues


def check_blog(old):
    root = ET.fromstring(fetch(BLOG_FEED))
    ns = {"a": "http://www.w3.org/2005/Atom"}
    entries = []
    for e in root.findall("a:entry", ns):
        title = "".join(e.find("a:title", ns).itertext()).strip()
        link = e.find("a:link", ns)
        entries.append((e.find("a:id", ns).text, title, link.get("href") if link is not None else BLOG_FEED))
    ids = [i for i, title, _ in entries if BLOG_TITLE_RE.search(title)]
    seen = {"posts": (old.get("posts", []) + [i for i in ids if i not in old.get("posts", [])])[-200:]}
    issues = []
    if "posts" in old:
        for i, title, link in reversed(entries):
            if i in ids and i not in old["posts"]:
                issues.append((
                    f"Android: {title}",
                    f"The Android Developers Blog announced: [{title}]({link}).\n\n"
                    "- [ ] Read what changed in System UI, the lock screen and Quick Settings.\n"
                    "- [ ] Test NoLockQS on it (emulator image or phone) once it can be rooted.\n"
                    "- [ ] If it is a new Android version, raise the supported versions in the README.\n\n"
                    "Close this issue once checked.",
                ))
    return seen, issues


def check_aosp_branches(old):
    heads = gitiles_json("platform/manifest/+refs/heads")
    branches = sorted(
        (r.removeprefix("refs/heads/") for r in heads if RELEASE_BRANCH_RE.match(r.removeprefix("refs/heads/"))),
        key=lambda b: tuple(int(x or 0) for x in RELEASE_BRANCH_RE.match(b).groups()),
    )
    seen = {"branches": branches}
    issues = []
    if "branches" in old:
        for b in branches:
            if b not in old["branches"]:
                issues.append((
                    f"AOSP: new release branch {b}",
                    f"AOSP has a new release branch, [{b}]({GITILES}/platform/manifest/+/refs/heads/{b}/default.xml): "
                    "a new Android version or QPR is out.\n\n"
                    "- [ ] The daily watch compares NoLockQS's hooked classes with it once it is the latest release; "
                    "watch for that issue.\n"
                    "- [ ] Test NoLockQS on it once a rootable image is out.\n\n"
                    "Close this issue once checked.",
                ))
    return seen, issues


def check_hooked_sources(old):
    manifest = gitiles_file("platform/manifest", "android-latest-release", "default.xml")
    m = re.search(r'<default\s+revision="([^"]+)"', manifest or "")
    if not m:
        raise RuntimeError("could not read the latest Android release from AOSP's manifest")
    rev = m.group(1)
    with open(MODULE, encoding="utf-8") as f:
        classes = hooked_classes(f.read())
    if not classes:
        raise RuntimeError(f"found no hooked classes in {MODULE}")

    files = {}
    for name, methods in classes.items():
        for path in source_paths(name):
            text = gitiles_file("platform/frameworks/base", rev, path)
            if text is not None:
                break
        else:
            path, text = source_paths(name)[0], None
        entry = files.setdefault(path, {"classes": [], "methods": [], "sha": None, "missing": []})
        entry["classes"].append(name)
        entry["methods"] = sorted(set(entry["methods"]) | set(methods))
        if text is not None:
            entry["sha"] = hashlib.sha256(text.encode()).hexdigest()
            entry["missing"] = sorted(x for x in entry["methods"] if not declares(text, x))

    seen = {"revision": rev, "files": files}
    if "files" not in old:
        return seen, []

    old_rev, old_files = old.get("revision"), old["files"]
    lines = []
    for path, now in sorted(files.items()):
        before = old_files.get(path)
        if before is None:
            continue  # newly hooked: recorded now, compared from the next release on
        notes = []
        if now["sha"] is None and before["sha"] is not None:
            notes.append("**the file is gone**: the class was moved or removed")
        elif now["sha"] is not None and before["sha"] is None:
            notes.append("the file is back")
        elif now["sha"] != before["sha"]:
            notes.append("changed")
        gone = sorted(set(now["missing"]) - set(before["missing"]))
        back = sorted(set(before["missing"]) - set(now["missing"]))
        if gone:
            notes.append("**hooked method(s) no longer declared: " + ", ".join(f"`{x}`" for x in gone) + "**")
        if back:
            notes.append("declared again: " + ", ".join(f"`{x}`" for x in back))
        if not notes:
            continue
        links = []
        if before["sha"] is not None and old_rev:
            links.append(f"[{old_rev}]({GITILES}/platform/frameworks/base/+/refs/heads/{old_rev}/{path})")
        if now["sha"] is not None:
            links.append(f"[{rev}]({GITILES}/platform/frameworks/base/+/refs/heads/{rev}/{path})")
        if before["sha"] is not None and now["sha"] is not None and old_rev and old_rev != rev:
            links.append(f"[history]({GITILES}/platform/frameworks/base/+log/refs/heads/{old_rev}..refs/heads/{rev}/{path})")
        classes_txt = ", ".join(f"`{c.rsplit('.', 1)[-1]}`" for c in now["classes"])
        lines.append(f"- {classes_txt} (`{path}`): {'; '.join(notes)}. {' · '.join(links)}")

    if not lines:
        return seen, []
    serious = any("**" in line for line in lines)
    where = f"{old_rev} → {rev}" if old_rev and old_rev != rev else rev
    return seen, [(
        f"AOSP {rev}: {len(lines)} hooked class file(s) changed",
        f"The latest Android release in AOSP ({where}) changed source files of classes NoLockQS hooks:\n\n"
        + "\n".join(lines) + "\n\n"
        + ("A hooked method or class is gone: that protection layer will stop working on this release. "
           "Find where the code moved and add the new class or method to NoLockXposedModule.kt.\n\n"
           if serious else
           "Every hooked method is still declared. Check that the changes don't alter what the hooks rely on "
           "(arguments, when the method is called, lock-state logic).\n\n")
        + "- [ ] Review the changes (the history link needs a Google sign-in).\n"
        + "- [ ] Test NoLockQS on this release (rooted emulator or phone).\n\n"
        + "Close this issue once checked.",
    )]


SOURCES = {
    "root_tools": check_root_tools,
    "android_blog": check_blog,
    "aosp_branches": check_aosp_branches,
    "hooked_sources": check_hooked_sources,
}


# ---------------------------------------------------------------------------------------------
# Issues
# ---------------------------------------------------------------------------------------------

def repo():
    return os.environ["GITHUB_REPOSITORY"]


def ensure_label(name, color, description):
    try:
        github(f"repos/{repo()}/labels/{urllib.parse.quote(name)}")
    except RuntimeError as e:
        if "HTTP 404" not in str(e):
            raise
        if not DRY_RUN:
            github(f"repos/{repo()}/labels", {"name": name, "color": color, "description": description}, "POST")


def issues_with_label(label):
    out, page = [], 1
    while True:
        try:
            batch = github(f"repos/{repo()}/issues?labels={urllib.parse.quote(label)}&state=all&per_page=100&page={page}")
        except RuntimeError as e:
            if DRY_RUN and "HTTP 404" in str(e):
                return out
            raise
        out += [i for i in batch if "pull_request" not in i]
        if len(batch) < 100:
            return out
        page += 1


def state_body(state):
    return (
        "The daily **Upstream watch** (`.github/workflows/upstream-watch.yml`) keeps here what it has "
        "already seen, so it reports each change once. Leave this issue closed and don't edit it; "
        "deleting it makes the next run start over without opening issues.\n\n"
        "<!-- upstream-watch-state\n" + json.dumps(state, indent=1, sort_keys=True) + "\n-->\n"
    )


def main():
    ensure_label(LABEL, "1d76db", "Something NoLockQS depends on changed upstream")
    ensure_label(STATE_LABEL, "ededed", "Upstream watch's memory; leave closed")

    state_issues = [i for i in issues_with_label(STATE_LABEL) if i["title"] == STATE_TITLE]
    state_issue = min(state_issues, key=lambda i: i["number"]) if state_issues else None
    state = {}
    if state_issue:
        m = STATE_RE.search(state_issue.get("body") or "")
        if not m:
            raise RuntimeError(f"issue #{state_issue['number']} has no readable state; delete it to start over")
        state = json.loads(m.group(1))
    else:
        print("No saved state yet: this run records what exists today and opens no issue.")

    new_state, to_open = dict(state), []
    for key, check in SOURCES.items():
        try:
            seen, issues = check(state.get(key, {}))
        except Exception as e:  # noqa: BLE001 - one failing source must not stop the others
            failures.append(key)
            print(f"::error::{key}: {e}")
            continue
        new_state[key] = seen
        to_open += issues
        print(f"{key}: ok, {len(issues)} new")

    existing = {i["title"] for i in issues_with_label(LABEL)}
    for title, body in to_open:
        if title in existing:
            print(f"Already reported: {title}")
            continue
        if DRY_RUN:
            print(f"::group::Dry run: would open \"{title}\"\n{body}\n::endgroup::")
            continue
        issue = github(f"repos/{repo()}/issues", {"title": title, "body": body, "labels": [LABEL]}, "POST")
        existing.add(title)
        print(f"Opened #{issue['number']}: {title}")

    body = state_body(new_state)
    if DRY_RUN:
        print(f"::group::Dry run: would save the state\n{body}\n::endgroup::")
    elif state_issue:
        if state_issue.get("body") != body:
            github(f"repos/{repo()}/issues/{state_issue['number']}", {"body": body}, "PATCH")
    else:
        issue = github(f"repos/{repo()}/issues",
                       {"title": STATE_TITLE, "body": body, "labels": [STATE_LABEL]}, "POST")
        github(f"repos/{repo()}/issues/{issue['number']}", {"state": "closed", "state_reason": "not_planned"}, "PATCH")
        github(f"repos/{repo()}/issues/{issue['number']}/lock", {"lock_reason": "resolved"}, "PUT")
        print(f"Saved the state in #{issue['number']}")

    if failures:
        print(f"::error::Could not check: {', '.join(failures)}. They keep what they saw before and are tried again next run.")
        sys.exit(1)


# ---------------------------------------------------------------------------------------------
# Self-test
# ---------------------------------------------------------------------------------------------

def self_test():
    kt = '''
        private val SCENE = setOf("changeScene", "snapToScene")
        val A = mapOf(
            "com.android.systemui.scene.domain.interactor.SceneInteractor" to SCENE,
            "android.hardware.fingerprint.FingerprintManager\\$FingerprintServiceReceiver" to setOf("onAuthenticationFailed"),
            "com.android.systemui.keyguard.KeyguardViewMediator" to setOf(
                "handleShow", "handleHide",
            ),
            "com.android.server.policy.PhoneWindowManager" to setOf("showGlobalActionsInternal"),
        )
        val SYSTEM_UI_PACKAGES = setOf("com.android.systemui", "com.google.android.systemui")
    '''
    got = hooked_classes(kt)
    assert got == {
        "android.hardware.fingerprint.FingerprintManager$FingerprintServiceReceiver": ["onAuthenticationFailed"],
        "com.android.server.policy.PhoneWindowManager": ["showGlobalActionsInternal"],
        "com.android.systemui.keyguard.KeyguardViewMediator": ["handleHide", "handleShow"],
        "com.android.systemui.scene.domain.interactor.SceneInteractor": ["changeScene", "snapToScene"],
    }, got
    assert source_paths("android.hardware.fingerprint.FingerprintManager$FingerprintServiceReceiver")[0] == \
        "core/java/android/hardware/fingerprint/FingerprintManager.java"
    assert source_paths("com.android.keyguard.KeyguardUpdateMonitor")[0] == \
        "packages/SystemUI/src/com/android/keyguard/KeyguardUpdateMonitor.java"
    assert source_paths("com.android.server.policy.GlobalActions")[1] == \
        "services/core/java/com/android/server/policy/GlobalActions.kt"

    java = """
    private void handleShow(Bundle options) {
        mHandler.post(() -> handleHide());
        return handleHide();
    }
    @VisibleForTesting
    public synchronized boolean setPendingLock(boolean b) {}
    void showDialog(boolean keyguardShowing,
            boolean deviceProvisioned) {
    """
    assert declares(java, "handleShow")
    assert not declares(java, "handleHide")
    assert declares(java, "setPendingLock")
    assert declares(java, "showDialog")
    kotlin = """
    override fun changeScene(toScene: SceneKey, loggingReason: String) {
    fun <T> snapToScene(x: T) = Unit
    suspend fun Foo.showOverlay(o: OverlayKey) {}
        instantlyShowOverlay(key)
    """
    assert declares(kotlin, "changeScene")
    assert declares(kotlin, "snapToScene")
    assert declares(kotlin, "showOverlay")
    assert not declares(kotlin, "instantlyShowOverlay")

    for title in ["The first beta of Android 18", "Android 17 QPR2 is live in AOSP", "Android 17 QPR 3 Beta 1",
                  "Android 18 platform stability", "Android 18 is here"]:
        assert BLOG_TITLE_RE.search(title), title
    for title in ["What's new in the Jetpack Compose November '26 release", "Android Studio Panda is stable"]:
        assert not BLOG_TITLE_RE.search(title), title

    for b, ok in [("android17-qpr2-release", True), ("android18-release", True),
                  ("android17-security-release", False), ("android16-s1-release", False)]:
        assert bool(RELEASE_BRANCH_RE.match(b)) == ok, b

    state = {"x": {"y": [1, 2]}}
    assert json.loads(STATE_RE.search(state_body(state)).group(1)) == state
    print("self-test passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    else:
        main()
