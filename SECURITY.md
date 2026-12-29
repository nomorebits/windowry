# Security Policy

## Supported versions

Security fixes target the latest released version of Windowry. Please update to the newest release before reporting an issue.

## Verify a download

Official releases use the self-signed **nomorebits Windowry Release** certificate. Apple has not notarized these builds. Check the download checksum and follow the [signature verification instructions](README.md#signing-and-verification) from a trusted checkout. The verification script checks the certificate on both the app and the bundled CLI.

The [release certificate](App/WindowryRelease.crt) has SHA-256 fingerprint `270cc13c3cdae9f4c44af839a911931005134b3f23f0c7dc9047f2278218aa46`. The certificate name alone cannot establish authenticity.

If the checksum or signature differs, do not launch the app. Report the download URL, filename, version and observed checksum privately using the instructions below. Remove any temporary access tokens from the URL.

## Reporting a vulnerability

**Do not open a public issue for security-sensitive reports.** Use GitHub’s **private vulnerability reporting** on this repository (Security → Report a vulnerability). If unavailable, contact [@nomorebits](https://github.com/nomorebits) privately.

Please include the Windowry version/build, macOS version, reproduction steps and impact. We aim to acknowledge reports within a few days and will coordinate a fix and disclosure timeline with you.

## In scope

- Privilege/security boundary issues involving Accessibility or Screen Recording permissions
- Code execution, path traversal or unsafe update/LaunchAgent handling
- Unexpected network access, telemetry or data collection contrary to [PRIVACY.md](PRIVACY.md)
- Release artifact or signing/key-handling problems

## Out of scope

- Issues requiring a malicious local administrator or already-compromised session
- macOS bugs in Accessibility/ScreenCaptureKit themselves (report those to Apple)
- Feature requests or styling issues — use GitHub issues.

Please redact personal window titles, file paths and other private information from logs or screenshots.
