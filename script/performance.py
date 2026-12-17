"""Report performance separately for each host class. Created by Peter C. Allport."""
import argparse
import json
import math
import platform
import subprocess
from pathlib import Path


def evaluate(samples, budgets):
    found = set()
    errors = []
    for sample in samples:
        count = str(sample["count"])
        if count in found:
            raise ValueError("Duplicate benchmark size")
        found.add(count)
        for operation, value in sample.items():
            if operation == "count":
                continue
            if not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0:
                raise ValueError("Invalid benchmark measurement")
            limit = budgets.get(count, {}).get(operation)
            if limit is not None and value > limit:
                errors.append(f"{count} {operation} {value:.2f} ms exceeds {limit:.2f} ms")
    if not samples or any(set(limits) - set(next((s for s in samples if str(s['count']) == count), {}))
                          for count, limits in budgets.items()):
        raise ValueError("Incomplete benchmark coverage")
    return errors


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("directory", type=Path)
    parser.add_argument("--enforce", action="store_true")
    args = parser.parse_args()
    chip = subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip()
    profile = f"{chip} / macOS {platform.mac_ver()[0].split('.')[0]}"
    samples = json.loads((args.directory / "demo-timings.json").read_text())
    budgets = json.loads(Path("Config/Performance.json").read_text()).get(profile, {})
    if args.enforce and not budgets:
        raise SystemExit("No approved thresholds for this host class.")
    warnings = evaluate(samples, budgets)
    report = {"profile": profile, "samples": samples, "warnings": warnings, "enforced": args.enforce}
    (args.directory / "performance.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"{len(samples)} samples on {profile}. {len(warnings)} budget warnings.")
    for warning in warnings:
        print(warning)
    if args.enforce and warnings:
        raise SystemExit(1)
