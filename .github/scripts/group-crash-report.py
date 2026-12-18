#!/usr/bin/env python3
"""Groups crash reports: each crash gets one issue, however many people report it.

Run by .github/workflows/crash-reports.yml when an issue labeled "crash" is opened (the app's
"Report on GitHub" button and the crash_report.yml form add the label) or gets the label later.

The crash's fingerprint comes from its stack trace: the innermost exception's class and the top
frames of NoLockQS's own code in it (all frames when none is NoLockQS's), with line numbers,
messages and generated lambda names left out, so the same crash matches across versions, devices
and languages. The oldest open or closed crash issue with the same fingerprint holds the group:

- a new issue with a fingerprint nobody reported before gets a comment naming it, and becomes
  the issue later reports are grouped into;
- a report of a known crash is closed as a duplicate of that issue, which gets a comment with the
  new report's version, Android and device, and its title counts the reports, as in "(×3)". If
  that issue was closed as fixed, it is reopened: the crash is back.

Issues the workflow has already grouped are left alone, so the "opened" and "labeled" events of
one new issue never count it twice. A report without a stack trace gets one comment asking for it,
and is grouped once an edit adds it. Expects GITHUB_TOKEN, GITHUB_REPOSITORY and GITHUB_EVENT_PATH,
as in GitHub Actions. Any API error fails the run.

Self-test, without a token: group-crash-report.py --self-test
"""

import hashlib
import json
import os
import re
import sys
import urllib.error
import urllib.request

LABEL = "crash"
DUPLICATE_LABEL = "duplicate"
OWN_PACKAGE = "com.example.nolockqs."
FRAMES = 5
MARKER = "<!-- crash-fingerprint: {} -->"
MARKER_RE = re.compile(r"<!-- crash-fingerprint: ([0-9a-f]+|none) -->")
COUNT_RE = re.compile(r"\s*\(×\d+\)$")
API = "https://api.github.com"

HEADER_RE = re.compile(r"^\s*(?:Caused by: |Suppressed: )?([A-Za-z_$][\w$]*(?:\.[\w$]+)+)(?::|$)")
FRAME_RE = re.compile(r"^\s*at ([\w$.<>-]+)\(")
MORE_RE = re.compile(r"^\s*\.\.\. (\d+) more")


# ---------------------------------------------------------------------------------------------
# Fingerprint
# ---------------------------------------------------------------------------------------------

def normalize(frame):
    """com.example.Foo$bar$1.invoke -> com.example.Foo$bar$.invoke: generated names change."""
    frame = re.sub(r"\$\$ExternalSynthetic\w+?\d+", "$$Synthetic", frame)
    frame = re.sub(r"\$lambda[$-]?\d+", "$lambda", frame)
    return re.sub(r"\$\d+", "$", frame)


def parse_trace(text):
    """Splits a Java stack trace into [(exception class, [frames])], outermost first.

    "Caused by:" sections get the frames that "... N more" leaves out from the section before.
    "Suppressed:" sections are skipped: they are side issues of the main one.
    """
    sections = []
    current = None
    skipping = False
    for line in text.splitlines():
        header = HEADER_RE.match(line)
        if header and not FRAME_RE.match(line):
            skipping = line.lstrip().startswith("Suppressed: ")
            if skipping:
                continue
            if current is not None and not current[1]:
                sections.pop()  # a header without frames was not part of the trace
                current = sections[-1] if sections else None
            if current is None or line.lstrip().startswith("Caused by: "):
                current = (header.group(1), [])
                sections.append(current)
            continue
        if skipping or current is None:
            continue
        frame = FRAME_RE.match(line)
        if frame:
            current[1].append(normalize(frame.group(1)))
            continue
        more = MORE_RE.match(line)
        if more and len(sections) > 1:
            parent = sections[-2][1]
            count = int(more.group(1))
            current[1].extend(parent[-count:] if count else [])
    return [s for s in sections if s[1]]


def fingerprint(text):
    """The crash's fingerprint (12 hex characters), or None when the text holds no stack trace."""
    sections = parse_trace(text)
    if not sections:
        return None
    exception, frames = sections[-1]
    own = [f for f in frames if f.startswith(OWN_PACKAGE)]
    key = exception + "|" + "|".join((own or frames)[:FRAMES])
    return hashlib.sha256(key.encode()).hexdigest()[:12]


# ---------------------------------------------------------------------------------------------
# The issue form's fields
# ---------------------------------------------------------------------------------------------

def fields(body):
    """The issue form's answers by label: "### Label" headings, each followed by its answer."""
    result = {}
    label = None
    for line in (body or "").splitlines():
        heading = re.match(r"^###\s+(.+?)\s*$", line)
        if heading:
            label = heading.group(1)
            result[label] = []
        elif label:
            result[label].append(line)
    return {k: "\n".join(v).strip() for k, v in result.items()}


