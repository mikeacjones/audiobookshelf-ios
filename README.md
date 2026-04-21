# AudiobookShelf iOS

A native SwiftUI client for [AudiobookShelf](https://www.audiobookshelf.org/) — the self-hosted audiobook/podcast server.

## Status

Early development. Built from the design handoff in [`design_handoff_audiobookshelf_ios/`](./design_handoff_audiobookshelf_ios/) against the AudiobookShelf OpenAPI spec.

## Requirements

- Xcode 26+
- iOS 17.0+
- A running AudiobookShelf server

## Development

The Xcode project is generated from `project.yml` via [XcodeGen](https://github.com/yonaskolb/XcodeGen) — the `.xcodeproj` is gitignored.

```sh
brew install xcodegen        # one time
xcodegen generate            # regenerate .xcodeproj from project.yml
open AudiobookShelf.xcodeproj
```

Then run on the iPhone simulator (tested on iPhone 17 Pro, iOS 26.4).

Server URL, username, and password are configured in-app at first launch. Password is stored in the iOS Keychain.

### Running tests from the command line

```sh
xcodebuild -project AudiobookShelf.xcodeproj \
  -scheme AudiobookShelf \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  test
```

## Project layout

- `AudiobookShelf/` — app source
  - `API/` — networking layer and Codable models
  - `Features/` — one folder per screen/feature
  - `Core/` — shared models, player engine, persistence, keychain
  - `DesignSystem/` — theme tokens, typography, reusable components
- `AudiobookShelfTests/` — unit tests
- `AudiobookShelfUITests/` — UI smoke tests
- `design_handoff_audiobookshelf_ios/` — design reference (do not ship)

## Contribution flow

All changes land on `main` via **squash-and-merge PRs**. No direct pushes to main.
