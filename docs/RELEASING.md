# Releasing SpokenShelf

The binary and the listing travel separately. The binary goes to App Store
Connect from Xcode Cloud, started by the tag the "Release" GitHub workflow
creates (or from Xcode by hand).
The listing (text, review notes, age
rating, screenshots) goes from `fastlane/` with the `metadata` lane, so App
Store Connect is never edited by hand except for the few fields listed under
[One-time setup](#one-time-setup).

Nothing in this repo submits for review. Submission is always a button in App
Store Connect.

## Tools

- Xcode 27.2 or later (the App Store requires the iOS 27 SDK).
- XcodeGen: `brew install xcodegen`.
- Docker, only for regenerating the screenshots (step 4): the screenshot
  server and the ffmpeg that builds its library run in the Audiobookshelf
  image.
- fastlane 2.242 or later, which needs Ruby 3 or later. The Ruby that ships
  with macOS is 2.6 and will not work. Either:
  - `brew install ruby`, put `$(brew --prefix ruby)/bin` first on your `PATH`,
    then `bundle install` in the repo root and run lanes as
    `bundle exec fastlane ios <lane>` (uses the version in `Gemfile.lock`); or
  - `brew install fastlane` and run lanes as `fastlane ios <lane>`.

## One-time setup

1. **App record and identifiers.** Create the app in App Store Connect with
   bundle ID `tv.cruzjones.spokenshelf` (team `WN5AK2E86G`, see
   `fastlane/Appfile`). That is the only app record: the Apple Watch app
   and the two widget extensions ship inside the iPhone app and are
   uploaded, reviewed and released with it. Each is signed under an
   identifier of its own, though, so four must exist under Certificates,
   Identifiers & Profiles, with these capabilities:

   | Target | Bundle ID | Capabilities |
   | --- | --- | --- |
   | `SpokenShelf` (iPhone app) | `tv.cruzjones.spokenshelf` | App Groups; iCloud, key-value storage only |
   | `SpokenShelfWidgets` (iPhone widgets) | `tv.cruzjones.spokenshelf.widgets` | App Groups |
   | `SpokenShelfWatch` (watch app) | `tv.cruzjones.spokenshelf.watchkitapp` | App Groups |
   | `SpokenShelfWatchWidgets` (watch widgets) | `tv.cruzjones.spokenshelf.watchkitapp.widgets` | App Groups |

   - All four belong to one app group, `group.tv.cruzjones.spokenshelf`.
     Register it (Identifiers, App Groups) and assign it to each
     identifier. It holds only what the widgets draw from; the iPhone's
     and the watch's copies are separate, one on each device.
   - The iPhone app's key-value store is its own
     (`$(TeamIdentifierPrefix)$(CFBundleIdentifier)`), so there is no
     iCloud container to create. The watch app does not use iCloud.
   - The watch app names the iPhone app as its companion
     (`WKCompanionAppBundleIdentifier`), and each extension's identifier
     must begin with that of the app it is inside. Change one and the
     others, the app group and `WatchWidgetSnapshot.appGroup` /
     `WidgetSnapshot.appGroup` in the code change with it.
   - CarPlay needs `com.apple.developer.carplay-audio`, which Apple
     grants on request. Until the iPhone identifier has it, device builds
     are signed with `SpokenShelf/SpokenShelf.entitlements`, which leaves
     it out; only simulator builds use `SpokenShelf-CarPlay.entitlements`.

   The values come from `project.yml` (`PRODUCT_BUNDLE_IDENTIFIER`,
   `CODE_SIGN_ENTITLEMENTS`) and the four `.entitlements` files beside
   the sources; those are what a build is signed against, so check this
   table against them if they differ. Signing is automatic
   (`CODE_SIGN_STYLE: Automatic`): Xcode, signed in to the team, and
   Xcode Cloud make the provisioning profiles themselves, one per
   identifier, and Xcode may register an identifier it finds missing
   the first time it builds for a device. Whoever made them, compare
   the four with the table. A build that fails with a profile that
   "doesn't include the application-groups entitlement" (or the iCloud
   one) means an identifier is missing that capability or the group.
2. **API key.** In App Store Connect, Users and Access, Integrations, App Store
   Connect API, create a key with the App Manager role. Save it as a JSON file
   **outside the repo**, for example `~/keys/spokenshelf_asc_key.json`:

   ```json
   {
     "key_id": "ABC123DEFG",
     "issuer_id": "00000000-0000-0000-0000-000000000000",
     "key": "-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----"
   }
   ```

   `scripts/set_release_secrets.sh <KEY_ID> <ISSUER_ID> <file.p8>` builds
   that JSON from the downloaded `.p8`, stores it as the GitHub secret (step
   8) and puts it on the clipboard for the Xcode Cloud secret (step 9).

   Pass its path as `ASC_KEY_PATH`. `.gitignore` excludes `fastlane/*.p8` and
   `fastlane/asc_key*.json` as a backstop; don't rely on it.
3. **Support and privacy pages.** App Store Connect requires a support URL
   and a privacy policy URL. Their text is `docs/support.md` and
   `docs/privacy.md`. Publish `docs/`, for example with GitHub Pages (Settings,
   Pages, deploy from branch `main`, folder `/docs`; a private repository needs
   a plan that allows Pages, otherwise copy the two pages to any static host).
   `docs/_config.yml` keeps this file off the published site. Then replace the
   `https://REPLACE-ME.example/` base in
   `fastlane/metadata/en-US/support_url.txt` and `privacy_url.txt` with the real
   address and check both links open. Also fill in the `REPLACE-ME` contact
   line in `docs/support.md` and the date in `docs/privacy.md`.
4. **Copyright.** Replace `REPLACE-ME legal owner` in
   `fastlane/metadata/copyright.txt` with the legal owner's name, for example
   `2026 Jane Doe`.
5. **App Review contact.** First name, last name, phone and email are entered
   once in App Store Connect (the version page, App Review Information). They
   are deliberately not in the repo; the `metadata` lane does not send them, so
   it leaves them as they are.
6. **App Privacy label.** fastlane cannot set it with an API key. In App
   Store Connect, App Privacy, answer "No, we do not collect data from this
   app", which publishes "Data Not Collected". `fastlane/app_privacy_details.json`
   is the record of that answer; change both together if it ever changes.
7. **Age rating.** `fastlane/age_rating.json` answers "none" throughout. On the
   first upload, compare it with App Store Connect's current questionnaire.
   **Content rights** (App Information): the app shows third-party content
   only from the server the user configures, plus the bundled public-domain
   demo library (sources in `SpokenShelf/Demo/SOURCES.md`); answer
   accordingly.
8. **CI secrets** (only for uploading the listing from GitHub). Create an
   environment named `app-store` (Settings, Environments) and add
   `ASC_API_KEY_JSON` with the whole JSON file above as its value.
   Optionally add `DELIVER_DEMO_USER` and `DELIVER_DEMO_PASSWORD` (see
   [Demo account](#demo-account-for-app-review)). Adding required reviewers
   to the environment makes every upload wait for an approval. The
   "Release" workflow needs no secrets.
9. **Xcode Cloud release workflow.** This exists: the SpokenShelf product
   has a workflow named "Release" next to "Default" (App Store Connect,
   Xcode Cloud, SpokenShelf, Workflows). To recreate it:
   - Start condition: Tag Changes, tags beginning with `v`. Remove the
     default branch start condition, or every push to `main` uploads a
     build.
   - Action: Archive, scheme SpokenShelf, platform iOS, distribution
     preparation "App Store Connect". The one archive carries the watch
     app and both widget extensions; there is no separate watchOS
     action.
   - Post-action: TestFlight Internal Testing (or External, with a group).
   - Optional, to upload the listing from the same build: environment
     variable `UPLOAD_LISTING` = `true` and a secret environment variable
     `ASC_API_KEY_JSON` holding the JSON file above. See
     [Uploading the listing from Xcode Cloud](#uploading-the-listing-from-xcode-cloud).

   Xcode Cloud signs with its own cloud-managed certificate, so no
   certificate, profile or signing key is stored anywhere. A tag that is
   not `vMAJOR.MINOR.PATCH` builds with the version in the project.

The `metadata` lane refuses to upload while any file in `fastlane/metadata/`
still contains `REPLACE-ME`.

## Versions

Versions are semantic: `MAJOR.MINOR.PATCH`. Raise the patch number for
fixes, the minor number for new features, and the major number for a
headline or breaking release. A release is a git tag `vMAJOR.MINOR.PATCH`
on `main`; the tag is the only place the version is recorded.

The "Release" workflow (`.github/workflows/release.yml`) creates the tag.
Xcode Cloud starts on it, and `ci_scripts/ci_post_clone.sh` writes the
tag's version into the project as `MARKETING_VERSION` before the build, so
nothing is committed to bump a version. Xcode Cloud numbers the builds
itself.

Builds of `main` (the "Default" Xcode Cloud workflow, internal TestFlight
only) are not releases. The same script gives them the patch version after
the highest release tag, because App Store Connect refuses an upload whose
version is not above the last one approved. Until the first tag exists they
use `MARKETING_VERSION` from `project.yml`, which is otherwise only the
default for local builds.

`scripts/next_version.sh patch|minor|major` prints the version the workflow
would pick: the highest `v*` tag raised by that part, or `project.yml`'s
version raised when there is no tag yet. For the first release, give the
workflow the exact version (for example `1.0.0`) instead.

## Release steps

1. **Cut the release.** From GitHub: Actions, "Release", Run workflow on
   `main`, and choose `patch`, `minor` or `major` (or type an exact
   version). Or push a tag yourself:

   ```sh
   git tag v1.2.0 && git push origin v1.2.0
   ```

   The workflow creates the tag (when started by hand) and publishes a
   GitHub release with notes generated from the merged pull requests. Tick
   "dry run" to see the version it would pick without tagging anything.
2. **Xcode Cloud builds it.** The tag starts the Xcode Cloud release
   workflow (One-time setup, step 9), which archives the app at the tag's
   version, signs it and sends it to TestFlight. Wait until the build
   finishes processing in App Store Connect (TestFlight tab). To upload by
   hand instead, see step 5.
3. **Update the listing text** in `fastlane/metadata/en-US/` if features
   changed, and write `release_notes.txt` for this version (App Store
   Connect does not accept release notes on an app's first version; deliver
   skips the file then). Check the limits:

   ```sh
   bundle exec fastlane ios check_metadata
   ```

   It fails on a missing required file or a field over its limit (name 30,
   subtitle 30, keywords 100, promotional text 170, description 4000, release
   notes 4000 characters) and warns about remaining `REPLACE-ME` placeholders.
4. **Regenerate the screenshots** if the UI changed. They are taken with
   the app signed in to a local Audiobookshelf server that the scripts
   build: about 35 public-domain books with public-domain cover art and an
   invented account (`scripts/screenshots/`, sources in its `SOURCES.md`).
   Nobody's real server or library is involved. It needs Docker, and the
   iPhone 18 Pro Max and iPhone 18 Pro simulators. Two more are created if
   they are missing: "SpokenShelf Screenshots Duo" and "SpokenShelf
   Screenshots Watch". The script boots what is not running and shuts
   those down again when it ends.

   ```sh
   scripts/capture_screenshots.sh     # or: bundle exec fastlane ios screenshots
   ```

   This builds the library on first use (a few minutes; it downloads the
   artwork), starts the server, runs `ScreenshotTests` on each iPhone
   simulator and `WatchScreenshotTests` on the watch simulator, and stops
   the server. It writes two folders:

   - `fastlane/screenshots-raw/en-US/`: the captures as the simulators
     took them, eight for each iPhone and up to four for the watch.
   - `fastlane/screenshots/en-US/`: what is uploaded. Each iPhone capture
     under its caption, at the capture's own size (1320 x 2868, 1206 x 2622
     and 1398 x 2034); the watch captures unchanged (416 x 496).

   Captions are in `fastlane/screenshots-raw/captions.json`. After editing
   one, compose again without a simulator:

   ```sh
   scripts/capture_screenshots.sh compose   # or: bundle exec fastlane ios compose_screenshots
   ```

   Look through both folders and commit the second; the raw captures are
   not kept in the repository. `docs/listing-style.md` says
   why the set is what it is (sizes, order, captions, the three dark
   screenshots). To look at the library or the account by hand:
   `scripts/screenshots/server.sh up`, then the address it prints;
   `scripts/screenshots/server.sh down` when done.

   Three things to know:

   - The iPhone Duo set is of its outer display. A Duo simulator shows
     that display only while folded: a new one is, one that has been
     opened in the Simulator app is not, and no command folds it again.
     So do not open "SpokenShelf Screenshots Duo" in Simulator; if its
     captures come out 2006 x 2852 and the composer refuses them, delete
     that simulator and run again. The inner display (2007 x 2853) is not
     captured; App Store Connect lists it beside the outer one.
   - The watch screenshots show the time they were taken. `simctl
     status_bar` cannot set a watch simulator's clock.
   - The dark screenshots are made by choosing Dark in the app's own
     Appearance setting, with the simulator in light. The tests put the
     setting back to System when they finish; a run that stops half-way
     can leave it, and the next run resets it before its first capture.
5. **Archive and upload the binary by hand** (only if Xcode Cloud was not
   used). Set `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in
   `project.yml`, run `xcodegen generate`, and commit both files. In Xcode: select the SpokenShelf scheme
   and "Any iOS Device (arm64)", Product, Archive, then in the Organizer,
   Distribute App, App Store Connect, Upload. Wait until the build
   finishes processing in App Store Connect (TestFlight tab).
6. **Upload the listing**, locally:

   ```sh
   ASC_KEY_PATH=~/keys/spokenshelf_asc_key.json bundle exec fastlane ios metadata
   ```

   or from GitHub: Actions, "App Store listing", Run workflow. This uploads
   the text, review notes, age rating and screenshots to the version being
   prepared, and replaces all screenshots in App Store Connect with the ones in
   `fastlane/screenshots/`. Set `DELIVER_SKIP_SCREENSHOTS=true` (or tick the workflow's
   checkbox) to leave the screenshots alone. It never submits for review and
   never releases.
7. **Submit in App Store Connect.** On the version page, select the build from
   step 5, check the listing and the App Review Information, and click "Add for
   Review", then "Submit for Review". The version is set to release manually
   after approval.

## Demo account for App Review

App Review does not need an account: the sign-in screen has "Try the Demo
Library", which opens public-domain audiobooks built into the app with no
server. `fastlane/metadata/review_information/notes.txt` tells the reviewer so.
The demo library is separate from the screenshot library above: it ships in
the app and is kept small, while the screenshot library is only ever on the
Mac that takes the screenshots.

If you want App Review to see a real server as well, set up a throwaway
account on a reachable Audiobookshelf server that holds only public-domain
books, and pass it at upload time:

```sh
DELIVER_DEMO_USER=reviewer DELIVER_DEMO_PASSWORD='...' \
ASC_KEY_PATH=~/keys/spokenshelf_asc_key.json bundle exec fastlane ios metadata
```

Put the server address in the review notes, never the password. Never commit
these values. Without them the lane sets "Sign-in required" to off in App
Store Connect, which is correct because the demo library needs no sign-in; if
you entered a demo account by hand in App Store Connect, pass it this way on
every upload or the lane will clear the flag.

## Uploading the listing from Xcode Cloud

`ci_scripts/ci_post_xcodebuild.sh` can run the `metadata` lane after the
archive, so one tag sends both the build and the listing. It does so only
when all of these hold: the workflow sets `UPLOAD_LISTING=true`, the action
was a successful archive, and the build was started by a
`vMAJOR.MINOR.PATCH` tag. It then needs the `ASC_API_KEY_JSON` secret, and
accepts `DELIVER_SKIP_SCREENSHOTS`, `DELIVER_DEMO_USER` and
`DELIVER_DEMO_PASSWORD` as the lane does. The script installs fastlane with
Homebrew on the build machine and writes the key to a private temporary file
that is removed when it ends. The tag's version is passed to the lane as
`RELEASE_VERSION`, so the listing goes to that App Store version: the one
being prepared is renamed to it, or it is created.

Leave `UPLOAD_LISTING` unset to keep the listing a separate, deliberate step
(step 6): the lane replaces that version's listing, screenshots included,
and a failure in it fails the build.
