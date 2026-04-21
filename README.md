# AudiobookShelf iOS

A native SwiftUI client for [AudiobookShelf](https://www.audiobookshelf.org/) — the self-hosted audiobook/podcast server.

## Status

Early development. Built from the design handoff in [`design_handoff_audiobookshelf_ios/`](./design_handoff_audiobookshelf_ios/) against the AudiobookShelf OpenAPI spec.

## Requirements

- Xcode 26+
- iOS 17.0+
- A running AudiobookShelf server

## Development

Open `AudiobookShelf.xcodeproj` in Xcode and run on the iPhone simulator.

Server URL, username, and password are configured in-app at first launch. Password is stored in the iOS Keychain.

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
