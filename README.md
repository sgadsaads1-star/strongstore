# IPA Strong Sign — native iOS SwiftUI starter

This is a real SwiftUI iOS application **source project**, not an IPA binary or an HTML mockup.

## Features implemented
- Original IPA Strong icon and branding, dark Arabic RTL interface.
- Five tabs: home, files, signing, certificates, settings.
- Import `.ipa`, `.p12`, `.mobileprovision`, `.cer`, `.crt`, `.pem` from Files into app Documents.
- Persist local file metadata, search IPA library, share and delete files.
- Link to https://t.me/ipastrong.

## Semi-Local OTA installation (`IPA_Strong_Sign/SemiLocalInstall.swift`)
- One install method only: the signed IPA stays on the iPhone and is streamed from `http://127.0.0.1:8080/<SESSION_UUID>.ipa`.
- Embedded server uses Apple's `Network.framework` (`NWListener`) bound to IPv4 loopback with `acceptLocalOnly`; no third-party dependency.
- Supports GET/HEAD, `Content-Length`, `application/octet-stream`, single `Range` requests (206/416), 256 KB streaming chunks; unknown paths return 404. Also serves `/install` (fallback page with an explicit Install button).
- Metadata (`CFBundleDisplayName`/`CFBundleName`, `CFBundleIdentifier`, `CFBundleVersion`) is read from `Payload/*.app/Info.plist` of the final IPA via a minimal ZIP central-directory reader (ZIP64-aware, no full unzip).
- Manifest: `https://api.palera.in/genPlist?bundleid=…&name=…&version=…&fetchurl=…` built with `URLComponents` (`+` escaped as `%2B`), then the whole URL is percent-encoded into `itms-services://?action=download-manifest&url=…`. Before opening, the app checks the local route with a raw TCP HEAD and checks that the manifest response is a plist containing the exact local URL.
- States: Preparing local server → Ready to install → Waiting for iOS → Sending IPA (real byte progress) → Handed off to iOS / Error / Cancelled. It never says "Installed".
- Port 8080 busy → error + retry. Repeat taps tear down the previous session first. 180 s request timeout, 15 min session expiry, cancel button, background-task time while serving.
- Only app name, bundle ID, version and the local URL go to api.palera.in. No IPA bytes, .p12 or .mobileprovision. Make sure that service's operator permits this use.
- Because there is no signing engine yet, the Install button in the Signing tab installs the **selected IPA as-is**, so it must already be signed for the device. When a signing engine is added, call `InstallCoordinator.shared.install(signedIPA:)` with the output path.

## Not implemented
- IPA signing, certificate validation, background downloads, source feeds, Zsign server integration.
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
