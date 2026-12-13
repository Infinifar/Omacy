#!/usr/bin/python3 -I
"""Build and switch the Omacy renderer in the current Hyprland session."""

import argparse
import fcntl
import filecmp
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

SOURCE = Path(__file__).resolve().parent
DEST = Path.home() / ".local/lib/omacy"
MODULE = DEST / "omacy.so"
BACKUP = DEST / "omacy.previous.so"


def output(*args):
    return subprocess.check_output(args, text=True, timeout=30).strip()


def running_abi():
    running = json.loads(output("hyprctl", "-j", "version"))
    if not isinstance(running, dict) or running.get("version") != "0.57.2" or not running.get("abiHash"):
        raise RuntimeError("Omacy requires a running Hyprland 0.57.2 session.")
    return running["abiHash"]


def check_abi():
    """Mirror Hyprland 0.57.2's PluginAPI.hpp client hash before disconnecting."""
    expected = running_abi()
    flags = shlex.split(output("pkg-config", "--cflags-only-I", "hyprland"))
    paths = [Path(arg[2:]) for arg in flags if arg.startswith("-I")]
    candidates = [p / "hyprland/src/version.h" for p in paths]
    candidates.extend(p / "src/version.h" for p in paths if p.name == "hyprland")
    header = next((p for p in candidates if p.is_file()), None)
    if not header:
        raise RuntimeError("Missing Hyprland development headers.")
    defs = dict(re.findall(r'^#define\s+(\w+)\s+"([^"]+)"', header.read_text(), re.M))
    abi = defs["GIT_COMMIT_HASH"]
    for key, name in (("aq", "AQUAMARINE"), ("hu", "HYPRUTILS"), ("hg", "HYPRGRAPHICS"),
                      ("hc", "HYPRCURSOR"), ("hlg", "HYPRLANG")):
        abi += f"_{key}_" + defs[name + "_VERSION"].rsplit(".", 1)[0]
    if expected != abi:
        raise RuntimeError("Hyprland headers differ from the running compositor. Check the package and session versions.")


def loaded():
    plugins = json.loads(output("hyprctl", "-j", "plugin", "list"))
    return any(p["name"] == "Omacy" and p["author"] == "Infinifar" for p in plugins)


def switch(action):
    reply = output("hyprctl", "plugin", action, MODULE)
    if reply != "ok":
        raise RuntimeError(f"hyprctl plugin {action} failed: {reply}")


def activate(stage, candidate):
    old = stage / "old.so"
    if MODULE.exists():
        os.link(MODULE, old)
    active = loaded()
    if active and not old.exists():
        raise RuntimeError("Omacy is running from another location. Unload that copy first.")
    if active and filecmp.cmp(old, candidate, shallow=False):
        print("The current renderer is already installed and loaded.")
        return

    replaced = False
    try:
        if active:
            switch("unload")
        candidate.replace(MODULE)
        replaced = True
        switch("load")
        if not loaded():
            raise RuntimeError("Hyprland did not confirm Omacy after loading.")
        if old.exists() and not filecmp.cmp(old, MODULE, shallow=False):
            old.replace(BACKUP)
    except (Exception, KeyboardInterrupt):
        # An IPC timeout may occur after the compositor accepted the request.
        # Restore the file even if the live session can no longer be reached.
        try:
            if replaced:
                try:
                    if loaded():
                        switch("unload")
                finally:
                    if old.exists():
                        old.replace(MODULE)
                    else:
                        MODULE.unlink()
            if active and not loaded():
                switch("load")
                if not loaded():
                    raise RuntimeError("The previous renderer did not reconnect.")
        except (Exception, KeyboardInterrupt) as error:
            raise RuntimeError(f"Automatic recovery incomplete. Check {MODULE} and hyprctl plugin list: {error}") from error
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rollback", action="store_true", help="restore the previous native module")
    args = parser.parse_args()
    # Hyprland 0.57.2 splits plugin paths on spaces and accepts batch separators.
    if any(ch.isspace() or ch == ";" for ch in str(MODULE)):
        raise RuntimeError("Hyprland requires an unambiguous plugin path without spaces or semicolons.")
    DEST.mkdir(parents=True, exist_ok=True)
    lock = os.open(DEST, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if MODULE.is_symlink() or BACKUP.is_symlink():
            raise RuntimeError("Refusing to replace a symlinked renderer or backup.")
        with tempfile.TemporaryDirectory(dir=DEST, prefix=".install-") as directory:
            stage = Path(directory)
            if args.rollback:
                if not BACKUP.is_file():
                    raise RuntimeError(f"No backup found at {BACKUP}")
                # A backup checks its own ABI on load, independent of today's headers.
                running_abi()
                candidate = stage / "rollback.so"
                shutil.copy2(BACKUP, candidate)
            else:
                check_abi()
                build = stage / "build"
                subprocess.run(["cmake", "-S", SOURCE, "-B", build, "-DCMAKE_BUILD_TYPE=Release",
                                "-DBUILD_TESTING=OFF"], check=True)
                subprocess.run(["cmake", "--build", build, "--parallel", "2"], check=True)
                candidate = build / "omacy.so"
                check_abi()
            if not candidate.is_file() or not candidate.stat().st_size:
                raise RuntimeError("Renderer build is missing or empty.")
            candidate.chmod(0o755)
            activate(stage, candidate)
    finally:
        os.close(lock)
    print(f"Omacy renderer loaded from {MODULE}. Check the bar icon after the shell reconnects.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, subprocess.SubprocessError, RuntimeError, ValueError, KeyError) as error:
        sys.exit(f"Omacy installation failed: {error}")
