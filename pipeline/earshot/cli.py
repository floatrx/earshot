"""earshot-process entry point. The step runner arrives in Task 6."""
from __future__ import annotations

import sys


def main(argv: list[str] | None = None) -> int:
    argv = sys.argv[1:] if argv is None else argv
    print("usage: earshot-process <meeting-dir> [--from STEP] | --import <audio> [--project NAME]",
          file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main())
