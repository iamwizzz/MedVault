# MedVault iOS

Native SwiftUI client for the existing MedVault Android product.

## Build

The GitHub Actions workflow uses a macOS runner, Xcode and XcodeGen. No local Mac is required.

The first milestone builds an unsigned iOS app bundle and packages it as an IPA-shaped artifact for SideStore signing. It is not yet a functional Telegram client.

## Current implementation

- Native SwiftUI app shell
- Dark MedVault visual system
- Four-tab navigation: Home, Lectures, QBank, Offline
- iOS app target generated with XcodeGen
- GitHub Actions unsigned build

## Next milestones

1. Build TDLib for iOS as an XCFramework (do not reuse Android JNI binaries).
2. Add Telegram authorization (phone, code, 2FA).
3. Port source discovery, forum topics and lecture metadata.
4. Implement AVPlayer streaming and seek/range handling.
5. Add resume progress, autoplay, PiP and offline downloads.

Telegram API credentials must be supplied through GitHub Actions secrets or another private configuration mechanism. Never commit them to this repository.

## SideStore

The IPA artifact is unsigned. SideStore must sign it with the user's Apple Account before installation. Free signing has Apple's short provisioning validity and app/device limits.
