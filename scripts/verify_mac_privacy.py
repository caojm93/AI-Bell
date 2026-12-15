"""Reject machine-specific paths in Mac artifacts without logging their contents."""

import os
import pwd
import re
import sys
import unicodedata
import zipfile
from pathlib import Path
from urllib.parse import quote


def patterns():
    account = pwd.getpwuid(os.getuid())
    project = str(Path(__file__).resolve().parents[1])
    paths = {"/Users/", "/home/", "/var/folders/", account.pw_dir + "/", project + "/"}
    for path in paths:
        for form in ("NFC", "NFD"):
            text = unicodedata.normalize(form, path)
            for encoding in ("utf-8", "utf-16le", "utf-16be"):
                yield text.encode(encoding)
            yield quote(text, safe="").encode()
            yield text.replace("/", r"\/").encode()


markers = set(patterns())
username = pwd.getpwuid(os.getuid()).pw_name
login = re.compile(rb"(?<![\w.-])" + re.escape(username.encode()) + rb"(?![\w-])")


def check(name, data):
    if any(marker in data for marker in markers) or login.search(data):
        raise SystemExit(f"Local build information detected in {name.replace(username, '<user>')}")


def verify(path):
    if path.is_dir():
        # Inspect link targets as strings. Never traverse the DMG's /Applications link.
        for entry in path.rglob("*"):
            name = str(entry.relative_to(path))
            check("bundle entry name", os.fsencode(name))
            if entry.is_symlink():
                check(name, os.fsencode(os.readlink(entry)))
            elif entry.is_file():
                check(name, entry.read_bytes())
    elif path.suffix == ".zip":
        with zipfile.ZipFile(path) as archive:
            check("ZIP comment", archive.comment)
            for item in archive.infolist():
                check("ZIP metadata", item.filename.encode() + item.extra + item.comment)
                check(item.filename, archive.read(item))
    else:
        check(path.name, path.read_bytes())
    print(f"Mac privacy check passed for {path.name}")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        raise SystemExit("Expected an application, mounted image, ZIP or feed")
    for target in sys.argv[1:]:
        verify(Path(target))
