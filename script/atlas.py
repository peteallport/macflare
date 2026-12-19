#!/usr/bin/env python3
"""Build a deterministic source atlas. Created by Peter C. Allport."""
import argparse
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Packages/MacflareKit/Sources/MacflareKit"
OUT = ROOT / "Docs/Architecture"


def inventory():
    declarations = ["Kind\tName\tSource\tLine"]
    coverage = ["View\tOwner\tSource\tPreview in File"]
    calls = set()
    methods = set()
    files = {}
    owners = {}
    declaration = re.compile(r"\b(struct|enum|class|actor|protocol|func|extension)\s+(\w+)")
    for path in sorted([*SOURCE.rglob("*.swift"), *(ROOT / "macflare").rglob("*.swift")]):
        rel = path.relative_to(ROOT).as_posix()
        owner = path.relative_to(SOURCE).parts[1] if SOURCE in path.parents else "App"
        body = path.read_text()
        files[path.stem] = body
        owners.setdefault(owner, []).append(rel)
        depth, active = 0, None
        for line, code in enumerate(body.splitlines(), 1):
            code = code.split("//")[0]
            match = declaration.search(code)
            if match:
                kind, name = match.groups()
                declarations.append(f"{kind}\t{name}\t{rel}\t{line}")
                if kind == "func":
                    methods.add(name)
                    active = (name, depth)
                    code = code[match.end():]
                if kind == "struct" and re.search(r":\s*(?:SwiftUI\.)?View\b", code):
                    coverage.append(f"{name}\t{owner}\t{rel}\t{'yes' if '#Preview' in body else 'no'}")
            if active:
                for callee in re.findall(r"\b(\w+)\(", code):
                    calls.add((active[0], callee, rel))
            depth += code.count("{") - code.count("}")
            if active and depth <= active[1] and "}" in code:
                active = None
    scopes = {}
    for scope, types in re.findall(r'\("([^"]+)", \[([^\]]+)\]', files["InventoryPermissions"]):
        for resource in re.findall(r'"([^"]+)"', types):
            scopes.setdefault(resource, []).append(scope)
    endpoints = ["Type\tRelative Path\tDeclared Reads"]
    for kind, path in re.findall(r'ProductSource\("([^"]+)", "([^"]+)"', files["ProductCatalog"]):
        endpoints.append(f"{kind}\t{path}\t{', '.join(scopes.get(kind, [])) or 'See client'}")
    if len(endpoints) < 2 or not scopes or len(coverage) < 2:
        raise SystemExit("Missing source, scope or view inventory. Inspect parser changes.")
    graph = ["Caller\tPossible Callee\tSource"] + ["\t".join(row) for row in sorted(calls) if row[1] in methods]
    overview = ["# Architecture Atlas", "", "Run `bin/macflare architecture` after moving declarations.",
                "The call index is a lexical guide. Overloads, closures, and dynamic dispatch require source review.",
                "The endpoint index covers literal ProductSource entries. Check live permission handling in the client.",
                "", "~~~mermaid", "flowchart LR", "  Host --> MacflareKit", "  MacflareKit --> View",
                "  View --> Controller", "  Controller --> Model", "  Model --> Network", "  Model --> Security", "~~~", ""]
    for name in ("declarations", "calls", "view-coverage", "endpoints"):
        overview.append(f"- [{name.replace('-', ' ').title()}]({name}.tsv)")
    for owner, paths in sorted(owners.items()):
        overview.extend(["", f"## {owner}", ""])
        overview.extend(f"- [{Path(p).stem}](../../{p})" for p in paths)
    return {"README.md": overview, "declarations.tsv": declarations, "calls.tsv": graph,
            "view-coverage.tsv": coverage, "endpoints.tsv": endpoints}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    stale = []
    for name, lines in inventory().items():
        path = OUT / name
        text = "\n".join(lines) + "\n"
        if not path.exists() or path.read_text() != text:
            if args.check:
                stale.append(name)
            else:
                OUT.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
    if stale:
        raise SystemExit("Refresh with bin/macflare architecture: " + ", ".join(stale))
