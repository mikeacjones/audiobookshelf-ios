# Listing style guide

How SpokenShelf's App Store text, screenshots and demo artwork are written
and made. It records what Apple requires (with the page each rule comes
from, read on 30 November 2026) and what this project chose where Apple
leaves a choice. Check the linked pages again before a release: the
screenshot sizes change most years.

## Text

Limits, from App Store Connect Help ([app information][asc-app],
[version information][asc-version]); `fastlane ios check_metadata` enforces
them.

| Field | Limit | Changes without a new version |
| --- | --- | --- |
| Name | 30 | no |
| Subtitle | 30 | no |
| Promotional text | 170 | yes |
| Description | 4000 | no |
| Keywords | 100, comma-separated, no spaces after commas | no |
| What's New | 4000, required from the second version | no |

Rules that apply to every field ([App Review Guidelines 2.3][guidelines]):

- Every claim is true of the build being submitted (2.3, 2.3.1). Find the
  feature in the source before naming it. A feature that needs something
  the release build does not have is left out.
- No other apps' names, no comparisons, no prices, no claims that cannot be
  checked (2.3.7). No other platforms (2.3.10).
- Plain, specific words. No superlatives, no exclamation marks, no emoji.
  Say what a feature does, not that it is good.

Field by field:

- **Name.** "SpokenShelf". Apple asks for a name that is simple, memorable
  and distinctive ([product page][product-page]); no descriptor is added.
- **Subtitle.** Says what the app is for in the reader's words. It appears
  under the name everywhere, and is matched in search, so it carries the
  two most important search words and is not repeated in the keywords.
- **Promotional text.** The only field that can change between versions,
  and it sits above the description. Use it for what is new. Apple says it
  does not affect search ([search][search]), so no keyword lists.
- **Description.** Apple: "a concise, informative paragraph followed by a
  short list of main features", and "the first sentence of your
  description is the most important: this is what users can read without
  having to tap to read more" ([product page][product-page]). Apple gives
  no figure for the cut; published estimates run from about 170 to 250
  characters ([SplitMetrics][sm-desc], [AppFollow][af-desc]). So:
  - The first sentence says what the app is and where it runs. The second
    says who it is for and what it does not do. Together they fit in about
    200 characters and make sense alone.
  - Then one paragraph on what is different, one list of at most eight
    lines, and the closing facts (privacy, the demo library, the
    non-affiliation line). Aim for under 2,000 characters; there is no
    reward for filling the field. The description is not matched in App
    Store search ([search][search]), so it is written only for readers.
  - A list line names a thing and what it does. No section headings in
    capitals, no nested lists.
  - Say what the app does on Apple Watch; Apple asks for this when a
    version carries a watch app ([watchOS app information][asc-watch]).
  - Leave out: settings a reader would find anyway, how something is
    built, and anything that only matters after installing.
- **Keywords.** Words a person would type. Not the name, the subtitle's
  words, the category, "app", plurals of a word already there, or any
  other product's or company's name ([version information][asc-version],
  [product page][product-page]).
- **What's New.** Apple: "list new features, content, or functionality in
  order of importance" ([product page][product-page]); guideline 2.3.12
  requires significant changes to be listed. Write it from the git history
  in the reader's terms, present tense, grouped by where the reader meets
  the change. Anything the reader must do after updating goes at the top.
- **Review notes.** How to see every feature without an account, what
  cannot be seen that way and why, and each new capability by name
  (2.3.1 asks for new features "described with specificity").

## Screenshots

What App Store Connect takes ([screenshot specifications][shots]): 1 to 10
per device size, PNG or JPEG, no alpha channel. Portrait only here (the app
is portrait only).

| Set | Simulator | Pixels | Status |
| --- | --- | --- | --- |
| iPhone, large | iPhone 18 Pro Max | 1320 x 2868 | Accepted; shown on large iPhones |
| iPhone, medium | iPhone 18 Pro | 1206 x 2622 | The size the page names as required |
| iPhone Duo, outer display | iPhone Duo, folded | 1398 x 2034 | Required from April 2027 for apps built with the iOS 27.1 SDK or later |
| Apple Watch | Apple Watch Series 12 (46mm) | 416 x 496 | Required because the version carries a watch app; one size serves all watches |

The page's "required sizes" paragraph names the medium iPhone, while its
table still describes the large one as the size others fall back to. The
project supplies both, so either reading is met. The app is iPhone only
(`TARGETED_DEVICE_FAMILY: "1"`), so there is no iPad set. The Duo's inner
display (2007 x 2853) is not captured; see `docs/RELEASING.md`.

What a screenshot may show: the app in use, in more than half of the set,
not a title card or sign-in screen; overlays are allowed while they do not
hide the interface; the picture matches the current build; fictional
account data ([2.3.3][g233], guideline 2.3.9). Apple's marketing
guidelines ask for a status bar with full signal, full Wi-Fi and full
battery ([marketing guidelines][marketing]).

Choices for this app, and why:

- **Captions: yes, one above each iPhone screenshot.** In search results a
  screenshot is about a quarter of its size and the interface's own text
  cannot be read; the caption is what gets read. Apple's wording is "a
  short phrase that enhances your visual rather than describes it"
  ([asset best practices][assets]). Two to five words, sentence case, no
  full stop, one idea, no claim the picture does not show. Sources agree on
  short and differ on the number (five words: [AppFollow][af-shots]; seven:
  [Adapty][adapty]).
