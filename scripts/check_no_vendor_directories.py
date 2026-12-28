#!/usr/bin/env python3
"""Reject vendor and third_party directories in the ArcadiaPlus source tree."""

import os
from pathlib import Path, PurePosixPath
import subprocess
import sys


def forbidden_directories(root):
    # Git lists tracked paths even when they match an ignore rule. It also
    # prunes generated SDK and package trees before descending into them.
    files = subprocess.check_output(
        ["git", "ls-files", "--cached", "--others", "--exclude-standard", "-z"], cwd=root,
    )
    forbidden = {"vendor", "third_party"}
    found = set()
    for entry in files.split(b"\0"):
        if not entry:
            continue
        path = PurePosixPath(os.fsdecode(entry))
        for parent in path.parents:
            if parent.name.casefold() in forbidden:
                found.add(parent)
        # A submodule or worktree link can appear as a single entry.
        if path.name.casefold() in forbidden and (root / path).is_dir():
            found.add(path)
    return found


def main():
    root = Path(__file__).resolve().parents[1]
    try:
        found = forbidden_directories(root)
    except (OSError, subprocess.SubprocessError) as error:
        print(f"Cannot inspect the source tree: {error}", file=sys.stderr)
        return 1
    if found:
        for directory in sorted(found):
            print(f"Forbidden dependency directory: {directory}", file=sys.stderr)
        return 1
    print("No vendor or third_party directories found")
    return 0


if __name__ == "__main__":
    sys.exit(main())
