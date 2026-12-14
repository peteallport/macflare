#!/usr/bin/env python3
"""Exercise real signed bundles in an isolated directory without launching them.

Created by Peter C. Allport
"""
from pathlib import Path
import subprocess
import sys
import tempfile
from unittest.mock import patch

import install_development as installer


def check(first, second):
    with tempfile.TemporaryDirectory() as scratch:
        app = Path(scratch) / "Macflare.app"
        binary = app / "Contents/MacOS/macflare"
        installer.install(first, app, launch=False)
        previous = binary.read_bytes()
        assert previous != (second / "Contents/MacOS/macflare").read_bytes()
        original = subprocess.run
        with patch.object(installer, "running", return_value=()), patch.object(
                installer.subprocess, "run", wraps=subprocess.run) as run:
            def fail_open(args, **kwargs):
                if args[0] == "open":
                    raise OSError("simulated launch failure")
                return original(args, **kwargs)
            run.side_effect = fail_open
            try:
                installer.install(second, app)
            except OSError as error:
                assert str(error) == "simulated launch failure"
            else:
                raise AssertionError("Expected a failed launch")
        assert binary.read_bytes() == previous
        installer.install(second, app, launch=False)
        assert binary.read_bytes() == (second / "Contents/MacOS/macflare").read_bytes()
        assert installer.identity(app) == installer.identity(first)
        print("Signed replacement and rollback passed")


if __name__ == "__main__":
    check(Path(sys.argv[1]), Path(sys.argv[2]))
