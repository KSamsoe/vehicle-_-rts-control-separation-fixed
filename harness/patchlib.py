"""Exact-text patch helper. Reads and writes bytes so line endings never change."""
import sys


def patch(path, replacements):
    with open(path, "rb") as fh:
        text = fh.read().decode("utf-8")
    for old, new in replacements:
        count = text.count(old)
        if count != 1:
            sys.exit(f"{path}: expected 1 match, found {count} for:\n{old[:200]}")
        text = text.replace(old, new)
    with open(path, "wb") as fh:
        fh.write(text.encode("utf-8"))
    print(f"patched {path}: {len(replacements)} change(s)")
