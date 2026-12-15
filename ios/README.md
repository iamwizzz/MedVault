# MedVault iOS

Native SwiftUI client for the existing MedVault Android product. The iOS client uses the same Telegram account and private content sources; it does not expose Telegram channels as the learner-facing interface.

## Implemented

- Native SwiftUI Obsidian dark theme and glass-like surfaces, matching Android semantic colors.
- Home screen with M/P/U edition selection, continue-learning area, quick access and recent activity structure.
- Four-tab navigation: Home, Lectures, QBank and Offline.
- TDLib JSON client for Telegram phone, OTP and two-step verification.
- Keychain-backed TDLib database encryption key and app-private Telegram storage.
- Telegram group discovery, forum topic discovery and per-role/per-edition source assignments.
- Video lecture metadata extraction from Telegram messages.
- AVPlayer playback through a custom AVAssetResourceLoader using bounded Telegram byte-range downloads.
- Native AVPlayerViewController controls, Picture-in-Picture and playback-position persistence.
- Offline video downloads, local playback, saved PDF downloads and native PDFKit reader.
- Separate source roles for Videos, QBank and Notes across M/P/U editions.
- Persistent local bookmarks and recently watched lecture history.
- Lightweight local Study Planner task list and Rapid Revision queue.

## Build without a Mac

GitHub Actions uses a macOS runner and Xcode to build the iOS app. The workflow builds the pinned TDLib revision as an iOS device/simulator XCFramework, caches it, links it into the app and packages an unsigned IPA. SideStore signs the IPA with a free Apple Account.

## Required GitHub Actions secrets

- `TELEGRAM_API_ID`
- `TELEGRAM_API_HASH`

The app reads these from its generated Info.plist. Do not commit the credentials to source.

## Current limitations

- Telegram downloads are initiated while the app is active; robust background download continuation still needs a BGProcessingTask/background execution design.
- Advanced planner modules (calendar sessions, subject/topic hierarchy, exams and insights) remain to be ported.
- Playlist autoplay and cross-device playback progress sync are not implemented; resume progress is currently local to each device.
- The first TDLib iOS build is intentionally expensive. Subsequent GitHub Actions builds restore the XCFramework from cache.

## Build workflow

See [Build MedVault iOS IPA](../.github/workflows/ios.yml). The generated IPA is unsigned and must be signed by SideStore before installation.
