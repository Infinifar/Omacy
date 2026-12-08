"""Read one Omacy JSON file for the shell, with a byte limit on the open file."""

import os
import stat
import sys


LIMITS = {"config": 256 * 1024, "state": 64 * 1024}
MISSING = 3
INVALID = 4
UNREADABLE = 5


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


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in LIMITS:
        sys.exit(UNREADABLE)
    status, content = read_file(sys.argv[1], sys.argv[2])
    if status == 0:
        sys.stdout.buffer.write(content)
    sys.exit(status)
