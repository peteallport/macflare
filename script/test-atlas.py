"""Exercise the architecture inventory on synthetic sources. Created by Peter C. Allport."""
from pathlib import Path
import tempfile
import unittest

import atlas


class AtlasTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.tables = self.root / ".build/architecture"
        self.page = self.root / "Docs/Architecture/README.md"
        app = self.root / "macflare"
        app.mkdir()
        (app / "ProductCatalog.swift").write_text('let sources = [ProductSource("item", "items")]\n')
        (app / "InventoryPermissions.swift").write_text('let reads = [("items.read", ["item"])]\n')
        self.view = app / "ListView.swift"
        self.view.write_text("struct ListView: View {\n    func load() { fetch() }\n    func fetch() {}\n}\n")

    def test_check_regenerates_all_tables_from_current_sources(self):
        atlas.generate(self.root, check=False)
        self.assertEqual(list(self.page.parent.glob("*.tsv")), [])
        for table in self.tables.glob("*.tsv"):
            table.unlink()
        self.view.write_text(self.view.read_text() + "#Preview { ListView() }\n")
        atlas.generate(self.root, check=True)
        expected = {
            "declarations.tsv": "Kind\tName\tSource\tLine\nstruct\tListView\tmacflare/ListView.swift\t1\n"
                                "func\tload\tmacflare/ListView.swift\t2\nfunc\tfetch\tmacflare/ListView.swift\t3\n",
            "calls.tsv": "Caller\tPossible Callee\tSource\nload\tfetch\tmacflare/ListView.swift\n",
            "view-coverage.tsv": "View\tOwner\tSource\tPreview in File\nListView\tApp\tmacflare/ListView.swift\tyes\n",
            "endpoints.tsv": "Type\tRelative Path\tDeclared Reads\nitem\titems\titems.read\n",
        }
        for name, text in expected.items():
            self.assertEqual((self.tables / name).read_text(), text)

    def test_check_rejects_stale_page_without_overwriting_it(self):
        atlas.generate(self.root, check=False)
        self.page.write_text("stale")
        with self.assertRaisesRegex(SystemExit, "README.md"):
            atlas.generate(self.root, check=True)
        self.assertEqual(self.page.read_text(), "stale")

    def test_check_rejects_empty_and_malformed_tables(self):
        atlas.generate(self.root, check=False)
        self.view.write_text("struct ListView: View {}\n")
        with self.assertRaisesRegex(SystemExit, "calls.tsv"):
            atlas.generate(self.root, check=True)
        self.view.rename(self.view.with_name("List\tView.swift"))
        with self.assertRaisesRegex(SystemExit, "Invalid row"):
            atlas.generate(self.root, check=True)


if __name__ == "__main__":
    unittest.main()
