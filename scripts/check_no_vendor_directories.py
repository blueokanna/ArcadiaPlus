#!/usr/bin/env python3
"""Reject vendor and third_party directories in the ArcadiaPlus workspace."""

import os
from pathlib import Path
import stat
import sys


def main():
    root = Path(__file__).resolve().parents[1]
    pending = [root]
    found = []
    while pending:
        with os.scandir(pending.pop()) as entries:
            for entry in entries:
                if not entry.is_dir(follow_symlinks=True):
                    continue
                path = Path(entry.path)
                if entry.name.casefold() in {"vendor", "third_party"}:
                    found.append(path.relative_to(root))
                    continue
                if entry.is_symlink():
                    continue
                if os.name == "nt" and (
                    entry.stat(follow_symlinks=False).st_file_attributes
                    & stat.FILE_ATTRIBUTE_REPARSE_POINT
                ):
                    continue
                pending.append(path)
    if found:
        for directory in sorted(found):
            print(f"Forbidden dependency directory: {directory}", file=sys.stderr)
        return 1
    print("No vendor or third_party directories found")
    return 0


if __name__ == "__main__":
    sys.exit(main())
