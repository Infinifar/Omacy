"""Read bounded Omacy JSON and save class edits to the same configuration file."""

import hashlib
import json
import os
import re
import stat
import sys
import tempfile


LIMITS = {"config": 256 * 1024, "state": 64 * 1024}
MISSING = 3
INVALID = 4
UNREADABLE = 5
CONFLICT = 6


def read_file(kind, path):
    limit = LIMITS[kind]
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_CLOEXEC | os.O_NOCTTY)
    except FileNotFoundError:
        return MISSING, b""
    except OSError:
        return UNREADABLE, b""

    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            return UNREADABLE, b""
        if info.st_size > limit:
            return INVALID, b""
        data = bytearray()
        # A regular file can grow after fstat or return fewer bytes than requested.
        while len(data) <= limit:
            part = os.read(fd, min(65536, limit + 1 - len(data)))
            if not part:
                break
            data.extend(part)
        if len(data) > limit:
            return INVALID, b""
        data.decode("utf-8", errors="strict")
        return 0, data
    except UnicodeDecodeError:
        return INVALID, b""
    except OSError:
        return UNREADABLE, b""
    finally:
        os.close(fd)


def save_config(path, expected, classes_input, ime_input=None, effect_input=None, options_input=None):
    # An intentional symlink to a dotfiles checkout stays intact.
    path = os.path.realpath(path)
    status, current = read_file("config", path)
    if status not in (0, MISSING):
        return status, b""
    revision = "missing" if status == MISSING else hashlib.md5(current, usedforsecurity=False).hexdigest()
    if revision != expected:
        return CONFLICT, b""
    try:
        classes = json.loads(classes_input)
        if not isinstance(classes, list) or len(classes) > 128 or any(
            not isinstance(value, str) or not 1 <= len(value.encode()) <= 256
            or any(ord(c) < 32 or 127 <= ord(c) <= 159 or c in "\u2028\u2029" for c in value)
            for value in classes
        ):
            return INVALID, b""
        document = {} if status == MISSING else json.loads(current)
        if not isinstance(document, dict):
            return INVALID, b""
        document["classes"] = list(dict.fromkeys(classes))
        if ime_input is not None:
            reveal_during_ime = json.loads(ime_input)
            if not isinstance(reveal_during_ime, bool):
                return INVALID, b""
            document["revealDuringIme"] = reveal_during_ime
        if effect_input is not None:
            effect = json.loads(effect_input)
            if effect not in ("theme", "frosted", "window-blur"):
                return INVALID, b""
            document["privacyEffect"] = effect
        if options_input is not None:
            options = json.loads(options_input)
            if not isinstance(options, dict):
                return INVALID, b""
            strength = options.get("blurStrength", 72)
            layers = options.get("ignoredLayers", [])
            apps = options.get("ignoredApps", [])
            composition = options.get("revealDuringComposition", False)
            if type(strength) is not int or strength not in (52, 62, 72, 90, 110) or not isinstance(layers, list) or len(layers) > 32:
                return INVALID, b""
            if any(not isinstance(layer, str) or not re.fullmatch(r"[A-Za-z0-9._-]{1,128}", layer) for layer in layers):
                return INVALID, b""
            if not isinstance(composition, bool):
                return INVALID, b""
            if not isinstance(apps, list) or len(apps) > 32 or any(
                not isinstance(app, str) or not 1 <= len(app.encode()) <= 256
                or any(ord(c) < 32 or 127 <= ord(c) <= 159 or c in "\u2028\u2029" for c in app)
                for app in apps
            ):
                return INVALID, b""
            document["blurStrength"] = min(strength, 72)
            document["ignoredLayers"] = sorted({"openlogi-action-ring" if layer == "openlogi" else layer for layer in layers})
            document["ignoredApps"] = sorted(set(apps))
            document["revealDuringComposition"] = composition
        result = (json.dumps(document, ensure_ascii=False, indent=2, allow_nan=False) + "\n").encode()
        if len(result) > LIMITS["config"]:
            return INVALID, b""
    except (ValueError, RecursionError):
        return INVALID, b""

    directory = os.path.dirname(path)
    temporary = None
    try:
        os.makedirs(directory, mode=0o700, exist_ok=True)
        mode = 0o600 if status == MISSING else stat.S_IMODE(os.stat(path).st_mode) & 0o777
        fd, temporary = tempfile.mkstemp(prefix=".omacy-", dir=directory)
        with os.fdopen(fd, "wb") as output:
            os.fchmod(output.fileno(), mode)
            output.write(result)
        # Catch an edit that happened while serializing or writing the new document.
        last_status, last_data = read_file("config", path)
        if (last_status, last_data) != (status, current):
            return CONFLICT, b""
        if status == MISSING:
            try:
                os.link(temporary, path)
            except FileExistsError:
                return CONFLICT, b""
        else:
            os.replace(temporary, path)
            temporary = None
        return 0, result
    except OSError:
        return UNREADABLE, b""
    finally:
        if temporary is not None:
            os.unlink(temporary)


if __name__ == "__main__":
    if len(sys.argv) in (5, 6, 7, 8) and sys.argv[1] == "save-config":
        status, content = save_config(*sys.argv[2:])
    elif len(sys.argv) == 3 and sys.argv[1] in LIMITS:
        status, content = read_file(sys.argv[1], sys.argv[2])
    else:
        sys.exit(UNREADABLE)
    if status == 0:
        sys.stdout.buffer.write(content)
    sys.exit(status)
