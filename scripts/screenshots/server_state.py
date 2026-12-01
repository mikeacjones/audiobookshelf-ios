#!/usr/bin/env python3
"""Sets up the screenshot server once its container answers.

Creates the root user and the listener the screenshots sign in as, adds
the library and scans it, then puts the listener's account in the state the
screenshots show, from the "state" section of catalog.json: progress (books
part-way, nearly done and finished, and series part-way so Home has
"Continue Series"), bookmarks, collections and a playlist.

Safe to repeat: every run leaves the account in the same state, whatever a
capture did to it in between. server.sh runs this; it is not run by hand.

Usage: server_state.py BASE_URL ROOT_PASSWORD LISTENER_NAME LISTENER_PASSWORD
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_library  # noqa: E402  (chapter times: the same sums the audio was cut with)

LIBRARY_NAME = "Audiobooks"


class Server:
    def __init__(self, base):
        self.base = base
        self.token = None

    def call(self, method, path, body=None, expect_json=True):
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(self.base + path, data=data, method=method)
        if data is not None:
            request.add_header("Content-Type", "application/json")
        if self.token:
            request.add_header("Authorization", "Bearer " + self.token)
        if path == "/login":
            request.add_header("x-return-tokens", "true")
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                text = response.read().decode()
        except urllib.error.HTTPError as error:
            sys.exit("server_state: %s %s answered %d: %s" % (method, path, error.code, error.read().decode()[:300]))
        if not expect_json or not text.strip():
            return None
        try:
            return json.loads(text)
        except ValueError:
            return None

    def sign_in(self, username, password):
        self.token = None
        user = self.call("POST", "/login", {"username": username, "password": password})["user"]
        self.token = user.get("accessToken") or user["token"]
        return user


def clock(text):
    """"1:14:05" or "2:20" as seconds."""
    seconds = 0
    for part in text.split(":"):
        seconds = seconds * 60 + int(part)
    return seconds


def main():
    base, root_password, listener, listener_password = sys.argv[1:5]
    with open(os.path.join(build_library.HERE, "catalog.json")) as handle:
        catalog = json.load(handle)
    books = {book["id"]: book for book in catalog["books"]}
    state = catalog["state"]
    server = Server(base)

    if not server.call("GET", "/status").get("isInit"):
        server.call("POST", "/init", {"newRoot": {"username": "root", "password": root_password}}, expect_json=False)
    server.sign_in("root", root_password)

    # The listener: an ordinary user, as most people who use the app are.
    users = server.call("GET", "/api/users")["users"]
    found = next((user for user in users if user["username"] == listener), None)
    if found is None:
        server.call("POST", "/api/users", {"username": listener, "password": listener_password, "type": "user", "isActive": True})
    else:
        server.call("PATCH", "/api/users/" + found["id"], {"isActive": True, "password": listener_password})

    libraries = server.call("GET", "/api/libraries")["libraries"]
    library = next((entry for entry in libraries if entry["name"] == LIBRARY_NAME), None)
    if library is None:
        library = server.call("POST", "/api/libraries", {
            "name": LIBRARY_NAME, "folders": [{"fullPath": "/audiobooks"}], "mediaType": "book", "provider": "audible",
        })
    library_id = library["id"]
    server.call("POST", "/api/libraries/%s/scan" % library_id, expect_json=False)

    # Every book in, each with its length: a scan lists a book before it has
    # finished reading its audio.
    items = {}
    for _ in range(180):
        page = server.call("GET", "/api/libraries/%s/items?limit=0" % library_id)
        items = {entry["media"]["metadata"]["title"]: entry for entry in page["results"]}
        ready = [title for title, entry in items.items() if (entry["media"].get("duration") or 0) > 0]
        if len(ready) >= len(books):
            break
        time.sleep(1)
    else:
        sys.exit("server_state: the server lists %d of %d books with audio" % (len(items), len(books)))
    missing = [book["title"] for book in books.values() if book["title"] not in items]
    if missing:
        sys.exit("server_state: not in the library after the scan: " + ", ".join(missing))
    item_id = {book_id: items[book["title"]]["id"] for book_id, book in books.items()}

    # Collections belong to the server, so root makes them.
    for existing in server.call("GET", "/api/libraries/%s/collections" % library_id)["results"]:
        server.call("DELETE", "/api/collections/" + existing["id"], expect_json=False)
    for collection in state["collections"]:
        server.call("POST", "/api/collections", {
            "libraryId": library_id, "name": collection["name"], "description": collection.get("description"),
            "books": [item_id[book] for book in collection["books"]],
        })

    # Everything else is the listener's own.
    server.sign_in(listener, listener_password)
    me = server.call("GET", "/api/me")
    for bookmark in me.get("bookmarks", []):
        server.call("DELETE", "/api/me/item/%s/bookmark/%s" % (bookmark["libraryItemId"], bookmark["time"]), expect_json=False)
    for progress in me.get("mediaProgress", []):
        server.call("DELETE", "/api/me/progress/" + progress["id"], expect_json=False)
    for existing in server.call("GET", "/api/libraries/%s/playlists" % library_id)["results"]:
        server.call("DELETE", "/api/playlists/" + existing["id"], expect_json=False)

    # Oldest first, so that the server's own order of "last listened" is
    # the order written here even if it ignores the times given.
    now = int(time.time() * 1000)
    for entry in state["progress"]:
        book = books[entry["book"]]
        duration = build_library.seconds(book["duration"])
        when = now - int(entry["daysAgo"] * 86400 * 1000)
        if entry.get("finished"):
            body = {"duration": duration, "currentTime": 0, "progress": 1, "isFinished": True, "finishedAt": when, "lastUpdate": when}
        else:
            chapters = build_library.chapter_times(book, 0)
            chapter = chapters[entry["chapter"] - 1]
            at = chapter["start"] + (chapter["end"] - chapter["start"]) * entry["into"]
            body = {"duration": duration, "currentTime": round(at, 1), "progress": at / duration, "isFinished": False, "lastUpdate": when}
        body["startedAt"] = when - 6 * 86400 * 1000
        server.call("PATCH", "/api/me/progress/" + item_id[entry["book"]], body, expect_json=False)
        time.sleep(0.05)

    for bookmark in state["bookmarks"]:
        server.call("POST", "/api/me/item/%s/bookmark" % item_id[bookmark["book"]], {"time": clock(bookmark["time"]), "title": bookmark["title"]})

    for playlist in state["playlists"]:
        server.call("POST", "/api/playlists", {
            "libraryId": library_id, "name": playlist["name"], "description": playlist.get("description"),
            "items": [{"libraryItemId": item_id[book]} for book in playlist["books"]],
        })

    print("%d books in \"%s\"; %d with progress, %d bookmarks, %d collections, %d playlists for %s"
          % (len(items), LIBRARY_NAME, len(state["progress"]), len(state["bookmarks"]), len(state["collections"]),
             len(state["playlists"]), listener))


if __name__ == "__main__":
    main()
