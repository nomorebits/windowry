<!-- Use a Conventional Commit title such as fix(settings): refresh permissions. The title becomes the squash commit subject. -->

## Summary

<!-- What problem does this solve? Link issues if relevant. -->

## Changes

<!-- Describe the user-visible changes. For breaking changes, add ! to the title and explain migration here. -->

## Verification

<!-- Mark unrelated checks N/A. Include the commands and results or explain any gaps. -->

- [ ] `./Scripts/verify-release.sh` passes locally (or explain what could not run)
- [ ] Added/updated tests for pure logic (WindowryKit) where applicable
- [ ] Manually tested GUI behavior on macOS (describe what and which macOS version)
- [ ] No telemetry or hidden background networking added; the network-link audit passes (or approved opt-in online behavior is documented in `PRIVACY.md`)
- [ ] Updated `CHANGELOG.md` and docs/screenshots for user-visible changes
- [ ] Kept scope focused; no unexplained jargon in UI copy
- [ ] Commits signed off under GPL-3.0-or-later (`git commit -s`)

## Screenshots / notes

- [ ] For UI changes, completed the [design review](https://github.com/nomorebits/Windowry/blob/main/Docs/Design.md#design-review-process) or recorded outstanding checks below.

<!-- Surface and task, build and macOS, input and appearance, evidence, outstanding risks and owner. -->

<!-- Redact personal window titles and data. -->
