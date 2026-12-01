---
title: SpokenShelf Support
---

# SpokenShelf Support

SpokenShelf is an iPhone audiobook player for
[Audiobookshelf](https://www.audiobookshelf.org/), the self-hosted audiobook
server. It is an independent app and is not affiliated with the Audiobookshelf
project.

## Getting help

Open an issue on the
[SpokenShelf issue tracker](https://github.com/mikeacjones/audiobookshelf-ios/issues)
(a free GitHub account is needed). Search first: your question may already
be answered there.

Please include the app version (Settings, About), your iPhone and iOS version,
and your Audiobookshelf server version. If something went wrong with syncing
or downloads, Settings can export a diagnostics file; it contains no tokens,
addresses or user names, and you choose where to send it.

## Common questions

**Do I need a server?**
To listen to your own books, yes: SpokenShelf connects to an Audiobookshelf
server that you run or have an account on. To try the app first, tap
"Try the Demo Library" on the sign-in screen; it plays public-domain
audiobooks built into the app, with no server.

**Which server version do I need?**
Audiobookshelf 2.26.0 or later is recommended. Older servers work with a
legacy sign-in.

**My server uses plain HTTP or an IP address. Will it work?**
Yes. Enter the address as you would in a browser, for example
`http://192.168.1.20:13378`. You can also add a local network address in
Settings; SpokenShelf uses it whenever your server answers there.

**My server is behind a reverse proxy that needs extra headers.**
Add them under the server settings as custom headers. They are stored in the
Keychain.

**Can I listen offline?**
Yes. A book you start downloads automatically (over Wi-Fi, unless you allow
cellular downloads), and listening done offline syncs to your server when you
are back online.

**I jumped to the wrong place.**
Any jump of more than a minute shows "Back to" with your previous position.
Tap it to go back.

**The lock screen or my headphones keep moving my place.**
Settings lets you turn off lock-screen scrubbing (it is off by default),
choose what the skip buttons do, or allow play and pause only. Player Lock
does the same while you are listening.

## Apple Watch

SpokenShelf on Apple Watch controls the iPhone's player, and can download
books to play with the iPhone left behind. Your watch downloads each book
itself, from your server, over its own connection.

**How do I put a book on my watch?**
On the iPhone, touch and hold the book anywhere in the app, or open the menu
on its page, and choose "Download to Apple Watch". The book downloads when
SpokenShelf is next open on your watch. You can also start from the watch:
open the book there and tap "Download to Watch".

**Can I download a series?**
Open the series and choose "Download Unplayed to Apple Watch" from the menu
at the top of its page. Every book in it that you have not finished downloads
to your watch.

**Can my watch follow a playlist or collection?**
Open the playlist or collection and choose "Keep on Apple Watch" from its
menu. Your watch keeps the next unfinished book of the list, not the whole
list: when you finish that book it leaves the watch and the next one takes
its place. To keep more books from each list, change "Keep from Each" under
Settings, Apple Watch.

**I can't find "Download to Apple Watch", or it ends with "…".**
The watch items appear only when an Apple Watch is paired with the iPhone,
and not in the demo library. An item that ends with "…" means SpokenShelf is
not on your watch yet: open the Watch app on the iPhone, find SpokenShelf
under Available Apps and tap Install, then open SpokenShelf on the watch
once.

**Which books are on my watch, and how do I remove one?**
Settings, Apple Watch lists the books on your watch and the ones waiting to
download, and says why when your watch could not take one. A book's menu
offers "Cancel Download to Apple Watch" while it waits, "Retry Download to
Apple Watch" if it was refused, and "Remove from Apple Watch" once your watch
has it. On the watch, the book's page has "Remove from Watch". The same
Settings page sets how much space books may take on your watch and whether
finished books are removed.

## Privacy

SpokenShelf collects no data. See the [privacy policy](privacy.html).
