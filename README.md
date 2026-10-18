# IPA Strong Sign — native iOS SwiftUI starter

This is a real SwiftUI iOS application **source project**, not an IPA binary or an HTML mockup.

## Features implemented
- Original IPA Strong icon and branding, dark Arabic RTL interface.
- Five tabs: home, files, signing, certificates, settings.
- Import `.ipa`, `.p12`, `.mobileprovision`, `.cer`, `.crt`, `.pem` from Files into app Documents.
- Persist local file metadata, search IPA library, share and delete files.
- Link to https://t.me/ipastrong.

## Not implemented
- IPA signing, installing, certificate validation, background downloads, source feeds, Zsign server integration.
- No proprietary signing engine or backend code was copied from third-party apps.
- The signing button is intentionally disabled. This project is not a working IPA signer yet.

## Build (macOS Xcode or a compatible remote macOS builder required)
1. Install Xcode and XcodeGen (`brew install xcodegen`).
2. Run `xcodegen generate` in this directory.
3. Open `IPA_Strong_Sign.xcodeproj` in Xcode.
4. Select a valid Apple development team, build, and install on iPhone.

An iPhone alone cannot compile this SwiftUI project using the normal Apple toolchain. No IPA build or device runtime test was performed in this environment.

## Next engineering steps
1. Build and test UI and file importer on iPhone.
2. Integrate a **licensed** signing engine with explicit certificate/key handling and provisioning-profile validation.
3. Implement background URLSession transfers and file installation UX, testing iOS restrictions.
4. Integrate an authorized backend API after documenting its protocol; do not assume that Zsign's private server supports third-party clients.
5. Add source feed browsing, search, localization and regression tests.

## Notes
The design borrows general UX patterns from popular signer apps, but uses an independent layout and branding. Certificates are stored as files in the app Documents directory in this prototype; production should use appropriate data protection and secure key handling before supporting real signing.
