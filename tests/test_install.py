"""Exercise renderer replacement against disposable files and a simulated hyprctl."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parents[1]


class RendererInstall(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.module = self.home / ".local/lib/omacy/omacy.so"
        self.module.parent.mkdir(parents=True)
        self.active = self.home / "running"
        self.log = self.home / "events"
        self.log.touch()
        self.env = dict(os.environ, PATH=str(self.home), HOME=str(self.home))
        self.command("cmake", """
import sys, os
from pathlib import Path
if "-B" in sys.argv: Path(sys.argv[sys.argv.index("-B")+1]).mkdir()
if "--build" in sys.argv:
    if os.getenv("BUILD_FAIL"): sys.exit(1)
    Path(sys.argv[2], "omacy.so").write_text(os.getenv("CANDIDATE", "new"))
""")
        self.command("hyprctl", """
import os, sys, json
from pathlib import Path
home = Path.home()
running = home / "running"
args = sys.argv[1:]
if args == ["-j", "version"]:
    print(json.dumps({"version":os.getenv("COMPOSITOR_VERSION", "0.57.2"),"abiHash":os.getenv("ABI", "test-abi")}))
elif args == ["-j", "plugin", "list"]:
    print(json.dumps([{"name":"Omacy","author":"Infinifar","version":"0.2.3"}] if running.exists() else []))
else:
    assert args[0]=="plugin" and args[1] in ("load","unload")
    data = Path(args[2]).read_text()
    with (home / "events").open("a") as f: print(args[1],data,file=f)
    if args[1]=="unload":
        if os.getenv("REFUSE"): print("plugin not loaded"); sys.exit(0)
        running.unlink()
    else:
        if data=="bad": print("failed to initialize"); sys.exit(0)
        running.write_text(data)
    print("ok")
""")
        self.command("pkg-config", """
from pathlib import Path
print("-I" + str(Path.home() / "include"))
""")
        header = self.home / "include/hyprland/src/version.h"
        header.parent.mkdir(parents=True)
        header.write_text('#define GIT_COMMIT_HASH "test"\n' +
                          ''.join(f'#define {lib}_VERSION "1.0.0"\n' for lib in
                                  ["AQUAMARINE","HYPRUTILS","HYPRGRAPHICS","HYPRCURSOR","HYPRLANG"]))
        self.env["ABI"] = "test_aq_1.0_hu_1.0_hg_1.0_hc_1.0_hlg_1.0"

    def command(self, name, code):
        path = self.home / name
        path.write_text("#!/usr/bin/python3 -I\n" + code)
        path.chmod(0o700)

    def install(self, *args, success=True, **changes):
        result = subprocess.run([sys.executable, "-I", SOURCE / "install.py", *args],
                                env={**self.env, **changes}, capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        self.assertNotIn("can't open file", result.stderr)

    def existing(self):
        self.module.write_text("old")
        self.active.write_text("old")

    def test_first_install(self):
        self.install()
        self.assertEqual(self.active.read_text(), "new")
        self.assertEqual(self.log.read_text(), "load new\n")

    def test_upgrade_then_rollback(self):
        self.existing()
        self.install()
        self.assertEqual(self.active.read_text(), "new")
        self.install("--rollback")
        self.assertEqual(self.module.read_text(), "old")
        self.assertEqual(self.active.read_text(), "old")

    def test_repeat_does_not_unload_or_discard_backup(self):
        self.existing()
        self.install()
        self.log.write_text("")
        self.install()
        self.assertEqual(self.log.read_text(), "")
        self.install("--rollback")
        self.assertEqual(self.active.read_text(), "old")

    def test_absent_backup_does_not_unload(self):
        self.existing()
        self.install("--rollback", success=False)
        self.assertEqual(self.log.read_text(), "")
        self.assertEqual(self.active.read_text(), "old")

    def test_symlinks_are_preserved_and_refused(self):
        self.existing()
        backup = self.module.with_name("omacy.previous.so")
        backup.symlink_to(self.module)
        self.install(success=False)
        self.assertTrue(backup.is_symlink())
        self.assertEqual(self.log.read_text(), "")

    def test_build_and_abi_failures_leave_old_module_running(self):
        self.existing()
        self.install(success=False, BUILD_FAIL="1")
        self.install(success=False, ABI="another")
        self.assertEqual(self.log.read_text(), "")
        self.assertEqual(self.module.read_text(), "old")

    def test_rollback_checks_running_version_without_build_tools(self):
        self.existing()
        self.install()
        self.log.write_text("")
        (self.home / "pkg-config").unlink()
        (self.home / "cmake").unlink()
        self.install("--rollback", success=False, COMPOSITOR_VERSION="0.58.0")
        self.assertEqual(self.log.read_text(), "")
        self.assertEqual(self.active.read_text(), "new")
        self.install("--rollback")
        self.assertEqual(self.active.read_text(), "old")

    def test_unload_refused_leaves_files_intact(self):
        self.existing()
        self.install(success=False, REFUSE="1")
        self.assertEqual(self.module.read_text(), "old")
        self.assertEqual(self.active.read_text(), "old")

    def test_failed_load_restores_previous_module(self):
        self.existing()
        self.install(success=False, CANDIDATE="bad")
        self.assertEqual(self.module.read_text(), "old")
        self.assertEqual(self.active.read_text(), "old")
        self.assertEqual(self.log.read_text(), "unload old\nload bad\nload old\n")

    def test_failed_first_load_leaves_no_module(self):
        self.install(success=False, CANDIDATE="bad")
        self.assertFalse(self.module.exists())
        self.assertFalse(self.active.exists())
        self.assertEqual(self.log.read_text(), "load bad\n")


if __name__ == "__main__":
    unittest.main()
