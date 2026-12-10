"""The legacy-style hub is a local Storybook dependency, never a publisher."""

import io
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
import mockups_hub as hub  # noqa: E402


class LocalHubBuildTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.mockups = self.root / ".agents/design/mockups"
        page = self.mockups / "pages/home/home/home.html"
        page.parent.mkdir(parents=True)
        page.write_text("<!doctype html><html><head><title>Home</title></head><body>Home</body></html>", encoding="utf-8")
        (self.mockups / "catalog.json").write_text(json.dumps({
            "areas": ["home"],
            "items": [{
                "id": "home", "kind": "page", "area": "home", "title": "Home",
                "mockup": "pages/home/home/home.html", "status": "shipped",
            }],
        }), encoding="utf-8")
        template = self.root / "template.html"
        template.write_text("<!doctype html><title>Hub</title>__NAV__ __COUNT__ __SECTIONS__", encoding="utf-8")
        self.out = self.root / "build/mockups-hub"
        patches = [
            mock.patch.object(hub, "ROOT", self.root),
            mock.patch.object(hub, "MOCKUPS", self.mockups),
            mock.patch.object(hub, "TEMPLATE", template),
            mock.patch.object(hub, "OUT", self.out),
        ]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)

    def test_build_creates_local_hub_and_wrapped_page(self):
        out = io.StringIO()
        with redirect_stdout(out):
            self.assertEqual(hub.main([]), 0)
        self.assertTrue((self.out / "index.html").is_file())
        page = self.out / "a/pages/home/home/home.html"
        self.assertTrue(page.is_file())
        self.assertIn("S+H Mockups", page.read_text(encoding="utf-8"))
        self.assertIn("built local hub", out.getvalue())
        self.assertFalse((self.root / "build/mockups-hub.published").exists())

    def test_publish_only_options_are_rejected(self):
        for option in ("--batches", "--mark-published", "--allow-older"):
            with self.subTest(option=option):
                self.assertEqual(hub.main([option]), 2)


if __name__ == "__main__":
    unittest.main()
