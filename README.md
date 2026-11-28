# IPA Factory

Free GitHub Actions "factory" that turns **open-source iOS app source code** into an **unsigned `.ipa`** you can
sideload with AltStore, SideStore or Sideloadly. It's driven by the **IPA Finder** iPhone app
([ipa-finder-ios](https://github.com/Bobbykelvin11/ipa-finder-ios)), but you can also run it by hand:
**Actions → build-ipa → Run workflow**.

## What it builds

| Project | How it's detected | Build |
|---|---|---|
| Flutter | `pubspec.yaml` + `lib/main.dart` (+ `ios/`) | `flutter build ios --release --no-codesign` (generates `ios/` if missing – experimental) |
| React Native | `package.json` with `react-native` + `ios/` | npm/yarn/pnpm install → `pod install` → xcodebuild |
| Expo | `package.json` with `expo`, no `ios/` | `expo prebuild --platform ios` → pods → xcodebuild (experimental) |
| XcodeGen | `project.yml` | `xcodegen generate` → xcodebuild |
| Xcode workspace / project | `*.xcworkspace` / `*.xcodeproj` (iOS) | CocoaPods / Carthage if present → xcodebuild |
| Swift Playgrounds app | `*.swiftpm` | xcodebuild |

Every build is `Release`, `generic/platform=iOS`, `CODE_SIGNING_ALLOWED=NO`. The `.app` is zipped into
`Payload/` → `<App>-<build_id>.ipa`, attached to a release tagged **`build-<build_id>`** (direct iPhone download)
and uploaded as an artifact. On failure the run summary explains why and shows the first errors.

## Inputs

| Input | Required | Notes |
|---|---|---|
| `repo_url` | yes | https git URL of the source repo (GitHub, GitLab, Codeberg…) |
| `ref` | no | branch, tag or commit; blank = default branch |
| `scheme` | no | Xcode scheme; blank = auto-pick |
| `project_path` | no | sub-folder, `.xcodeproj` or `.xcworkspace` |
| `project_type` | no | force a type (see table) |
| `build_id` | no | the app's id for the run (goes into the run name and the release tag) |

## What it will **not** do

- It can't convert Android apps (APK) – there's no iOS code to compile. Only Flutter / React Native apps can be built for both.
- It can't "convert" App Store apps – they're encrypted (FairPlay) and closed-source.
- No cracked, decrypted or modded apps.

## Limits

- This repo is public so the macOS build minutes are free. Builds take ~5–25 minutes.
- Apps that need private config (Firebase plists, API keys), paid capabilities, or a different Xcode version may fail.
- IPAs are unsigned: your sideloading tool signs them with your Apple ID (free IDs: 7-day installs, 3 apps).
- Delete old `build-*` releases now and then to keep the list tidy (storage is free for public repos).
