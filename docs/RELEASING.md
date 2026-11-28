# Releasing SpokenShelf

The binary and the listing travel separately. The binary goes to App Store
Connect from Xcode (or Xcode Cloud). The listing (text, review notes, age
rating, screenshots) goes from `fastlane/` with the `metadata` lane, so App
Store Connect is never edited by hand except for the few fields listed under
[One-time setup](#one-time-setup).

Nothing in this repo submits for review. Submission is always a button in App
Store Connect.

## Tools

- Xcode 27.2 or later (the App Store requires the iOS 27 SDK).
- XcodeGen: `brew install xcodegen`.
- fastlane 2.242 or later, which needs Ruby 3 or later. The Ruby that ships
  with macOS is 2.6 and will not work. Either:
  - `brew install ruby`, put `$(brew --prefix ruby)/bin` first on your `PATH`,
    then `bundle install` in the repo root and run lanes as
    `bundle exec fastlane ios <lane>` (uses the version in `Gemfile.lock`); or
  - `brew install fastlane` and run lanes as `fastlane ios <lane>`.

## One-time setup

1. **App record.** Create the app in App Store Connect with bundle ID
   `tv.cruzjones.spokenshelf` (team `WN5AK2E86G`, see `fastlane/Appfile`).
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
8. **CI secrets** (only for the GitHub workflow). Create an environment named
   `app-store` (Settings, Environments) and add `ASC_API_KEY_JSON` with the
   whole JSON file above as its value. Optionally add `DELIVER_DEMO_USER` and
   `DELIVER_DEMO_PASSWORD` (see [Demo account](#demo-account-for-app-review)).
   Adding required reviewers to the environment makes every upload wait for
   an approval.

The `metadata` lane refuses to upload while any file in `fastlane/metadata/`
still contains `REPLACE-ME`.

## Release steps

1. **Bump the version** in `project.yml`, under `settings.base`:
   `MARKETING_VERSION` (the version people see, for example `1.0.0`) and
   `CURRENT_PROJECT_VERSION` (the build number; it must go up with every
   upload, even for the same marketing version).
2. **Regenerate the project** and commit both files together; CI fails when
   they disagree:

   ```sh
   xcodegen generate
   git diff --stat SpokenShelf.xcodeproj
   ```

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
4. **Regenerate the screenshots** if the UI changed. They are taken from the
   built-in demo library, so no server or credentials are needed:

   ```sh
   scripts/capture_screenshots.sh     # or: bundle exec fastlane ios screenshots
   ```

   This writes `fastlane/screenshots/en-US/` for the iPhone 18 Pro Max (6.9")
   and iPhone Duo simulators. Look through the PNGs and commit them.
5. **Archive and upload the binary.** In Xcode: select the SpokenShelf scheme
   and "Any iOS Device (arm64)", Product, Archive, then in the Organizer,
   Distribute App, App Store Connect, Upload. Or start an Xcode Cloud workflow
   with an App Store Connect distribution action. Wait until the build
   finishes processing in App Store Connect (TestFlight tab).
6. **Upload the listing**, locally:

   ```sh
   ASC_KEY_PATH=~/keys/spokenshelf_asc_key.json bundle exec fastlane ios metadata
   ```

   or from GitHub: Actions, "App Store listing", Run workflow. This uploads
   the text, review notes, age rating and screenshots to the version being
   prepared, and replaces all screenshots in App Store Connect with the ones in
   the repo. Set `DELIVER_SKIP_SCREENSHOTS=true` (or tick the workflow's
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

## If Xcode Cloud builds the binary

The listing can be uploaded from Xcode Cloud instead of GitHub Actions by
calling the lane from `ci_scripts/ci_post_xcodebuild.sh`. Files those scripts
use must live in, or be linked into, `ci_scripts/`, and the API key comes from
an Xcode Cloud secret environment variable written to a temporary file, as
the GitHub workflow does.
