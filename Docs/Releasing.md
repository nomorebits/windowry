# Releasing Windowry

This is the maintainer checklist. Public releases are produced from the exact tagged source.

## Repository setup

Enable squash merging only, use the PR title as the squash subject, leave the default body blank and enable automatic branch deletion. The [main branch ruleset](../.github/main-ruleset.json) requires up-to-date pull requests, resolved review threads and both GitHub Actions checks. It blocks deletion and force pushes to `main`. A solo maintainer can merge without a second reviewer.

From the upstream repository, an administrator can install the ruleset once the plan supports it. First list the rulesets and check whether **Windowry main** already exists. Run the POST command only when it is absent.

```sh
gh api repos/nomorebits/windowry/rulesets
gh api --method POST repos/nomorebits/windowry/rulesets --input .github/main-ruleset.json
gh api repos/nomorebits/windowry/rules/branches/main
```

Confirm the active rules require **Conventional PR title** and **Build, test and release gates**. Until enforcement is active, use the [checked merge command](../CONTRIBUTING.md#merging). Never grant a workflow an administrator token to configure branch protection.

## 1. Prepare the version

Follow [Semantic Versioning](https://semver.org/). Increase the patch for compatible fixes, minor for compatible features, and major for breaking changes. Review the actual changes since the last release before choosing the bump. A prerelease such as `1.1.0-rc.1` is supported. Windowry keeps build numbers in `CFBundleVersion` and excludes `+metadata` from release filenames and tags. The version script, CI and release workflow share the same validator. Use a lowercase `v` only on Git tags.

1. Group the release notes under the new version in `CHANGELOG.md`. Add the publication date when it is known.
2. Run `./Scripts/bump-version.sh <x.y.z> [build]` (SemVer; updates `Sources/WindowryKit/ControlProtocol.swift` and `App/Info.plist`).
3. Update the README version badge and download section for the new stable release. Run `./Scripts/verify-release.sh` locally.
4. Complete the automated and manual checks below before tagging. Pushing a version tag starts the publishing workflow.

## 2. Verify

Run the full [design review](Design.md#design-review-process) on the release candidate. Record results and unresolved risks before publishing.

`./Scripts/verify-release.sh` must pass:
- version sync between Swift and Info.plist,
- `swift build`, all Swift Testing tests,
- SwiftLint + SwiftFormat lint,
- universal arm64 + x86_64 app and CLI,
- bundle signature, required resources, network-link audit for the current network-free builds (no Network/CFNetwork/WebKit).

Before tagging, record the macOS version, processor and result of each manual check. Include macOS 26 and the latest supported system, Apple silicon and compatible Intel hardware, and both light and dark appearances. Check the sidebar and floating panels over light and dark desktops, then repeat with Reduce Transparency and Increase Contrast. The release gate checks the macOS 26.0 minimum in the bundle and in both architecture slices of the app and CLI.

- [ ] Start with no permissions. Check each setup page, skip optional access and verify that the menu opens Settings. Grant Accessibility and verify the status updates when you return.
- [ ] Snap a window on each display, switch Spaces, then disconnect a display. Check Auto Flow after closing, minimizing and restoring windows. In Off mode, dragging to an edge should show no Windowry preview.
- [ ] Set different margins on two displays. Move a window using the destination menu and both display shortcuts. Disable Auto Flow on one display. Confirm that only the other display tiles automatically.
- [ ] Disconnect and reconnect a secondary display in Snap Assist. Verify that surviving windows return once, closed windows stay closed and disabling recovery prevents moves.
- [ ] Try Command, Control and Option as switcher modifiers. Verify sticky selection, Escape, vertical search, preview sizes and middle-click targets. Test both ends of the Dock delay range and dismiss a preview before capture completes.
- [ ] In a disposable preferences domain, verify rule priority, title matching, and exclusions. Export settings, import them again and confirm malformed input leaves all preferences intact.
- [ ] With disposable windows, verify CLI filtering, inspection, centering, resizing and display transfers. Confirm that watch events contain no identifying window data.
- [ ] In Window Positioning, check each modifier with left and right drags, including each corner. Check ordinary clicks with no modifier, excluded windows, Auto Flow tiles and Off mode. Turn the modifier off and verify normal mouse handling returns.
- [ ] Check floating window boundaries on a secondary display and with zero margin. Enable centering, open a new window and confirm existing windows stay put. Snap a minimum-size app to a bottom corner and check the real frame after it settles. Repeat with Snap Suggestions, columns, Auto Flow and a recipe.
- [ ] Test rapid ⌘Tab and reverse cycling with several rows of windows. Check vertical search, Escape, current-app switching and the macOS switcher after disabling Windowry’s switcher. Test VoiceOver and Reduce Motion.
- [ ] In Snap Assist, snap by shortcut, menu and edge drag. Check the destination on a second display, Return and click placement, Escape and outside dismissal, multiple quarters, paging and occupied slots. Test optional minimized and other-display windows, exclusions, and the icon fallback without Screen Recording. Confirm no panel appears for Fill, Auto Flow, Off or the CLI.
- [ ] Verify Dock previews with and without Screen Recording. Change a document without changing its title and reopen the preview after several seconds.
- [ ] Save a disposable layout, preview it without moving windows, then restore it and undo the restore. Verify that only opted-in restores launch missing apps. Rename and delete the layout.
- [ ] Test a draft placement rule on a disposable window. Confirm that the result reflects rule priority and exclusions and leaves the window in place.
- [ ] Cancel shortcut recording by switching apps. Check native shortcuts in Snap Assist. Verify Check for Releases opens only the browser.

## 3. Release identity and upgrade checks

Public builds use the self-signed **nomorebits Windowry Release** certificate in `App/WindowryRelease.crt`. Apple has not notarized these builds. No trust settings are required for signing or verifying the certificate pin. The release signer is independent of the optional `Windowry Local Signing` development identity.

### Protect the key

- The release identity already exists. `Scripts/create-release-identity.sh` is for initial setup only. Recreating the same name produces a different key and can break permission continuity.
- Keep a separate encrypted backup of `~/Library/Application Support/nomorebits/Windowry Signing/release.p12`. Its random password is in the login Keychain under `io.github.nomorebits.windowry.release-signing`, account `nomorebits`. Back up that password separately. Never commit the private key, password or exported identity.
- GitHub Actions uses the **release** environment, limited to tags matching `v*`. The secrets `WINDOWRY_P12_BASE64` and `WINDOWRY_P12_PASSWORD` hold the Base64-encoded encrypted PKCS#12 and password. Both are available to the signing step. Only trusted maintainers should create version tags or change release workflows. Review the exact source commit and workflow before tagging.
- Check the certificate expiration with `openssl x509 -in App/WindowryRelease.crt -noout -enddate`. For a lost or compromised key, suspend publishing, remove both GitHub secrets, disclose the incident and explicitly review any key rotation. Publish the replacement fingerprint and warn users that permissions may reset. A self-signed certificate has no Apple revocation service.

### Test a release without publishing

```sh
WINDOWRY_SIGN_IDENTITY=adhoc ./Scripts/verify-release.sh
./Scripts/install-signing-tool.sh
./Scripts/sign-release.sh --local
./Scripts/package-release.sh --skip-build
```

The first build is an intermediate artifact. Packaging checks the pinned certificate and designated requirements before packaging and again after extracting the ZIP. Missing credentials or a different signer must block publication. For a manual GitHub Actions run, choose the version tag as the workflow ref. The workflow refuses branches.

### Verify permission continuity

1. On a separate Mac or test account, start with two distinct builds signed by the release key and the same bundle ID. Run `./Scripts/verify-upgrade.sh /path/to/old.app /path/to/new.app`. This verifies each build against the other's signing requirement and checks that the code hashes changed on both architectures.
2. Install the older build, grant Accessibility and Screen Recording, then quit and reopen. Run the bundled `windowry --json status`. Both `accessibilityTrusted` and `screenRecordingTrusted` must be true before the upgrade. Avoid sharing full CLI output because it can include window titles.
3. Quit and replace the app at the same path. Launch the newer build without touching either permission. Confirm that its version changed and both flags are still true. Exercise a snap and a thumbnail preview. Record the OS, architecture, build numbers and any prompt. A matching signature alone does not establish permission retention.

## 4. Package and publish

Verify that Git author, committer and tagger use the nomorebits alias and GitHub noreply email. Avoid personal signing keys that disclose a legal name or email. Merge the version change through a checked pull request. Create an annotated version tag on the verified commit on `main`, inspect its metadata, then push that tag.

- `./Scripts/package-release.sh` creates `build/release/Windowry-<version>-universal.zip` and `Windowry-<version>.dmg`. It verifies the extracted ZIP and disk image, then writes `Windowry-<version>-SHA256.txt`. Older releases are preserved.
- Release workflow `.github/workflows/release.yml` checks out the requested tag, verifies the commit, then runs verification, packaging and `gh release create` with notes identifying the self-signed, unnotarized build. Tags containing `-` (e.g. `v1.0.0-rc.1`) are marked prerelease.

### Verify the published files

1. Confirm the [Release workflow](https://github.com/nomorebits/windowry/actions/workflows/release.yml) ran on the intended commit and passed signing, packaging and publication.
2. From a trusted repository checkout, download both packages into a fresh directory. Set `version` to the published version without the leading `v`.

```sh
version=1.0.0
dest=$(mktemp -d)
gh release download "v$version" --dir "$dest"
(cd "$dest" && shasum -a 256 -c "Windowry-$version-SHA256.txt")
ditto -x -k "$dest/Windowry-$version-universal.zip" "$dest/zip"
./Scripts/verify-signing.sh "$dest/zip/Windowry.app"
hdiutil verify "$dest/Windowry-$version.dmg"
mkdir "$dest/mount"
hdiutil attach -readonly -nobrowse -mountpoint "$dest/mount" "$dest/Windowry-$version.dmg"
./Scripts/verify-signing.sh "$dest/mount/Windowry.app"
diff -qr "$dest/zip/Windowry.app" "$dest/mount/Windowry.app"
hdiutil detach "$dest/mount"
```

3. Confirm both checksum entries pass, both apps pass signature verification and the comparison reports no differences. Investigate any failure before opening the app.
4. Test a browser download on a clean account for Gatekeeper behavior, launch, setup and CLI version and help output. Check for unexpected login items or preferences. Follow [Verify permission continuity](#verify-permission-continuity) for the live upgrade test.

## 5. Offline and updates policy

- Windowry is **offline by default**: core features must work without network access, and there is no telemetry, accounts, remote config or hidden background networking. The current 1.x release line intentionally ships network-free; the release gate checks this with `otool -L` (no `Network`, `CFNetwork` or `WebKit`).
- App **Check for Releases…** opens `https://github.com/nomorebits/windowry/releases` in the browser; current builds make no in-app network calls.
- Windowry uses the browser for release downloads. Revisit signing, notarization and update verification before introducing an in-app updater.
- Any proposed online feature (for example an opt-in updater, recipe sync or gallery) needs prior approval and must be: off by default; explicit opt-in and user-initiated; documented in `PRIVACY.md` and the README before release; isolated so all core window management remains fully offline. Update the release audit only to allow the specifically reviewed networking code, never as a blanket removal. Never add silent background requests.
