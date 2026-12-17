#!/usr/bin/env python3
"""Validate the shared catalog and optionally compare it with Swift compiler output."""

# Created by Peter C. Allport

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "Packages/MacflareKit/Sources/MacflareKit/Resources/Localizable.xcstrings"
FORMAT = re.compile(r"%%|%(?:(\d+)\$)?[-+#0 ]*\d*(?:\.\d+)?(lld|llu|ld|lu|d|u|f|@)")


def placeholders(value):
    """Require each translated placeholder to retain its original argument position and type."""
    index = 0
    result = Counter()
    for match in FORMAT.finditer(value):
        position, kind = match.groups()
        if not kind:
            continue
        if position is None:
            index += 1
        result[(int(position) if position is not None else index, kind)] += 1
    return result


def read_json(path):
    def unique(items):
        result = dict(items)
        if len(result) != len(items):
            raise ValueError(f"Duplicate key in {path.name}")
        return result

    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)


def compiler_keys(root):
    keys = set()
    for path in root.rglob("*.stringsdata"):
        data = read_json(path)
        if "/Sources/MacflareKit/" not in "/" + data.get("source", ""):
            continue
        keys.update(record["key"] for record in data.get("tables", {}).get("Localizable", []))
    if not keys:
        raise ValueError("No MacflareKit compiler strings found. Pass the SwiftPM scratch or DerivedData directory.")
    return keys


def units(node):
    if "stringUnit" in node:
        yield node["stringUnit"]
    for subset in node.get("variations", {}).values():
        for variant in subset.values():
            yield from units(variant)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", type=Path, help="Check keys in the build's .stringsdata output")
    args = parser.parse_args()
    catalog = read_json(CATALOG)
    strings = catalog["strings"]
    if catalog.get("sourceLanguage") != "en" or not strings:
        raise ValueError("Expected an English source catalog with entries.")
    locales = {"en"}
    for entry in strings.values():
        locales.update(entry.get("localizations", {}))
    errors = []
    for key, entry in strings.items():
        if not entry.get("shouldTranslate", True):
            continue
        for locale in sorted(locales):
            values = list(units(entry.get("localizations", {}).get(locale, {})))
            if not values or any(not unit.get("value", "").strip() or unit.get("state") != "translated" for unit in values):
                errors.append(f"{locale}: missing translation for {key}")
            for unit in values:
                if placeholders(unit.get("value", "")) != placeholders(key):
                    errors.append(f"{locale}: mismatched placeholders for {key}")
    if args.build:
        for key in sorted(compiler_keys(args.build).difference(strings)):
            errors.append(f"Missing compiler key: {key}")
    if errors:
        raise SystemExit("\n".join(errors))
    with tempfile.TemporaryDirectory(prefix="macflare-localization-") as output:
        subprocess.run(["xcrun", "xcstringstool", "compile", str(CATALOG), "-o", output], check=True)
    print(f"Validated {len(strings)} keys across {len(locales)} locale(s).")


if __name__ == "__main__":
    main()
