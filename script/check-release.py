#!/usr/bin/env python3
"""Check the built Community app, not just compiler switches. Created by Peter C. Allport."""
from pathlib import Path
import plistlib
import sys


def verify(app):
    contents = app / "Contents"
    with (contents / "Info.plist").open("rb") as file:
        info = plistlib.load(file)
    if (info.get("CFBundleDisplayName") != "Macflare" or info.get("CFBundleName") != "Macflare"
            or info.get("MacflareCommunityEdition") is not True or info.get("CFBundleIconName") != "Community"):
        raise SystemExit("Unexpected app identity or artwork.")
    executable = contents / "MacOS" / "macflare"
    if not executable.is_file() or not executable.stat().st_size:
        raise SystemExit("Missing application executable.")
    # Inject exports no-op public types in Release. Its executable loader uses these Debug-only literals.
    markers = (b"InjectionClient", b"macOSInjection.bundle", b"Inject: InjectionIII bundle",
               b"ResourceReplay", b"DiagnosticsCatalog", b"MACFLARE_SWAPIFY")
    for member in contents.rglob("*"):
        if member.name.lower() in ("oauth.local.json", "signing.xcconfig", "identities.local.json", "macosinjection.bundle"):
            raise SystemExit("Unexpected runtime configuration or development bundle.")
    data = executable.read_bytes()
    if any(marker in data for marker in markers):
        raise SystemExit("Unexpected developer implementation in Release.")
    print("Community Release identity and developer exclusions verified.")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
