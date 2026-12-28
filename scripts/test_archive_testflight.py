from datetime import date
from pathlib import Path
import plistlib
import tempfile
import unittest

from archive_testflight import BUNDLE, next_build


class ArchiveNumberTests(unittest.TestCase):
    def test_lower_upload_does_not_reset_the_local_sequence(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            for name, bundle, number in [
                ("earlier", BUNDLE, "2026122804"),
                ("later", BUNDLE, "1"),
                ("other", "example.unrelated", "2026122899"),
            ]:
                path = root / "2026-12-28" / f"mySportly-{name}.xcarchive"
                path.mkdir(parents=True)
                app = {"CFBundleIdentifier": bundle, "CFBundleVersion": number}
                (path / "Info.plist").write_bytes(plistlib.dumps({"ApplicationProperties": app}))
            self.assertEqual(next_build(date(2026, 12, 28), root, 1), 2026122805)
            self.assertEqual(next_build(date(2026, 12, 29), root, 1), 2026122901)

    def test_builds_from_another_mac_take_precedence_even_after_a_clock_change(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            self.assertEqual(next_build(date(2026, 12, 28), root, 2026122805), 2026122806)
            self.assertEqual(next_build(date(2026, 12, 27), root, 2026122805), 2026122806)
            self.assertEqual(next_build(date(2027, 1, 1), root, 2026123199), 2027010101)
