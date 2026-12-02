# SpokenShelf

SpokenShelf is a native SwiftUI client for [AudiobookShelf](https://www.audiobookshelf.org/) — the self-hosted audiobook/podcast server.

## Status

A clean, fast audiobook player for a self-hosted AudiobookShelf server: the library is cached on the device and draws before any network call; a book you start downloads itself; every position change over a minute can be undone; the lock screen and headphone controls are fully configurable; Settings, Appearance offers light or dark, fifteen open-source colour themes for each, and nine typefaces, five of them bundled open-source fonts (Literata, Atkinson Hyperlegible Next, Manrope, JetBrains Mono and Iosevka Term, see `SpokenShelf/Resources/Fonts`). Podcast libraries are hidden.

## Requirements

- Xcode 27+ (the App Store requires the iOS 27 SDK from April 2027). The project builds in Swift 6 language mode with no third-party dependencies.
- iOS 26.1 or later. The shell uses the system mini-player accessory (iOS 26.1), and on iOS 27 the lock screen is driven by the NowPlaying framework; iOS 26.x uses MediaPlayer.
- A running AudiobookShelf server. 2.26.0 or later is recommended: the app signs in with access and refresh tokens there, and falls back to the legacy token on older servers. Or none: the sign-in screen offers a built-in demo library.

## Development

The Xcode project is generated from `project.yml` via [XcodeGen](https://github.com/yonaskolb/XcodeGen). The generated `.xcodeproj` is checked in so the repo builds without XcodeGen installed; change `project.yml`, regenerate, and commit both. CI fails when they disagree.

```sh
brew install xcodegen        # one time
xcodegen generate            # regenerate .xcodeproj after editing project.yml or adding files
open SpokenShelf.xcodeproj
```

Then run on an iPhone simulator (tested on iPhone 17, iPhone 18 Pro Max and iPhone Duo, iOS 27.2).

Server URL, username, and password are configured in-app at first launch. The tokens and the password are stored in the iOS Keychain and removed on sign-out; the password is kept while signed in so the app can sign back in when the 30-day refresh token expires.

### Demo library

Launch with `-demo` (or tap "Try the Demo Library" on the sign-in screen) to run against an in-process server with about 40 public-domain books, generated covers and two short LibriVox recordings (sources in `SpokenShelf/Demo/SOURCES.md`). It needs no network and starts from the fixtures on every launch. Test-only launch arguments: `-demo-offline` (every request fails as if offline), `-demo-keep` (keep the previous launch's state), `-demo-large` (2,000 books, for the performance tests).

### CarPlay

CarPlay needs the `com.apple.developer.carplay-audio` entitlement, which Apple grants on request (developer.apple.com/contact/carplay). Simulator builds already carry it (`SpokenShelf/SpokenShelf-CarPlay.entitlements`), so the CarPlay simulator works; device builds use `SpokenShelf/SpokenShelf.entitlements` until the entitlement is granted, then switch `CODE_SIGN_ENTITLEMENTS` in `project.yml` to the CarPlay file.

### Running tests from the command line

```sh
# Unit tests (no network: a stub URL protocol and the demo server)
xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelf \
  -destination 'platform=iOS Simulator,name=iPhone 17' test

# The watch app's UI tests, on the watch simulator, against a scripted phone (no iPhone needed).
# Use a watch simulator that is not paired with an iPhone: on a paired one the simulator
# uninstalls the app partway through the run. CI creates this one if it is missing.
xcrun simctl create 'SpokenShelf CI Watch' \
  com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-46mm \
  com.apple.CoreSimulator.SimRuntime.watchOS-27-2   # once
xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelfWatch \
  -destination 'platform=watchOS Simulator,name=SpokenShelf CI Watch' test

# UI smoke tests: the app launches into the demo library and each main screen opens
xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelfUITests \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:SpokenShelfUITests/SmokeUITests test

# The detailed UI flows on the demo library: no server or credentials needed
xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelfUITests \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:SpokenShelfUITests/DemoUITests \
  -only-testing:SpokenShelfUITests/AppearanceUITests \
  -only-testing:SpokenShelfUITests/AccessibilityAuditTests test

# Performance tests (launch, scroll hitches, memory, search, resume) on a 2,000-book demo library
xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelfUITests \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:SpokenShelfUITests/PerformanceTests test
```

Pull requests run the unit tests and the UI smoke tests (`.github/workflows/ci.yml`). The detailed UI flows play audio and use long presses and drags, which a shared CI machine does not do reliably, so they are run locally or by hand from the "Full UI tests" workflow (`.github/workflows/ui-full.yml`) before a release. Unit tests do not assert how fast something runs; speed is measured by `PerformanceTests` on a known device.

### Watch app

Launch the watch app with `-demo` to run it with no iPhone: a scripted phone in memory (`SpokenShelfWatch/Demo/DemoPhone.swift`) publishes a small shelf and answers the controls, through the same link code the real phone uses. The watch UI tests run this way. With it, `-demo-empty` gives the phone an empty shelf, and `-demo-watch` puts books on the watch in each download state, with the watch waiting for the phone to sign it in.

To try the real link, use a paired pair of simulators (`xcrun simctl list pairs`): run the iPhone app on the phone (with `-demo` for a library) and the watch app on its watch. One UI test drives that end to end and is skipped unless asked for; the iPhone app must already be running on the paired phone:

```sh
TEST_RUNNER_WATCH_LIVE_PHONE=1 xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelfWatch \
  -destination 'platform=watchOS Simulator,name=Apple Watch Ultra 4 (49mm)' \
  -only-testing:SpokenShelfWatchUITests/WatchLivePhoneUITests test
```

The watch signs in for itself: when the iPhone app is signed in with a password, it tells the watch which account it is on and hands over the address, user name and password, and the watch signs in with its own session (its line at the bottom of the Shelf says "Signed in as …"). To sign a phone simulator in to a test server without typing, `SpokenShelfUITests/LiveSignInUITests` does it when given `TEST_RUNNER_SPOKENSHELF_LIVE_URL`, `_USER` and `_PASS`.

Once signed in, a book's page on the watch offers "Download to Watch" and then "Play on Watch": the watch downloads straight from the server with its own background `URLSession` and plays with its own player, phone not needed, and its listening is sent to the server when it can be reached. That player has its own speed (starting at the phone's for the book) and sleep timer, and is published to the system's Now Playing, which is how headphone presses reach it. `WatchLiveServerUITests` drives that against a real server when given `TEST_RUNNER_SPOKENSHELF_LIVE_URL`, `_USER` and `_PASS` (the watch signs in directly; debug builds only).

"Device Log", the last row of the Shelf's Storage screen, lists what the watch did while downloading and playing (transfer times and speeds, audio route changes, interruptions) and has a "Check Server" button that records how the watch reaches the server right now. The same lines reach the iPhone's diagnostics export when it is in reach. It is how the questions only a real watch can answer get answered.

The simulators carry the shelf, the player state and commands. They do not deliver file transfers, so covers (sent with `WCSession.transferFile`) only show on real devices; `log stream --predicate 'category == "watchlink"'` shows each cover being sent and received.

### CI runner

The macOS jobs (`ci.yml`, `ui-full.yml`) run on a self-hosted GitHub Actions runner on the project's Mac, labelled `xcode-27-local`, so they use no hosted-runner minutes. It is installed in `~/actions-runner/audiobookshelf-ios` and starts at login as a launch agent (`./svc.sh status|stop|start|uninstall` in that folder). It runs one job at a time, as the logged-in user, with the Xcode that `xcode-select` points at, and needs the iOS 27.2 simulator runtime and Homebrew.

The repository is public, and a self-hosted runner executes whatever a workflow says on that machine. Settings, Actions, General, "Approval for running fork pull request workflows" is therefore set to require approval for all external contributors; read a fork's changes to `.github/workflows` and the build scripts before approving its run. The jobs that hold secrets (`listing.yml`'s upload, `release.yml`) stay on GitHub-hosted runners.

Live server tests in the unit suite (sign-in, token refresh, multi-file playback, downloads, library sync, offline sessions, bookmarks, stream-to-download switch) and a few UI tests run only when a server is passed to the test runner (`TEST_RUNNER_SPOKENSHELF_LIVE_URL`, `_USER`, `_PASS`, with `_USER2`, `_PASS2` and `_USER3`, `_PASS3` for other users on that server, `_SSO_USER` for the user its single sign-on provider signs in, and `TEST_RUNNER_SPOKENSHELF_LIVE2_URL`, `_USER`, `_PASS` for a second server); otherwise they skip. They play a few seconds of books and put the account back as they found it (positions, sessions and bookmarks they create are removed).

### Local test servers

The one way to run against live servers is `scripts/live_servers.sh run <command>`. It starts two fresh Audiobookshelf servers in Docker on free ports, and a single sign-on provider for the first, runs the command with those variables set to them, and removes them with all their data when the command ends, however it ends; a run killed outright is cleaned up by the next one. A run that ends on a signal stops the command too, but not anything the command left running in the background.

```sh
scripts/live_servers.sh run xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelf \
  -destination 'platform=iOS Simulator,name=<simulator>' test
scripts/live_servers.sh run bash    # a shell with the servers, to work by hand; they go when it exits
```

| | Users | Books: tags; genres |
| --- | --- | --- |
| Server A | `root`, `reader`, `limited` | Pride and Prejudice (`Classics`, `Romance`, `Book Club`; `Classics`, `Romance`), A Study in Scarlet (no tags; `Mystery`), The Adventures of Sherlock Holmes (`Classics`, `Mystery`; `Mystery`, `Short Stories`) |
| Sign-on provider ([mock-oauth2-server](https://github.com/navikt/mock-oauth2-server) 7.0.2) | `sso-listener`, signed in at once with no page to fill in; Server A signs it up on first sign-in | |
| Server B | `root` | Emma (`Classics`, `Romance`; `Classics`, `Romance`), Persuasion (none of either), The Adventures of Sherlock Holmes (`Mystery`, `Short Stories`; `Mystery`) |

`reader` may not edit; `limited` may edit books but sees only those tagged `Classics`. Every password is `spokenshelf-test`. Every file is the demo library's public-domain *Pride and Prejudice* clip (`SpokenShelf/Demo/SOURCES.md`); the other titles are test data, not credits. The servers run with the sign-in rate limit lifted, and the simulator reaches them at the same `127.0.0.1` addresses. It needs Docker (one whose containers reach this Mac at `host.docker.internal`, as Docker Desktop's do: server A reaches the provider there), `curl`, `jq` and macOS's `tar`.

## App Store listing

The store listing lives in `fastlane/`, so App Store Connect is not edited by hand: text and review notes in `fastlane/metadata/`, screenshots in `fastlane/screenshots/`, age rating in `fastlane/age_rating.json`. Xcode cannot upload these, so [fastlane](https://fastlane.tools) does. The support and privacy pages the listing links to are `docs/support.md` and `docs/privacy.md`.

fastlane needs Ruby 3 or later, and the Ruby that ships with macOS is 2.6. Install a current one with Homebrew, either Ruby itself (then use Bundler and the pinned version in `Gemfile.lock`) or the fastlane formula:

```sh
brew install ruby                                  # option 1: Homebrew Ruby + Bundler
export PATH="$(brew --prefix ruby)/bin:$PATH"      # add to your shell profile
bundle install

brew install fastlane                              # option 2: run `fastlane` instead of `bundle exec fastlane`
```

Uploading needs an App Store Connect API key (Users and Access, Integrations, App Store Connect API) saved as a JSON file with `key_id`, `issuer_id` and `key`, kept **outside the repo** and passed as `ASC_KEY_PATH`. `.gitignore` also excludes `fastlane/*.p8` and `fastlane/asc_key*.json`.

```sh
bundle exec fastlane ios check_metadata            # required fields and length limits, no upload
ASC_KEY_PATH=~/keys/spokenshelf_asc_key.json bundle exec fastlane ios metadata   # upload text, review notes, rating, screenshots
scripts/capture_screenshots.sh                     # regenerate screenshots against the local screenshot server (Docker; no credentials of anyone's)
```

The upload lane never submits for review or releases, and refuses to run while any metadata file still contains `REPLACE-ME`. App Review contact details are set once in App Store Connect and are not in the repo; an optional demo server account is passed at upload time as `DELIVER_DEMO_USER` and `DELIVER_DEMO_PASSWORD`. The App Privacy label cannot be set with an API key: set it once in App Store Connect to "Data Not Collected"; `fastlane/app_privacy_details.json` records the answer.

The `App Store listing` workflow (`.github/workflows/listing.yml`) runs `check_metadata` on pull requests that touch the listing, and uploads it when run by hand from the Actions tab, using the `ASC_API_KEY_JSON` secret.

## Releasing

Follow [`docs/RELEASING.md`](./docs/RELEASING.md): run the "Release" GitHub workflow (it picks the next semantic version and tags it; Xcode Cloud builds the tag and sends it to TestFlight), regenerate the screenshots, run the `metadata` lane, and submit in App Store Connect. It also lists the one-time setup (API key, support and privacy pages, App Privacy label).

## Planning

Work is tracked with [beads](https://github.com/steveyegge/beads) in `.beads/`. Run `bd ready` to see unblocked issues and `bd show <id>` for the detail.

## Project layout

- `ShelfCore/` — a local Swift package with the code the iPhone app shares with the Apple Watch app. It builds for iOS and watchOS and imports no UIKit; where it needs the platform, the app hands it in (see "Platform seams" below)
  - `Sources/ShelfCore/API/` — networking layer, server address and Codable models
  - `Sources/ShelfCore/Auth/` — sign-in and token refresh, the Keychain, the saved server address and the address probe
  - `Sources/ShelfCore/Store/` — the on-device SQLite store: library cache and sync, search index, series order, queue, bookmarks, offline operations
  - `Sources/ShelfCore/Player/` — `PlayerEngine`, listening journal, saved positions and position history, sleep timer, per-book speed, voice boost, the remote-control policy
  - `Sources/ShelfCore/Downloads/` — download records, store, manager and the background `URLSession` transport; `AutomaticDownloads` holds the rules for download on play, next in series, the low-storage block and removing finished books
  - `Sources/ShelfCore/WatchLink/` — the phone–watch link: the watch shelf, the phone's player state and the watch's commands, over WatchConnectivity (or an in-memory transport in tests)
  - `Sources/ShelfCore/Watch/` — `WatchListening`: downloads and playback on the watch itself, and the server reach check
  - `Sources/ShelfCore/Support/` — diagnostics log, device log, signposts, time formatting, device id
- `SpokenShelf/` — app source
  - `App/` — app entry, `AppModel` (composition root) and root view
  - `Core/` — settings, single sign-on, MetricKit
    - `Core/Player/` — the iPhone sides of the player: Now Playing publishers (MediaPlayer and the NowPlaying framework; the watch app compiles them in too) and shake detection
  - `Features/` — one folder per screen: Shell, Home, Library, Search, BookDetail, Player, Settings, Login
  - `DesignSystem/` — spacing, cover sizes, time formatting, colour themes, the font override (`AppFonts.swift`), cover images and their preloading
  - `Resources/Fonts/` — the bundled font subsets and their licences
  - `CarPlay/`, `Intents/` — CarPlay scene and App Intents
  - `Watch/` — `WatchBridge`: publishes the shelf and player state to the watch app and performs its commands
  - `Demo/` — the built-in demo library and its in-process server
- `SpokenShelfWidgets/` — the widget and Control Center controls
- `SpokenShelfWatch/` — the Apple Watch app (watchOS 26.1), embedded in the iPhone app and built on `ShelfCore`. It is the iPhone's remote, and plays books downloaded to it on its own: Now Playing, Shelf and Book screens fed by the phone–watch link
- `SpokenShelfWatchUITests/` — the watch app's UI tests
- `SpokenShelfTests/` — unit tests (and live-server tests that skip without credentials)
- `SpokenShelfUITests/` — demo-library UI tests, accessibility audits, performance tests, App Store screenshots (`ScreenshotTests`, against the local server that `scripts/screenshots/` builds)

### Platform seams

`ShelfCore` reaches the platform only through these, each implemented in the app target:

| What the package asks for | iPhone implementation |
| --- | --- |
| `AppLifecycle`: the notifications for active, background and terminate, passed to `PlayerEngine` | `App/AppLifecycle+iPhone.swift` (`UIApplication`'s) |
| `NowPlayingPublishing`: publish the book and route remote commands, under a `RemoteControlPolicy` | `Core/Player/NowPlayingController.swift`, `NowPlayingFrameworkPublisher.swift` (artwork as `UIImage`). The watch app compiles in the same two files and gives them the covers the phone sent |
| `ShakeDetecting`: shake to extend the sleep timer (the watch gives none) | `Core/Player/MotionShakeDetector.swift` (CoreMotion); the haptic is played by `AppModel` |
| `BackgroundDownloadEvents`: the system's "background downloads finished" callback | `App/AppDelegate.swift` (`UIApplicationDelegate`) |
| `DownloadManager.prefetchCover`: cache a book's cover when its download starts | `AppModel` (`CoverImageCache`) |
| `AuthStore.completeExternalSignIn`: finish a sign-in done elsewhere | `Core/OpenIDSignIn.swift` (`ASWebAuthenticationSession` from a window scene) |

Two things are conditional inside the package instead: voice boost's audio tap is compiled only where MediaToolbox exists (not watchOS), and free space on watchOS is read without the "important usage" figure.

## Contribution flow

All changes land on `main` via **squash-and-merge PRs**. No direct pushes to main. The `Tests` workflow runs the unit tests on every PR.
