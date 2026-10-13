# Packaging and notarization checklist

No release has been made. This is the checklist for the owner; items marked (owner) need accounts, certificates or Xcode that the automated run does not have.

## Pre-flight
- [ ] `./scripts/verify.sh` passes, including `swift test` under full Xcode (owner).
- [ ] `VERSION`, `Info.plist` and `SIDECAR_VERSION` agree; `CHANGELOG.md` updated; bump `CFBundleVersion`.
- [ ] Manual journey in `docs/product/alpha-release-checklist.md` completed.

## Build
- [ ] `CONDUIT_NO_LAUNCH=1 ./scripts/build.sh` produces `dist/Conduit.app` (release build; bundles sidecar, icons, and `cua-driver`/`hermes` only if installed on the build machine; decide whether to bundle them).
- [ ] Decide the sandbox question: `Conduit.entitlements` enables the App Sandbox, which conflicts with spawning `python3` and Accessibility control. Either distribute outside the Mac App Store without sandbox (Developer ID) or redesign (owner).
- [ ] Python: the app relies on the system `python3` (Command Line Tools). Decide whether to bundle a runtime or document the requirement.

## Sign and notarize (owner)
1. Developer ID Application certificate in the login keychain.
2. `codesign --force --options runtime --timestamp --entitlements <hardened-runtime entitlements> --deep --sign "Developer ID Application: <name>" dist/Conduit.app`
3. `ditto -c -k --keepParent dist/Conduit.app dist/Conduit.zip`
4. `xcrun notarytool submit dist/Conduit.zip --keychain-profile <profile> --wait`
5. `xcrun stapler staple dist/Conduit.app` and `spctl --assess --type execute -vv dist/Conduit.app`
6. Tag `v<VERSION>` and publish the notarized zip (owner decision).

## Missing for distribution
LICENSE (owner choice), signing identity, notarization credentials, Sparkle or other update channel (none today).
