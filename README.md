# SpokenShelf

SpokenShelf is a native SwiftUI client for [AudiobookShelf](https://www.audiobookshelf.org/) — the self-hosted audiobook/podcast server.

## Status

Early development. Built from the design handoff in [`design_handoff_spokenshelf_ios/`](./design_handoff_spokenshelf_ios/) against the AudiobookShelf OpenAPI spec.

## Requirements

- Xcode 27+ (the App Store requires the iOS 27 SDK from April 2027). The project builds in Swift 6 language mode.
- iOS 17.0+
- A running AudiobookShelf server. 2.26.0 or later is recommended: the app signs in with access and refresh tokens there, and falls back to the legacy token on older servers.

## Development

The Xcode project is generated from `project.yml` via [XcodeGen](https://github.com/yonaskolb/XcodeGen). The generated `.xcodeproj` is checked in so the repo builds without XcodeGen installed; change `project.yml`, regenerate, and commit both. CI fails when they disagree.

```sh
brew install xcodegen        # one time
xcodegen generate            # regenerate .xcodeproj after editing project.yml or adding files
open SpokenShelf.xcodeproj
```

Then run on an iPhone simulator (tested on iPhone 17, iOS 27.2).

Server URL, username, and password are configured in-app at first launch. The tokens and the password are stored in the iOS Keychain and removed on sign-out; the password is kept while signed in so the app can sign back in when the 30-day refresh token expires.

### Running tests from the command line

```sh
# Unit tests
xcodebuild -project SpokenShelf.xcodeproj \
  -scheme SpokenShelf \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  test

# UI smoke tests (login -> browse -> play -> settings -> theme switch)
# Write live-server credentials first (gitignored):
cat > /tmp/spokenshelf-uitest.env <<EOF
SPOKENSHELF_UITEST_URL=audiobooks.example.com
SPOKENSHELF_UITEST_USER=you
SPOKENSHELF_UITEST_PASS=secret
EOF
xcodebuild -project SpokenShelf.xcodeproj \
  -scheme SpokenShelfUITests \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  test
```

Live server tests in the unit suite (sign-in, token refresh, multi-file playback, downloads) run only when credentials are passed to the test runner; otherwise they skip:

```sh
TEST_RUNNER_SPOKENSHELF_LIVE_URL=https://audiobooks.example.com \
TEST_RUNNER_SPOKENSHELF_LIVE_USER=you \
TEST_RUNNER_SPOKENSHELF_LIVE_PASS=secret \
xcodebuild -project SpokenShelf.xcodeproj \
  -scheme SpokenShelf \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  test
```

They play a few seconds of one book and restore its position afterwards. The server rate-limits sign-in (40 auth requests per 10 minutes by default), so avoid back-to-back runs.

UI tests self-skip when `/tmp/spokenshelf-uitest.env` isn't present or doesn't contain all three keys.

## Project layout

- `SpokenShelf/` — app source
  - `API/` — networking layer and Codable models
  - `Features/` — one folder per screen/feature
  - `Core/` — shared models, player engine, persistence, keychain
  - `DesignSystem/` — theme tokens, typography, reusable components
- `SpokenShelfTests/` — unit tests
- `SpokenShelfUITests/` — UI smoke tests
- `design_handoff_spokenshelf_ios/` — design reference (do not ship)

## Contribution flow

All changes land on `main` via **squash-and-merge PRs**. No direct pushes to main. The `Tests` workflow runs the unit tests on every PR.
