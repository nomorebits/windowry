#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Validate Windowry PR titles and release versions without external packages."""
import re
import sys

TYPES = "feat|fix|perf|docs|refactor|test|chore|ci|build|style|revert"
TITLE = re.compile(
    rf"(?:{TYPES})(?:\([a-z0-9][a-z0-9._/-]*\))?!?: [^\s\x00-\x1f\x7f][^\x00-\x1f\x7f]*"
)
NUMBER = r"(?:0|[1-9][0-9]*)"
# Numeric prerelease components have the same leading-zero restriction as core numbers.
PART = rf"(?:{NUMBER}|[0-9A-Za-z-]*[A-Za-z-][0-9A-Za-z-]*)"
VERSION = re.compile(rf"{NUMBER}\.{NUMBER}\.{NUMBER}(?:-{PART}(?:\.{PART})*)?")


def valid(kind, value):
    if kind == "title":
        return bool(TITLE.fullmatch(value)) and value == value.strip() and len(value.splitlines()) == 1
    if kind == "tag":
        return value.startswith("v") and bool(VERSION.fullmatch(value[1:]))
    if kind == "version":
        return bool(VERSION.fullmatch(value))
    raise ValueError("Unknown policy")


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in {"title", "tag", "version"}:
        sys.exit("Usage: check-policy.py {title|tag|version} VALUE")
    if not valid(*sys.argv[1:]):
        if sys.argv[1] == "title":
            sys.exit("Use a Conventional Commit title such as fix(settings): refresh permissions. See CONTRIBUTING.md.")
        sys.exit("Use MAJOR.MINOR.PATCH with an optional prerelease suffix. Only release tags start with v.")
