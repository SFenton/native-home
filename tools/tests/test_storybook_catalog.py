"""The catalog is the only source for generated Storybook stories."""

import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import storybook_catalog as catalog  # noqa: E402


class StorybookCatalogTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.mockups = self.root / ".agents/design/mockups"
        self.mockups.mkdir(parents=True)
        items = [
            {"id": "home", "kind": "page", "area": "home", "title": "Home", "mockup": "home.html"},
            {"id": "climate", "kind": "page", "area": "home", "title": "Climate", "mockup": "climate.html"},
        ]
        (self.mockups / "catalog.json").write_text(json.dumps({"items": items}), encoding="utf-8")
        for item in items:
            (self.mockups / item["mockup"]).write_text("<!doctype html>", encoding="utf-8")
        patches = [
            mock.patch.object(catalog, "CATALOG", self.mockups / "catalog.json"),
            mock.patch.object(catalog, "OUTPUT", self.root / "build/storybook-stories"),
        ]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)

    def test_write_generates_one_export_per_catalog_item(self):
        self.assertEqual(catalog.main(["--write"]), 0)
        generated = list((self.root / "build/storybook-stories").rglob("*.stories.js"))
        self.assertEqual(len(generated), 1)
        text = generated[0].read_text(encoding="utf-8")
        self.assertIn('title: "S+H Mockups/Pages/Home"', text)
        self.assertIn('id: "mockups-page-home"', text)
        self.assertIn('pageFrame("home.html", "Home")', text)
        self.assertIn('pageFrame("climate.html", "Climate")', text)

    def test_check_rejects_a_missing_catalog_page(self):
        (self.mockups / "home.html").unlink()
        self.assertEqual(catalog.main(["--check"]), 1)

    def test_rewrite_removes_stale_generated_groups(self):
        stale = self.root / "build/storybook-stories/obsolete.stories.js"
        stale.parent.mkdir(parents=True)
        stale.write_text("stale", encoding="utf-8")
        self.assertEqual(catalog.main(["--write"]), 0)
        self.assertFalse(stale.exists())

    def test_scripts_are_local_only_and_lock_the_output_directory(self):
        package = json.loads((TOOLS.parent / "package.json").read_text(encoding="utf-8"))
        scripts = package["scripts"]
        self.assertIn("--host 127.0.0.1 --port 6006", scripts["storybook"])
        self.assertIn("--output-dir build/storybook", scripts["build-storybook"])
        self.assertFalse(any("publish" in name for name in scripts))


if __name__ == "__main__":
    unittest.main()
