import importlib.util
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


HELPER = Path(__file__).resolve().parents[1] / "helpers" / "read_file.py"
spec = importlib.util.spec_from_file_location("omacy_reader", HELPER)
reader = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reader)


class BoundedFileTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.path = Path(temporary.name) / "a file with spaces.json"

    def run_reader(self, kind):
        return subprocess.run(
            [sys.executable, "-I", "-S", str(HELPER), kind, str(self.path)],
            capture_output=True, timeout=2, check=False,
        )

    def test_output_at_each_byte_limit(self):
        for kind, limit in (("config", 262144), ("state", 65536)):
            with self.subTest(kind=kind):
                data = "窗口".encode() + b" " * (limit - 6)
                self.path.write_bytes(data)
                result = self.run_reader(kind)
                self.assertEqual(result.returncode, 0)
                self.assertEqual(result.stdout, data)

    def test_oversize_rejected_before_read(self):
        for kind, limit in reader.LIMITS.items():
            with self.subTest(kind=kind):
                with self.path.open("wb") as file:
                    file.truncate(limit + 1)
                with patch.object(reader.os, "read", side_effect=AssertionError("unexpected read")):
                    self.assertEqual(reader.read_file(kind, self.path), (reader.INVALID, b""))

    def test_growth_after_stat_is_bounded(self):
        self.path.touch()
        lengths = []
        def growing_file(fd, size):
            lengths.append(size)
            return b"x" * size
        with patch.object(reader.os, "read", side_effect=growing_file):
            self.assertEqual(reader.read_file("state", self.path), (reader.INVALID, b""))
        self.assertEqual(lengths, [65536, 1])

    def test_short_reads_are_joined(self):
        self.path.touch()
        with patch.object(reader.os, "read", side_effect=[b"one", b" two", b""]):
            self.assertEqual(reader.read_file("state", self.path), (0, b"one two"))

    def test_missing_and_non_regular_files(self):
        self.assertEqual(self.run_reader("config").returncode, reader.MISSING)
        os.mkfifo(self.path)
        result = self.run_reader("config")
        self.assertEqual((result.returncode, result.stdout), (reader.UNREADABLE, b""))
        self.path.unlink()
        self.path.mkdir()
        self.assertEqual(self.run_reader("state").returncode, reader.UNREADABLE)

    def test_malformed_utf8_does_not_reach_the_shell(self):
        self.path.write_bytes(b'{"classes":["\x80"]}')
        result = self.run_reader("config")
        self.assertEqual((result.returncode, result.stdout), (reader.INVALID, b""))

    def test_first_save_and_exact_list(self):
        path = self.path.parent / "omacy" / "config.json"
        code, saved = reader.save_config(path, "missing", '["org.omarchy.agent","chatgpt","chatgpt","😀"]')
        self.assertEqual(code, 0)
        self.assertEqual(path.read_bytes(), saved)
        self.assertEqual(json.loads(saved), {"classes": ["org.omarchy.agent", "chatgpt", "😀"]})
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)

    def test_save_preserves_other_keys_and_symlink(self):
        source = self.path.parent / "dotfiles.json"
        original = b'{"classes":["old"],"other":{"keep":true}}\n'
        source.write_bytes(original)
        self.path.symlink_to(source)
        token = hashlib.md5(original, usedforsecurity=False).hexdigest()
        code, saved = reader.save_config(self.path, token, "[]")
        self.assertEqual(code, 0)
        self.assertTrue(self.path.is_symlink())
        self.assertEqual(source.read_bytes(), saved)
        self.assertEqual(json.loads(saved), {"classes": [], "other": {"keep": True}})

    def test_stale_edit_and_invalid_classes_do_not_overwrite(self):
        original = b'{"classes":["chatgpt"]}\n'
        self.path.write_bytes(original)
        token = hashlib.md5(original, usedforsecurity=False).hexdigest()
        self.assertEqual(reader.save_config(self.path, "missing", "[]"), (reader.CONFLICT, b""))
        for data in ('[""]', '["x\\n"]', '["\\ud800"]', '{}'):
            self.assertEqual(reader.save_config(self.path, token, data), (reader.INVALID, b""))
        self.assertEqual(self.path.read_bytes(), original)

    def test_save_ime_preference_with_list_and_preserve_it_for_old_callers(self):
        code, saved = reader.save_config(self.path, "missing", '["agent"]', "true")
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(saved), {"classes": ["agent"], "revealDuringIme": True})
        revision = hashlib.md5(saved, usedforsecurity=False).hexdigest()
        self.assertEqual(reader.save_config(self.path, revision, "[]", '"false"'), (reader.INVALID, b""))
        self.assertEqual(self.path.read_bytes(), saved)
        code, saved = reader.save_config(self.path, revision, '["other"]')
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(saved), {"classes": ["other"], "revealDuringIme": True})
        revision = hashlib.md5(saved, usedforsecurity=False).hexdigest()
        code, saved = reader.save_config(self.path, revision, '["other"]', "false")
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(saved), {"classes": ["other"], "revealDuringIme": False})

    def test_save_privacy_effect_with_other_preferences(self):
        code, saved = reader.save_config(self.path, "missing", '["agent"]', "true", '"frosted"')
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(saved), {"classes": ["agent"], "revealDuringIme": True, "privacyEffect": "frosted"})
        revision = hashlib.md5(saved, usedforsecurity=False).hexdigest()
        for invalid in ('null', '"glass"', 'true'):
            self.assertEqual(reader.save_config(self.path, revision, "[]", "false", invalid), (reader.INVALID, b""))
        self.assertEqual(self.path.read_bytes(), saved)
        code, saved = reader.save_config(self.path, revision, '["agent"]', "true", '"window-blur"')
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(saved)["privacyEffect"], "window-blur")

    def test_save_layer_exceptions_and_strength(self):
        code, saved = reader.save_config(self.path, "missing", '["agent"]', "true", '"window-blur"',
                                         '{"blurStrength":110,"ignoredLayers":["openlogi","openlogi-action-ring"],"ignoredApps":["Example.App"]}')
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(saved)["blurStrength"], 72)
        self.assertEqual(json.loads(saved)["ignoredLayers"], ["openlogi-action-ring"])
        self.assertEqual(json.loads(saved)["ignoredApps"], ["Example.App"])
        revision = hashlib.md5(saved, usedforsecurity=False).hexdigest()
        for invalid in ('{"blurStrength":1}', '{"ignoredLayers":["*"]}'):
            self.assertEqual(reader.save_config(self.path, revision, "[]", "true", '"theme"', invalid),
                             (reader.INVALID, b""))
        self.assertEqual(self.path.read_bytes(), saved)


if __name__ == "__main__":
    unittest.main()
