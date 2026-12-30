"""Atomic same-directory replacement used only by the macOS PC fixture."""
import os
import sys


def main(target: str, staging: str) -> int:
    target = os.path.abspath(target)
    staging = os.path.abspath(staging)
    target_dir = os.path.dirname(target)
    if target_dir != os.path.dirname(staging) or not os.path.isfile(staging):
        return 1
    try:
        descriptor = os.open(staging, os.O_RDWR)
        try:
            os.fsync(descriptor)
        finally:
            os.close(descriptor)
        os.replace(staging, target)
    except OSError:
        return 1
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(2)
    raise SystemExit(main(sys.argv[1], sys.argv[2]))
