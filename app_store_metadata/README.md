# SpokenShelf App Store Metadata

Use this copy when creating the App Store Connect listing.

## App Information

- Name: SpokenShelf
- Subtitle: Self-hosted audiobook player
- Primary Category: Books
- Secondary Category: Entertainment
- Content Rights: The app does not contain, access, or display third-party content unless configured by the user with their own server.

## Promotional Text

Stream and control your personal audiobook library from your own self-hosted server.

## Description

SpokenShelf is a focused audiobook player for listeners who host and manage their own library.

Connect to your personal server, browse your books, resume listening, view chapters, and control playback from the app, Lock Screen, Control Center, or compatible audio accessories. SpokenShelf is designed around long-form listening, with artwork, progress, chapters, skip controls, playback speed, downloads, and sleep timer support.

SpokenShelf does not provide an audiobook catalog or hosted media service. You bring your own server, account, and library.

## Keywords

audiobook,audiobooks,self-hosted,library,books,player,chapters,offline,server,media

## Review Notes

SpokenShelf requires a user-provided server URL and credentials. If review access is needed, provide a temporary demo server account in App Review notes.

App Transport Security: the app sets `NSAllowsArbitraryLoads` because it connects only to a server address the user types in, and self-hosted AudiobookShelf servers are commonly reached over plain HTTP on a home network or by IP address, where a trusted TLS certificate is not available. The app has no fixed backend and loads no other remote content. State this in the App Review notes when submitting.

## Privacy Summary

SpokenShelf stores the user's server URL, username, password, and authentication tokens on device, in the iOS Keychain; the password and tokens are removed on sign-out. Downloaded audiobooks are stored in the app's Documents folder and are excluded from device backups. The app connects only to the server configured by the user and does not include third-party analytics or advertising SDKs.