def trace_of(body):
    """The stack trace: the form's "Stack trace" field, else the whole body (a pasted trace)."""
    trace = fields(body).get("Stack trace")
    if trace:
        return re.sub(r"^```\w*\n|\n```$", "", trace)
    return body or ""


MAX_DETAIL = 80


def quoted(value):
    """A reporter's answer as inline code: one short line that can't mention anyone, link or format."""
    text = " ".join(value.split()).replace("`", "'")
    if len(text) > MAX_DETAIL:
        text = text[:MAX_DETAIL - 1] + "…"
    return f"`{text}`"


def summary(issue):
    """The report's details for the comment on the crash's issue. Anyone can file a report, so
    its answers are quoted, never posted as they are."""
    f = fields(issue.get("body"))
    parts = [
        ("NoLockQS", f.get("NoLockQS version")),
        ("Android", f.get("Android version")),
        ("", f.get("Device and ROM")),
        ("in", f.get("Where it crashed")),
    ]
    text = ", ".join(f"{name} {quoted(value)}".strip() for name, value in parts
                     if value and value.strip() and value != "_No response_")
    return text or "no details given"


# ---------------------------------------------------------------------------------------------
# GitHub
# ---------------------------------------------------------------------------------------------

def api(method, path, data=None):
    request = urllib.request.Request(
        path if path.startswith("https://") else API + path,
        method=method,
        data=None if data is None else json.dumps(data).encode(),
        headers={
            "Authorization": "Bearer " + os.environ["GITHUB_TOKEN"],
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            payload = response.read()
            return json.loads(payload) if payload else None
    except urllib.error.HTTPError as error:
        sys.exit(f"::error::{method} {path} failed: HTTP {error.code} {error.read().decode(errors='replace')}")


def paged(path):
    page = 1
    while True:
        items = api("GET", f"{path}{'&' if '?' in path else '?'}per_page=100&page={page}")
        yield from items
        if len(items) < 100:
            return
        page += 1


def markers(repo, number):
    """The fingerprints this workflow left on the issue ("none": it asked for a stack trace)."""
    found = set()
    for c in paged(f"/repos/{repo}/issues/{number}/comments"):
        found.update(MARKER_RE.findall(c.get("body") or ""))
    return found


def comment(repo, number, text):
    api("POST", f"/repos/{repo}/issues/{number}/comments", {"body": text})


def main():
    repo = os.environ["GITHUB_REPOSITORY"]
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as event_file:
        issue = json.load(event_file)["issue"]
    number = issue["number"]
    labels = {label["name"] for label in issue.get("labels", [])}
    if LABEL not in labels or DUPLICATE_LABEL in labels or issue.get("pull_request"):
        print(f"#{number}: not a crash report to group.")
        return
    seen = markers(repo, number)
    if seen - {"none"}:
        print(f"#{number}: already grouped.")
        return

    fp = fingerprint(trace_of(issue.get("body")))
    if fp is None:
        if not seen:
            comment(repo, number, MARKER.format("none") + "\n"
                    "No stack trace was found in this report, so it can't be grouped with others yet. "
                    "Please edit the report to add one: the app's **Crash reports** card has it, or "
                    "the `NoLockQS` lines of a logcat.")
        print(f"#{number}: no stack trace found.")
        return

    # Every crash report, grouped ones too, to find this crash's issue and count its reports.
    same = [
        other for other in paged(f"/repos/{repo}/issues?labels={LABEL}&state=all&sort=created&direction=asc")
        if not other.get("pull_request") and other["number"] != number
        and fingerprint(trace_of(other.get("body"))) == fp
    ]
    groups = [other for other in same if DUPLICATE_LABEL not in {label["name"] for label in other["labels"]}]
    if not groups:
        comment(repo, number, MARKER.format(fp) + "\n"
                f"Crash fingerprint `{fp}`. Later reports of the same crash will be grouped here.")
        print(f"#{number}: new crash {fp}.")
        return

    group = groups[0]
    reports = len(same) + 1
    # Close the report first: if that fails, nothing else has changed.
    api("PATCH", f"/repos/{repo}/issues/{number}", {
        "state": "closed",
        "state_reason": "duplicate",
        "duplicate_issue_id": group["id"],
        "labels": sorted(labels | {DUPLICATE_LABEL}),
    })
    comment(repo, number, MARKER.format(fp) + "\n"
            f"Thanks! This is the same crash as #{group['number']} (fingerprint `{fp}`), so it has "
            f"been added there as report {reports}. Follow #{group['number']} for the fix.")

    reopen = group["state"] == "closed" and group.get("state_reason") == "completed"
    update = {"title": COUNT_RE.sub("", group["title"]) + f" (×{reports})"}
    if reopen:
        update.update(state="open", state_reason="reopened")
    api("PATCH", f"/repos/{repo}/issues/{group['number']}", update)
    note = f"Reported again in #{number}: {summary(issue)}. {reports} reports of this crash so far."
    if reopen:
        note += "\n\nThis issue was closed as fixed, but the crash is back, so it has been reopened."
    comment(repo, group["number"], note)
    print(f"#{number}: grouped into #{group['number']} ({fp}, {reports} reports).")


# ---------------------------------------------------------------------------------------------
# Self-test
# ---------------------------------------------------------------------------------------------

SAMPLE = """java.lang.RuntimeException: Unable to start receiver: boom
\tat android.app.ActivityThread.handleReceiver(ActivityThread.java:5012)
\tat com.example.nolockqs.NoLockXposedModule$startQuickSettingsGuard$1.onReceive(NoLockXposedModule.kt:371)
\tat android.os.Handler.dispatchMessage(Handler.java:107)
Caused by: java.lang.NullPointerException: Attempt to invoke virtual method on a null object
\tat com.example.nolockqs.NoLockXposedModule.setQuickSettingsDisabled(NoLockXposedModule.kt:545)
\tat com.example.nolockqs.NoLockXposedModule.access$setQuickSettingsDisabled(NoLockXposedModule.kt:12)
\t... 2 more
\tSuppressed: java.io.IOException: closing
\t\tat java.io.FileInputStream.close(FileInputStream.java:1)
"""


def self_test():
    sections = parse_trace(SAMPLE)
    assert [s[0] for s in sections] == ["java.lang.RuntimeException", "java.lang.NullPointerException"], sections
    assert sections[1][1] == [
        "com.example.nolockqs.NoLockXposedModule.setQuickSettingsDisabled",
        "com.example.nolockqs.NoLockXposedModule.access$setQuickSettingsDisabled",
        "com.example.nolockqs.NoLockXposedModule$startQuickSettingsGuard$.onReceive",
        "android.os.Handler.dispatchMessage",
    ], sections[1][1]
    fp = fingerprint(SAMPLE)
    assert fp and len(fp) == 12
    # Other line numbers, messages, lambda numbers and a newer version: the same crash.
    other = SAMPLE.replace(":545)", ":601)").replace("a null object", "null").replace("Guard$1", "Guard$2")
    assert fingerprint(other) == fp
    # Another exception, or another own frame: another crash.
    assert fingerprint(SAMPLE.replace("NullPointerException", "IllegalStateException")) != fp
    assert fingerprint(SAMPLE.replace("setQuickSettingsDisabled(", "isInteractive(")) != fp
    assert fingerprint("It crashed, no trace.") is None
    # As the issue form renders it.
    body = ("### NoLockQS version\n\n2.12\n\n### Android version\n\n17 (SDK 37)\n\n"
            "### Device and ROM\n\nGoogle Pixel 9 (tokay)\n\n### Where it crashed\n\nSystem UI\n\n"
            "### Stack trace\n\n```text\n" + SAMPLE + "```\n\n### What were you doing?\n\n_No response_\n")
    assert fingerprint(trace_of(body)) == fp
    assert summary({"body": body}) == "NoLockQS `2.12`, Android `17 (SDK 37)`, `Google Pixel 9 (tokay)`, in `System UI`", summary({"body": body})
    # A reporter's text can't ping anyone, link or break out of its quote.
    hostile = body.replace("Google Pixel 9 (tokay)", "@2B-4G10 see [fix](https://evil.example) `x`\n\n# big" + "a" * 200)
    device = summary({"body": hostile}).split(", ")[2]
    assert device.startswith("`@2B-4G10 see [fix](https://evil.example) 'x' # big") and device.endswith("…`"), device
    assert device.count("`") == 2 and len(device) == MAX_DETAIL + 2, device
    # A bare trace pasted into a plain issue.
    assert fingerprint(trace_of("It crashed:\n\n" + SAMPLE)) == fp
    # Without own frames, the top frames count.
    platform = "java.lang.IllegalStateException: x\n\tat android.a.B.c(B.java:1)\n\tat android.a.B.d(B.java:2)\n"
    assert fingerprint(platform) == fingerprint(platform.replace(":1)", ":9)"))
    assert COUNT_RE.sub("", "Crash: NPE in X.y (×3)") + " (×4)" == "Crash: NPE in X.y (×4)"
    print("self-test passed")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    else:
        main()
