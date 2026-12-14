#!/usr/bin/env python3
"""Publish one verified Debug build to the stable Macflare Dock path.

Created by Peter C. Allport
"""
import ctypes
import fcntl
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import sys
import tempfile
import time


def identity(app):
    if app.is_symlink() or not app.is_dir():
        raise ValueError(f"Expected an application directory at {app}")
    subprocess.run(["codesign", "--verify", "--strict", "--deep", str(app)], check=True)
    entitlements = plistlib.loads(subprocess.check_output(
        ["codesign", "-d", "--entitlements", "-", "--xml", str(app)]))
    with (app / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    identifier = entitlements.get("com.apple.application-identifier", "")
    team = entitlements.get("com.apple.developer.team-identifier")
    if not (team and identifier.endswith("." + info["CFBundleIdentifier"])
            and entitlements.get("com.apple.security.get-task-allow")
            and info["CFBundleExecutable"] == "macflare"):
        raise ValueError("Expected a provisioned Macflare development build.")
    return team, identifier


def running(app):
    executable = str(app / "Contents/MacOS/macflare")
    output = subprocess.check_output(["ps", "-axo", "pid=,comm="], text=True)
    for line in output.splitlines():
        fields = line.strip().split(None, 1)
        if len(fields) == 2 and fields[1] == executable:
            yield int(fields[0])


def stop_installed(app):
    for pid in list(running(app)):
        if pid in running(app):
            os.kill(pid, signal.SIGTERM)
    for _ in range(50):
        if not list(running(app)):
            return
        time.sleep(0.1)
    raise RuntimeError("Macflare is still open. The installed app was left intact.")


def exchange(stage, app):
    # Both directories are on the same volume. RENAME_SWAP keeps the old app
    # available for recovery without a missing Dock target during replacement.
    if not app.exists():
        stage.rename(app)
        return
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    if rename(os.fsencode(stage), os.fsencode(app), 2):
        raise OSError(ctypes.get_errno(), "Could not swap Macflare bundles")


def install(source, destination, launch=True):
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent, prefix=".macflare-") as temp:
        stage = Path(temp) / "Macflare.app"
        subprocess.run(["ditto", str(source), str(stage)], check=True)
        expected = identity(stage)
        if destination.is_symlink():
            raise ValueError("Refusing to replace a Dock symlink.")
        replacing = destination.exists()
        if replacing and identity(destination) != expected:
            raise ValueError("Installed Macflare has a different signing identity.")
        was_running = replacing and bool(list(running(destination)))
        if was_running:
            stop_installed(destination)
        exchange(stage, destination)
        if not launch:
            return
        try:
            subprocess.run(["open", "-g", str(destination)], check=True)
            time.sleep(2)
            if not list(running(destination)):
                raise RuntimeError("The installed Macflare process did not stay open.")
        except Exception:
            if replacing:
                exchange(stage, destination)
                if was_running:
                    subprocess.run(["open", "-g", str(destination)], check=True)
            raise


if __name__ == "__main__":
    directory = Path.home() / "Library/Application Support/Macflare/Development"
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / "install.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        install(Path(sys.argv[1]), Path.home() / "Applications/Macflare.app", sys.argv[2] != "--debug")
