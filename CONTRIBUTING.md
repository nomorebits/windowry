# Contributing to Windowry

Thanks for considering a contribution! Windowry is a small, privacy-first macOS window manager. We value careful fixes and polish over feature count.

## Ground rules

- **License & sign-off:** contributions are accepted under **GPL-3.0-or-later**. Sign every commit off with `git commit -s` (Developer Certificate of Origin: you certify you wrote the change or have the right to submit it). No CLA.
- **Offline by default:** do not add telemetry, analytics, crash uploads, accounts or remote config, and do not add network calls that happen without an explicit user action. Normal contributions keep the app/CLI free of `Network`, `CFNetwork` and `WebKit` so the linkage audit passes. Any proposed opt-in online feature needs prior issue discussion, a [PRIVACY.md](PRIVACY.md) update and an explicit review of the audit. “Check for Releases…” only opens the user’s browser.
- **No feature bloat:** new features should replace/simplify something or be compelling enough to justify maintenance. Prefer polishing existing features, accessibility and performance. Open an issue to discuss larger changes before writing code.
- **Respect permissions:** Accessibility is required; Screen Recording stays optional with graceful fallback.
- **Be kind:** read [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## Development setup

Requires macOS 26 or later, Swift 6.2 or later and the macOS 26 SDK or later. The Xcode 26 Command Line Tools are sufficient. Keep both arm64 and x86_64 builds working.

```sh
git clone https://github.com/nomorebits/windowry.git
cd windowry
./Scripts/create-dev-identity.sh   # optional local signing cert; keeps TCC grants stable across rebuilds
./Scripts/build-app.sh release     # universal app + CLI → build/Windowry.app
./Scripts/test.sh                  # Swift Testing suites
./Scripts/verify-release.sh        # full release gate (lint, tests, universal build, linkage audit)
```

- Optional lint: `brew install swiftlint swiftformat`, then `swiftlint lint --config .swiftlint.yml Sources Tests` and `swiftformat --lint Sources Tests --config .swiftformat`.
- The codebase is split into pure `WindowryKit` (unit tested), `WindowryMac` (AppKit/Accessibility), `WindowryApp` (menu-bar app/SwiftUI) and `WindowryCLI` (local Unix socket client).
- All targets use Swift 6 language mode. Keep UI state on the main actor and socket I/O on the control queues. Event taps use dedicated run loops and synchronize shared state with locks.
- `WindowryCoordinator.swift` owns shared state and lifecycle. Feature implementations live in `WindowryCoordinator+*.swift`. Settings navigation lives in `SettingsView.swift`, with one view per category and shared controls in `SettingsComponents.swift`.
- GUI paths involving Accessibility, Screen Recording, Dock Preview, menus and onboarding need manual testing on a real macOS desktop; describe what you tested in the PR.

### Updating a local installation

For development Macs with an existing copy in `/Applications/Windowry.app` signed with **Windowry Local Signing**, run `./Scripts/update-local.sh` after app changes. Skip this step for documentation-only edits. Use it only on a Mac where you want the running installation replaced.

The command runs the release checks, builds and signs both architectures, verifies the installed and new signatures, and saves a ZIP backup under `build/Windowry-backup.*/`. It then quits Windowry, swaps the bundles, reopens Settings and compares Accessibility and Screen Recording before and after. If the new app fails to respond, it attempts to restore the previous copy. A permission change is reported without resetting any grants.

This command requires the existing local identity. It refuses ad-hoc and public release installations. It does not publish a release.

## Reporting bugs & proposing features

Use the GitHub issue templates. For bugs include macOS version, Windowry version/build (Settings → About → **Copy Version Info**), steps, expected/actual, and redacted relevant logs. Never include private window titles or screenshots containing personal data.

Security issues: follow [SECURITY.md](SECURITY.md), not public issues.

## Pull requests

Use a [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/) title. GitHub uses the PR title for the squash commit. One PR should describe one change. Intermediate commits may use other wording and still need sign-off.

| Example | Use |
| --- | --- |
| `fix(settings): refresh permission status on return` | Correct existing behaviour |
| `feat: add keyboard navigation to layout recipes` | Add a feature |
| `perf: reuse thumbnail buffers` | Improve performance |
| `docs: clarify the installation steps` | Update documentation |
| `refactor(cli)!: change the status output format` | Indicate a breaking change with `!` |

Allowed types are `feat`, `fix`, `perf`, `docs`, `refactor`, `test`, `chore`, `ci`, `build`, `style` and `revert`. Use a lowercase scope when helpful. Explain breaking changes and migration steps in the PR body. Check a title locally with `python3 Scripts/check-policy.py title "fix: restore saved layouts"`.

### Before submitting

For interface changes, follow the [design review process](Docs/Design.md#design-review-process) and include evidence in the pull request.

- Keep changes focused; update `CHANGELOG.md` for user-visible changes and docs/screenshots when behavior or UI changes.
- Add tests for pure logic in `WindowryKit`; update or add manual test notes for GUI behavior.
- Run `./Scripts/verify-release.sh` before pushing.
- Sign off commits (`git commit -s`).
- UI text should be concise, plain-language and avoid unexplained jargon (e.g. write “automatically arranges windows into tiles”, not “BSP”).
- By contributing you agree your contribution is licensed under GPL-3.0-or-later and that the Windowry name/icon policy in [TRADEMARK.md](TRADEMARK.md) applies.

### Merging

Maintainers use **Squash and merge** after **Conventional PR title** and **Build, test and release gates** pass. Resolve review threads and update the branch with the latest `main` first. GitHub deletes eligible merged branches automatically.

From a trusted, up-to-date checkout of `main`, use the GitHub CLI and Python 3 to check an upstream PR. Replace `123` with the PR number.

```sh
./Scripts/merge-pr.py 123
./Scripts/merge-pr.py 123 --merge
```

The first command is read-only. The second checks again and pins the merge to the checked head commit. The helper applies only to merges made through it. See [repository setup](Docs/Releasing.md#repository-setup) for server-side enforcement.
