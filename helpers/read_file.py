"""Read bounded Omacy JSON and save class edits to the same configuration file."""

import hashlib
import json
import os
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


def save_config(path, expected, classes_input):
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
    if len(sys.argv) == 5 and sys.argv[1] == "save-config":
        status, content = save_config(sys.argv[2], sys.argv[3], sys.argv[4])
    elif len(sys.argv) == 3 and sys.argv[1] in LIMITS:
        status, content = read_file(sys.argv[1], sys.argv[2])
    else:
        sys.exit(UNREADABLE)
    if status == 0:
        sys.stdout.buffer.write(content)
    sys.exit(status)
