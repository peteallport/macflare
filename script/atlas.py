#!/usr/bin/env python3
"""Build a deterministic source atlas. Created by Peter C. Allport."""
import argparse
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def inventory(root):
    source = root / "Packages/MacflareKit/Sources/MacflareKit"
    declarations = ["Kind\tName\tSource\tLine"]
    coverage = ["View\tOwner\tSource\tPreview in File"]
    calls = set()
    methods = set()
    files = {}
    owners = {}
    declaration = re.compile(r"\b(struct|enum|class|actor|protocol|func|extension)\s+(\w+)")
    for path in sorted([*source.rglob("*.swift"), *(root / "macflare").rglob("*.swift")]):
        rel = path.relative_to(root).as_posix()
        owner = path.relative_to(source).parts[1] if source in path.parents else "App"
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
    if not scopes:
        raise SystemExit("No permission scopes found. Check the inventory parser.")
    graph = ["Caller\tPossible Callee\tSource"] + ["\t".join(row) for row in sorted(calls) if row[1] in methods]
    overview = ["# Architecture Atlas", "",
                "Run `bin/macflare architecture` to refresh this page and generate local tables in `.build/architecture/`.",
                "Run `bin/macflare architecture --check` to regenerate and validate the tables without editing this page.",
                "CI checks that this page is current and the tables stay out of Git.", "",
                "- `declarations.tsv` lists Swift declarations with their source files and line numbers.",
                "- `calls.tsv` lists possible calls by name. Verify overloads, closures, and dynamic dispatch in the source.",
                "- `view-coverage.tsv` reports whether each view’s file contains a `#Preview` marker. A marker may belong to another view.",
                "- `endpoints.tsv` maps literal `ProductSource` paths to declared read permissions. Check live permission handling in the client.",
                "", "~~~mermaid", "flowchart LR", "  Host --> MacflareKit", "  MacflareKit --> View",
                "  View --> Controller", "  Controller --> Model", "  Model --> Network", "  Model --> Security", "~~~"]
    for owner, paths in sorted(owners.items()):
        overview.extend(["", f"## {owner}", ""])
        overview.extend(f"- [{Path(p).stem}](../../{p})" for p in paths)
    return overview, {"declarations.tsv": declarations, "calls.tsv": graph,
                      "view-coverage.tsv": coverage, "endpoints.tsv": endpoints}


def generate(root, check):
    overview, tables = inventory(root)
    output = root / ".build/architecture"
    output.mkdir(parents=True, exist_ok=True)
    for name, lines in tables.items():
        if len(lines) < 2:
            raise SystemExit(f"No data rows in {name}. Check the inventory parser.")
        columns = len(lines[0].split("\t"))
        for number, line in enumerate(lines[1:], 2):
            fields = line.split("\t")
            if len(fields) != columns or len(line.splitlines()) != 1 or not all(field.strip() for field in fields):
                raise SystemExit(f"Invalid row {number} in {name}.")
        (output / name).write_text("\n".join(lines) + "\n")

    page = root / "Docs/Architecture/README.md"
    expected = "\n".join(overview) + "\n"
    if check:
        if not page.is_file() or page.read_text() != expected:
            raise SystemExit("Refresh Docs/Architecture/README.md with bin/macflare architecture.")
    else:
        page.parent.mkdir(parents=True, exist_ok=True)
        page.write_text(expected)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    generate(ROOT, parser.parse_args().check)
