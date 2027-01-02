"""Decide whether a verified build should be published, or only the feed refreshed."""
import argparse
import json
import re
from pathlib import Path


def version_key(value):
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){0,2}", value):
        raise ValueError(f"Invalid version: {value}")
    parts = tuple(map(int, value.split(".")))
    return parts + (0,) * (3 - len(parts))


def release_plan(candidate, latest_tag, feed_version, manual=False):
    if not latest_tag.startswith("v"):
        raise ValueError(f"Unexpected release tag: {latest_tag}")
    latest = version_key(latest_tag[1:])
    current = version_key(candidate)
    feed = version_key(feed_version)
    if feed > latest:
        raise ValueError("Feather source is newer than the latest release; refusing to roll it back")
    if current > latest:
        return "publish"
    if feed < latest or (manual and current == latest):
        return "refresh"
    return "skip"


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("version")
    parser.add_argument("latest_tag")
    parser.add_argument("--feed", type=Path, default=Path("source.json"))
    parser.add_argument("--manual", action="store_true")
    args = parser.parse_args()
    feed_version = json.loads(args.feed.read_text())["apps"][0]["versions"][0]["version"]
    print(release_plan(args.version, args.latest_tag, feed_version, args.manual))