- **Type.** Atkinson Hyperlegible Next Bold, which the app already bundles
  under the SIL Open Font License, at 7% of the canvas width (92 px on the
  large iPhone; a little less on the short iPhone Duo canvas), which stays
  readable at search size. Two lines at most.
- **Contrast.** Caption on background at 7:1 or better. WCAG asks 4.5:1 for
  text in images and 3:1 for large text ([WCAG 1.4.3][wcag]); captions are
  shrunk in search, so the stricter figure is used with room to spare.
- **No device frame.** Apple permits only its own current bezels,
  unmodified ([marketing guidelines][marketing]), a frame takes pixels from
  the interface, and sources are split on whether frames help
  ([AppsFlyer][appsflyer] for, [AppFollow][af-shots] against). The capture
  is shown at 83% as a card with rounded corners and a soft shadow: nothing
  is drawn that looks like hardware. `scripts/compose_screenshots.swift`
  does this, and refuses a capture whose size App Store Connect would not
  accept.
- **Background.** One flat colour per screenshot: a warm off-white behind
  light captures and a dark grey behind dark ones, so the capture's own
  white or black edge shows against it. No gradients, photographs or
  decoration.
- **Order.** The first three appear in search ([product page][product-page])
  and few people look further, so they carry the pitch: Home with covers
  (what it is), the player (what you do with it), downloads (why it is
  dependable). The rest follow as one feature each, newest features before
  settings.
- **Count.** Eight on iPhone, four on Apple Watch. Each shows a different
  screen; none repeats a point.
- **Dark appearance.** Three of the eight, including one of the first
  three, so the set shows dark is supported without looking like two apps.
  Apple suggests at least one ([2.3.3][g233]).
- **Consistency.** Same caption position, type, margins and card on every
  screenshot; the same books throughout; 9:41 and a full status bar on
  iPhone (the watch simulator's clock cannot be set).
- **Apple Watch.** Raw captures, edge to edge, no caption and no frame: the
  canvas is 416 pixels wide, and Apple's guidance was to use the full
  space and not to draw the watch ([archived watchOS page][watch-archive]).
- **Accessibility.** Screenshots have no alternative text, so nothing is
  said only in a caption: the description carries every fact.
- **Localisation.** English (U.S.) only today. Captions live in
  `fastlane/screenshots-raw/captions.json`, keyed by locale; a new locale gets
  its own captions and captures, never English captions on its own set.

## Third-party content in screenshots

Apple: "You are responsible for securing the rights to use all materials
in your app icons, screenshots, and previews" (2.3.9), protected material
needs permission (5.2.1), and the Content Rights answer in App Store
Connect must hold "under the laws of each App Store country or region"
([app information][asc-app]). A user's real library would show covers
whose rights belong to publishers, so every screenshot is taken from a
library made for the purpose (`scripts/screenshots/`), served by a local
Audiobookshelf server, with invented account data.

That library uses only:

- Works first published before 1931 by authors who died before 1956, so
  the titles are of books in the public domain in the United States and
  wherever copyright lasts for the author's life plus 70 years.
- Cover artwork under the same two tests (published before 1931:
  [US Copyright Office][usco]; artist died before 1956), or released by
  its holder under [CC0][cc0]. Both may be copied, changed and used
  commercially with no permission and no credit.
- No modern edition's cover (a new design is a new work), no publisher or
  retailer marks (trademarks outlast copyright), and nothing under CC BY
  or CC BY-SA: those require a credit and a licence link
  ([CC BY 4.0][ccby]), and a screenshot has nowhere to put them.
- Audio from LibriVox recordings, which are dedicated to the public
  domain.

Every image's source and licence statement is in
`scripts/screenshots/SOURCES.md`. The demo library built into the app is
what App Review uses; its covers are generated and its sources are in
`SpokenShelf/Demo/SOURCES.md`.

[asc-app]: https://developer.apple.com/help/app-store-connect/reference/app-information/
[asc-version]: https://developer.apple.com/help/app-store-connect/reference/platform-version-information/
[asc-watch]: https://developer.apple.com/help/app-store-connect/create-an-app-record/add-watchos-app-information
[guidelines]: https://developer.apple.com/app-store/review/guidelines/
[g233]: https://developer.apple.com/help/app-review/guideline-reference/2-3-3-screenshots
[product-page]: https://developer.apple.com/app-store/product-page/
[search]: https://developer.apple.com/app-store/search/
[shots]: https://developer.apple.com/help/app-store-connect/reference/screenshot-specifications/
[assets]: https://developer.apple.com/app-store/asset-best-practices/
[marketing]: https://developer.apple.com/app-store/marketing/guidelines/
[watch-archive]: http://web.archive.org/web/20250713011407/https://developer.apple.com/watchos/submit/
[sm-desc]: https://splitmetrics.com/blog/app-store-description-guide
[af-desc]: https://appfollow.io/blog/aso-description
[af-shots]: https://www.appfollow.io/blog/app-screenshots-guide-for-app-store-optimization/
[adapty]: https://adapty.io/blog/markdown/app-store-screenshots-optimization.md
[appsflyer]: https://www.appsflyer.com/blog/tips-strategy/app-store-screenshots/
[wcag]: https://www.w3.org/WAI/WCAG22/Understanding/contrast-minimum.html
[usco]: https://blogs.loc.gov/copyright/2025/12/lifecycle-of-copyright-1930-works-in-the-public-domain/
[cc0]: https://creativecommons.org/publicdomain/zero/1.0/
[ccby]: https://creativecommons.org/licenses/by/4.0/
