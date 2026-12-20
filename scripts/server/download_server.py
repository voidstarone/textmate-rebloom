#!/usr/bin/env python3
"""Serves the releases in ~/textmate-rebloom/releases and counts downloads.

Runs on the Linux server, put there by scripts/upload.sh. Needs only Python 3.
Counts go in ~/textmate-rebloom/downloads.csv, one row per release. Nothing
served shows them. A download counts once the whole file has been sent.

    GET /textmate/TextMate-Rebloom-1.2.3.tar.gz
    GET /textmate/latest                          redirects to the newest

Listens on this machine only; the web server in front of it adds HTTPS.
"""
import csv
import os
import re
import shutil
import sys
import threading
from datetime import date
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

PREFIX = "/textmate/"
RELEASE = re.compile(r"TextMate-Rebloom-([0-9]+(?:\.[0-9]+)*)\.tar\.gz")
FIELDS = ["release", "downloads", "last_download"]


class DownloadLog:
    """Downloads per release, kept in a CSV only its owner can read."""

    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()

    def record(self, release):
        with self.lock:
            rows = {}
            if self.path.exists():
                with self.path.open(newline="") as file:
                    rows = {row["release"]: row for row in csv.DictReader(file)}
            count = int(rows[release]["downloads"]) if release in rows else 0
            rows[release] = {"release": release, "downloads": count + 1, "last_download": date.today().isoformat()}
            # Written beside the CSV, then renamed over it: never half a file.
            temporary = self.path.with_name(self.path.name + ".tmp")
            with open(os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", newline="") as file:
                writer = csv.DictWriter(file, FIELDS)
                writer.writeheader()
                writer.writerows(sorted(rows.values(), key=lambda row: version(row["release"]), reverse=True))
            temporary.replace(self.path)


def version(release):
    return [int(part) for part in release.split(".")]


def newest(folder):
    found = [match for match in map(RELEASE.fullmatch, os.listdir(folder)) if match]
    return max(found, key=lambda match: version(match[1]))[0] if found else None


class Handler(BaseHTTPRequestHandler):
    folder = None
    log = None
    timeout = 60

    def do_HEAD(self):
        self.respond(send_file=False)

    def do_GET(self):
        self.respond(send_file=True)

    def respond(self, send_file):
        path = self.path.partition("?")[0]
        name = path[len(PREFIX):] if path.startswith(PREFIX) else ""
        if name == "latest" and (latest := newest(self.folder)):
            self.send_response(302)
            self.send_header("Location", PREFIX + latest)
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        match = RELEASE.fullmatch(name)
        try:
            file = open(self.folder / name, "rb") if match else None
        except FileNotFoundError:
            file = None
        if not file:
            self.send_error(404)
            return
        with file:
            self.send_response(200)
            self.send_header("Content-Type", "application/gzip")
            self.send_header("Content-Length", str(os.fstat(file.fileno()).st_size))
            self.end_headers()
            if not send_file:
                return
            try:
                shutil.copyfileobj(file, self.wfile)
            except OSError:  # gave up part way
                return
        self.log.record(match[1])


def main():
    home = Path(sys.argv[1] if len(sys.argv) > 1 else "~/textmate-rebloom").expanduser()
    Handler.folder = home / "releases"
    Handler.log = DownloadLog(home / "downloads.csv")
    port = int(os.environ.get("PORT", "8090"))
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()


if __name__ == "__main__":
    main()
