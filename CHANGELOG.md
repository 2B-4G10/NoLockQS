# Changelog

Each release on GitHub and in the Xposed Modules Repository takes its notes from its section here.
A section starts with `## v<version>`, then an optional one-line summary as a quote, then any of
these groups: `### ✨ Highlights`, `### 🐞 Fixes`, `### 🔄 Changes`, `### 🧹 Under the hood`.
A release without a section gets notes made from its commits.
The [What's new](https://2b-4g10.github.io/NoLockQS/) page shows this file, release by release.

## v3.1

> The app connects to Vector after every restart again.

### 🐞 Fixes

- **🔌 No more greyed-out switches after a restart.** When System UI woke NoLockQS before your first unlock, Vector couldn't hand the app its connection yet and then waited a minute before trying again, so the app's switches could stay greyed out with "Enable NoLockQS in Vector" even though the protections were running. The app now takes the connection even before the first unlock, and no longer restarts itself when you open it.

## v3.0

> A major release: see who tried to get into your phone.

### ✨ Highlights

- **📸 Intruder photo.** Turn on **Intruder photo** under **Blocked attempts**, and after every wrong PIN, pattern or password, or a fingerprint or face that isn't recognized on the lock screen, the front camera silently takes a photo: no shutter sound, no flash, nothing on the screen (Android still shows its camera dot for a moment). The photo is named with the date and time, such as `intruder_2026-12-23_09-51-07.jpg`, and shows next to its entry in the history. Tap it to view it, save it to your gallery (Pictures/NoLockQS) or delete it; **Clear history** deletes all photos too. Photos stay on your phone, and at most one is taken every 5 seconds. Off until you turn it on.

## v2.20

> A cleaner, shorter main screen.

### 🔄 Changes

- **🪄 New look.** The main screen is shorter and easier to scan: a compact header, shorter text, theme and diagnostics together under **Settings**, and support and the developer in one card. The history shows the newest 4 entries, with **Show all** for the rest.

## v2.19 · 2026-12-21

> NoLockQS now catches the boots where System UI started without it.

### 🐞 Fixes

- **🔁 Protected after every boot.** On some cold boots, Vector starts System UI a moment before it can load modules, so System UI ran without NoLockQS and Quick Settings opened on the lock screen until System UI restarted. NoLockQS now checks System UI shortly after every boot and, if it started without the module, restarts it once on its own, which brings the protection back. If a restart doesn't help (for example when System UI isn't in NoLockQS's scope), it stops trying after two boots and says so in **Diagnostics**.

## v2.18 · 2026-12-21

> A maintenance release that keeps NoLockQS on the newest toolchain and libraries.

### 🧹 Under the hood

- **AndroidX Core** 1.19.1 → 1.20.0

## v2.17 · 2026-12-19

> NoLockQS can no longer trap a phone in a restart loop.

### ✨ Highlights

- **🛟 Safe mode.** If System UI restarts 3 times in a row soon after starting, or System Framework (the whole phone) 2 times, NoLockQS stays out of it and the phone starts as if it weren't installed, well before Android's own rescue steps, which can end in a factory reset prompt. The app shows it under **Crash reports**. Update or reinstall NoLockQS to turn the protections back on.
- **🧯 Errors stay contained.** An error in NoLockQS's own timers, listeners or receivers inside System UI or System Framework is now caught and kept for a crash report, instead of restarting System UI or the phone.

## v2.14 · 2026-12-18

> Quick Settings stays blocked on the newest Android 17 builds, and the first minutes after a restart are fixed.

### 🐞 Fixes

- **🛡️ Quick Settings blocked on Android 17 QPR2.** On builds that use the new scene container, System UI moved the code that opens Quick Settings to a new class, so the lock screen could let it through. NoLockQS now blocks it there too. Older builds work as before.
- **🔁 After a restart, before the first unlock.** The app closed with an error when System UI woke it before you had unlocked once, so blocked attempts and failed unlocks in that time were not saved, and v2.13 showed a crash report after every restart. They are saved now, with no crash report.
- **🟢 Module status after a restart.** Opening the app the first time after a restart no longer shows **Module inactive** while the protection already works, or the wrong theme.

### 🔄 Changes

- The history's wording says what it lists: blocked power menus, requests to open Quick Settings and failed unlocks. A plain pull-down only shows notifications and isn't listed.

## v2.13 · 2026-12-18

> Errors of NoLockQS's own can now be reported in one tap, and each crash gets one issue.

### ✨ Highlights

- **🐞 Crash reports.** If NoLockQS runs into an error in System UI, System Framework or the app, it keeps the details and a quiet notification tells you. A new **Crash reports** card under **Troubleshooting** shows what happened, and **Report on GitHub** opens an issue with everything filled in: you read it and send it yourself. Nothing leaves your phone before you do, and NoLockQS still has no internet permission.
- **🧩 One issue per crash.** Reports of the same crash, from anyone, are grouped into one issue on GitHub, which counts them and lists each phone and version. A fixed crash that comes back reopens its issue.

### 🔄 Changes

- The **Diagnostics report** lists the crashes caught too.
- **A What's new page.** Every release's notes, on one page: [2b-4g10.github.io/NoLockQS](https://2b-4g10.github.io/NoLockQS/).
- **A fresh README** with new screenshots and a feature banner.

### 🧹 Under the hood

- **Safer automatic updates.** Before an update is released, it is checked for known security vulnerabilities (from [osv.dev](https://osv.dev)), together with every library in the APK. An update with one is left out, and a vulnerable release is held back. Each update must also pass Android lint.
- **Early warning for Android changes.** New Magisk, Vector and Android releases, and changes to the System UI classes NoLockQS hooks, are now watched, so a fix can be ready before you hit a problem.
- **Hardened crash reporting.** The details of a crash report are quoted safely, and the build never sees the workflow's token.

## v2.12 · 2026-12-15

> A maintenance release that keeps NoLockQS on the newest toolchain and libraries.

### 🧹 Under the hood

- **Gradle** 9.9.3 → 9.9.4

## v2.11 · 2026-12-07

> A maintenance release that keeps NoLockQS on the newest toolchain and libraries.

### 🧹 Under the hood

- **Kotlin** 2.4.21 → 2.5.0

## v2.10 · 2026-11-28

> A brand-new glass look, light or dark your way, and an icon for every kind of attempt.

### ✨ Highlights

- **🫧 Glass design.** Material You is out. Frosted, see-through cards now float over soft violet, teal and pink glows, in light and in dark. Dialogs blur what's behind them, and the logo sits right on the glass.
- **🌓 Light, dark or same as device.** A new **Appearance** card lets you pick the app's theme. **Same as device** follows your phone as it switches. Your choice applies at once and sticks.
- **🔢 An icon for every attempt.** Each entry in the history, and its alert, shows what was tried: a wrong PIN, pattern or password, a fingerprint or face that wasn't recognized, Quick Settings or the power menu. Each kind has its own color, so you can tell them apart at a glance.

### 🔄 Changes

- **The Support card is dark in dark mode** (it used to stay light purple on Android 17).
- **Easier to read.** The Ko-fi button is a deeper blue, screen readers read each history row as one item, and **Clear history**'s confirm button is red, since it can't be undone.
- **A shorter, livelier README** with new screenshots and ROM logos in the compatibility table.

### 🧹 Under the hood

- Android lint runs on every CI build, and errors fail it
- Every change is checked for leaked secrets
- Gradle 9.9.3 and Android Gradle Plugin 9.5.3

## v2.9 · 2026-11-27

> Know when someone tries your locked phone or its lock, troubleshoot in one tap, and use NoLockQS in Arabic or Chinese.

### ✨ Highlights

- **Blocked-attempt alerts.** When the power menu or Quick Settings is refused on a locked phone, NoLockQS tells you once you unlock. The alert makes no sound and never shows on the lock screen, so whoever holds the phone isn't warned. Turn it off any time under **Blocked attempts → Alert me**.
- **Failed unlock alerts.** A wrong PIN, pattern or password on the lock screen, or a fingerprint or face that isn't recognized, is logged and alerted the same way. Only the time and the kind are kept, never what was entered.
- **Attempt history.** Every blocked attempt is kept in the app with its time, the newest first, and **Clear history** wipes it. Attempts made before the first unlock after a restart are kept too.
- **Diagnostics report.** One tap lists your device, which protections are hooked and, with root, NoLockQS's own log, ready to share or copy when you report a problem. Nothing personal is included.
- **العربية and 简体中文.** The app now speaks Arabic, with a right-to-left layout, and Simplified Chinese. Pick the language in Android's per-app language settings, or let it follow the phone.

### 🔄 Changes

- **Support on Patreon or Ko-fi.** The support card has two matching buttons in each service's own colors: [Patreon](https://www.patreon.com/c/Dossary) and, new, [Ko-fi](https://ko-fi.com/Q8G429G7HX). The README shows the same pair.
- **About card.** The app now shows the developer's logo, which links to [github.com/2B-4G10](https://github.com/2B-4G10).
- **Quick Settings is back the moment you unlock.** The module now follows System UI's own lock events instead of checking the lock state every second. The 1-second check stays only as a fallback on builds where those events can't be followed.
- **Beyond Pixels.** NoLockQS works on ROMs with near-stock (AOSP) System UI as well as on Pixels, and the app and README now say so.

> [!NOTE]
> Allow notifications for NoLockQS when it asks, so the alerts can reach you.

## v2.8 · 2026-11-08

> Quick Settings no longer gets stuck hidden on an unlocked phone.

### ✨ Highlights

- **Quick Settings is always back after unlocking.** The real cause of the rare "only notifications" shade on an unlocked phone is found and fixed. System UI runs a few services, such as the screenshot service, in processes of their own, and the module's lock guard ran in each of them. Android freezes such a process soon after its job is done, and a frozen process never hears the unlock, so its Quick Settings switch stayed on. The module now works only in System UI's main process.

### 🧹 Under the hood

- The Battery Saver resync and the disable-flags watch from v2.7 are gone, since they chased the wrong cause
- Gradle 9.9.0 and Android Gradle Plugin 9.5.1

> [!NOTE]
> Reboot (or restart System UI) once after updating, to clear any switch an older version left behind.

## v2.7 · 2026-11-02

> A safety net for Quick Settings after unlocking, and a log line that names the culprit.

### 🐞 Fixes

- Quick Settings could now and then stay hidden (only notifications showing) on an unlocked phone after Battery Saver turned on. The module now sends its Quick Settings switch again whenever Battery Saver or the system configuration changes, and if System UI is still told to hide Quick Settings a second after an unlock, the module lifts its own switch instead of waiting for a lock event

### 🧹 Under the hood

- If Quick Settings is ever hidden on an unlocked phone by something other than the module, the module log now says so, with the flags and the Battery Saver state

> [!NOTE]
> v2.8 found the real cause of this bug and replaced these workarounds with a proper fix.

## v2.6 · 2026-10-31

> A clean, see-through lock screen on the classic shade, and Quick Settings always back after unlocking.

### ✨ Highlights

- **See-through shade on the lock screen.** On the classic shade (Android 16 and older, and ROMs built on it), pulling down or expanding a notification on the lock screen no longer shows an empty Quick Settings panel above the notifications ([#12](https://github.com/2B-4G10/NoLockQS/issues/12)). Only the notifications show.

### 🐞 Fixes

- Quick Settings could stay blocked after unlocking while Extreme Battery Saver was on. While Quick Settings is off, the module now checks the lock state again every second with the screen on, and whenever Quick Settings is opened, so it is back as soon as the phone is unlocked

## v2.5 · 2026-10-28

> Lock-screen notifications work again, while Quick Settings stays locked away.

### ✨ Highlights

- **Expand and act on notifications from the lock screen.** Notifications can be tapped and expanded again, with their action buttons ([#12](https://github.com/2B-4G10/NoLockQS/issues/12)).
- **A sturdier block.** Quick Settings is now switched off with Android's own Quick Settings switch while the phone is locked: the tiles are hidden and can't be reached by any pull-down or app, and the rest of the lock screen works as normal.

### 🧹 Under the hood

- Leaner module: the touch blocking and the internal System UI hooks it relied on are gone, which leaves far fewer places for an Android update to break
- Android Gradle Plugin 9.5.0

## v2.4 · 2026-10-20

> Quick Settings stays closed on the lock screen whatever opens it, on Android 15, 16 and 17.

### ✨ Highlights

- **Apps can't open Quick Settings on the lock screen.** Requests from apps, accessibility services and `cmd statusbar` to expand the shade or Quick Settings are now refused while the phone is locked. Before, only finger pulls were blocked.
- **The app shows the real state, and fixes the scope for you.** If System UI or System Framework is missing from Vector's scope, the status card says which one, and a tap asks Vector to add it. It no longer shows "Module inactive" while the protection is running.

### 🐞 Fixes

- Android 17: swipe up to unlock works again after a blocked pull from the middle of the screen

### 🧹 Under the hood

- Android 17's new scene layer is covered as well
- Hook targets that exist on none of Android 15, 16 or 17 are removed, and each System UI class and method is hooked only once
- README: Android 17 needs Magisk 31.0+ and a Vector canary, and the scope the module needs is spelled out
- Gradle 9.8.2

## v2.3 · 2026-10-15

> The lock-screen pull-down is now stopped at the source.

### ✨ Highlights

- **Pull-down blocked at the touch layer.** On current Pixels, Quick Settings / Control Center could still be pulled down on the lock screen. While the phone is locked, any downward pull on the lock screen is now stopped at the source: from the top, the middle, or with two fingers. The block no longer depends on System UI's internal names.

### 🐞 Fixes

- The lock check is reliable inside System UI

### 🧹 Under the hood

- The module log now records what it hooks and what it sees, so a single log pinpoints anything left

## v2.2 · 2026-10-15

> Support for the scene-container System UI on current Pixels.

### 🐞 Fixes

- On the scene-container System UI (Android 16+ "Flexiglass", the current Pixel), the lock-screen pull-down and the two-finger Quick Settings pull opened the shade and Control Center again, because they now settle through a new path the previous build did not cover. That path is refused while locked, so the shade and Quick Settings stay out of reach on the lock screen

## v2.1 · 2026-10-15

> Blocked anywhere on the lock screen, not just at the top.

### 🐞 Fixes

- Pulling down from the middle of the lock screen opened the shade with Quick Settings. It is now blocked anywhere on the lock screen, and if the shade still opens over the lock screen some other way (a two-finger pull, a tapped notification), it closes at once

### 🧹 Under the hood

- Kotlin 2.4.21 and Gradle 9.8.1

## v2.0 · 2026-10-02

> A polish release: a proper description in Vector, and the newest Android 17 SDK.

### ✨ Highlights

- **NoLockQS describes itself in Vector.** Vector's module list now shows what NoLockQS does under its name.

### 🧹 Under the hood

- Built with Kotlin 2.4.20 and against the newest Android 17 SDK (API 37.2)
- Cleaner code: the legacy Xposed entries are gone from the manifest, as Vector reads the module from its libxposed files, and lint reports no warnings

> [!TIP]
> Installs over v1.9 as an update.

## v1.9 · 2026-09-29

> NoLockQS is now in the Xposed Modules Repository.

### ✨ Highlights

- **Install and update from Vector's Store.** Every release is now also published to the Xposed Modules Repository ([modules.lsposed.org](https://modules.lsposed.org/module/io.github.i2B4G10.NoLockQS)).

### 🔄 Changes

- The package name is now `io.github.i2B4G10.NoLockQS`, the name the repository lists it under

> [!IMPORTANT]
> One-time reinstall: uninstall the previous NoLockQS, install this one, then enable it again in Vector for System UI and System Framework.

## v1.8 · 2026-09-28

> Choose exactly what gets blocked.

### ✨ Highlights

- **Switch each protection on or off.** Turn Quick Settings and power menu blocking on or off separately: tap a box in the app, green means on and grey means off.
- **A smarter status card.** It now says what is blocked, and turns red when every protection is off.

### 🔄 Changes

- The heart in the support section is now red

### 🧹 Under the hood

- A weekly check keeps the Android SDK, Gradle, the Android Gradle Plugin and libxposed up to date

## v1.7 · 2026-09-28

> Seamless updates from here on.

### ✨ Highlights

- **Signed with a permanent key.** After this one-time reinstall, future updates install over the previous version.

## v1.6 · 2026-09-27

> A redesigned module screen.

### ✨ Highlights

- **New module screen:** a status card that turns green or red, a list of what is blocked while the phone is locked, and a cleaner header
- **Support NoLockQS on Patreon** straight from the app

## v1.5 · 2026-09-27

> A fresh Material You look.

### ✨ Highlights

- **Refreshed module screen:** Material You colors, a status card, and a layout that stays clear of the status bar and scrolls in any orientation

### 🔄 Changes

- NoLockQS is now licensed under the Apache License 2.0

## v1.4 · 2026-09-25

> The power menu joins the lock, and the hooks are ready for new Android releases.

### ✨ Highlights

- **Power menu blocked on the lock screen** for every trigger (enable System Framework in the scope)
- **New app icon**

### 🐞 Fixes

- A gesture that starts in the dead-zone is blocked until the finger lifts, not just its first touch
- The module status screen shows ACTIVE again, plus the installed version

### 🧹 Under the hood

- Hooks resolve from fallback lists, so new Pixel and Android releases keep working, including the new scene-container shade
- Hot reload now moves live hooks to the updated code
- Android Gradle Plugin 9.4.1, Gradle 9.8.0 and core-ktx 1.19.1

## v1.3

> A dead-zone that fits every screen.

### ✨ Highlights

- **Dead-zone measured live** from the window insets (status bar and display cutout), so it adapts to rotation, screen size, density and punch-hole cutouts

### 🧹 Under the hood

- Density-safe fallback instead of a hardcoded pixel value
- Hardened hooks: precise `dispatchTouchEvent` resolution and safe failure logging

## v1.2 · 2026-08-26

> A dynamic dead-zone, and the power menu is next.

### ✨ Highlights

- **Dynamic dead-zone** for more devices and layouts

### 🐞 Fixes

- Status bar icons are no longer hidden

### 🔄 Changes

- Power menu blocking is on the way

## v1 · 2026-08-19

> The first release.

### 🐞 Fixes

- Compatibility with older Android versions
