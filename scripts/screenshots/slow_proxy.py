#!/usr/bin/env python3
"""A local proxy that slows book downloads, and nothing else.

The screenshot server is on this Mac, where a book arrives in a blink, and
the screenshots have to show a download under way. The app signs in to this
proxy's address; the proxy passes every connection straight through to the
server, except one whose first request is the app fetching a book's audio
file to keep (not the player streaming it), which is held to RATE bytes a
second. Covers, the library, sign-in, the socket and playback are untouched.

How a download is told from playback: both ask for /api/items/<id>/file/<n>,
but the player's requests carry the system media player's User-Agent
(AppleCoreMedia) and arrive on its own connections.

Usage: slow_proxy.py LISTEN_PORT SERVER_PORT [BYTES_PER_SECOND]
server.sh starts and stops it; it is not run by hand.
"""
import asyncio
import os
import re
import sys

LISTEN, UPSTREAM = int(sys.argv[1]), int(sys.argv[2])
RATE = int(sys.argv[3]) if len(sys.argv) > 3 else 60_000
AUDIO_FILE = re.compile(rb"^GET /api/items/[^/ ]+/file/[^/ ?]+")


def is_download(head):
    first_line = head.split(b"\r\n", 1)[0]
    return bool(AUDIO_FILE.match(first_line)) and b"applecoremedia" not in head.lower()


async def pipe(reader, writer, rate=None):
    try:
        while True:
            # Small pieces when slowed, so progress moves smoothly.
            data = await reader.read(8192 if rate else 65536)
            if not data:
                break
            writer.write(data)
            await writer.drain()
            if rate:
                await asyncio.sleep(len(data) / rate)
    except (ConnectionError, asyncio.CancelledError):
        pass
    finally:
        try:
            writer.close()
        except Exception:
            pass


async def handle(client_reader, client_writer):
    try:
        head = b""
        while b"\r\n\r\n" not in head and len(head) < 65536:
            chunk = await client_reader.read(65536)
            if not chunk:
                break
            head += chunk
        if not head:
            client_writer.close()
            return
        server_reader, server_writer = await asyncio.open_connection("127.0.0.1", UPSTREAM)
    except (ConnectionError, OSError):
        client_writer.close()
        return
    server_writer.write(head)
    await asyncio.gather(
        pipe(client_reader, server_writer),
        pipe(server_reader, client_writer, RATE if is_download(head) else None),
    )


async def main():
    parent = os.getppid()
    await asyncio.start_server(handle, "127.0.0.1", LISTEN)
    # Ends with the server.sh run that started it, even one killed
    # outright, so it never holds the port for the next run.
    while os.getppid() == parent:
        await asyncio.sleep(1)


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
