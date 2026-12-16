"""Compile the real session with headless regression cases and optionally run on GVM."""

import argparse
import os
from pathlib import Path
import select
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--compiler")
    source.add_argument("--run-module", type=Path)
    parser.add_argument("--vm")
    args = parser.parse_args()
    module = args.run_module
    if args.compiler:
        root = Path(__file__).resolve().parents[1]
        build = root / "build"
        build.mkdir(exist_ok=True)
        combined = build / "session-test.al"
        combined.write_text(
            (root / "session.al").read_text(encoding="utf-8") + "\n"
            + (root / "tests/session_cases.al").read_text(encoding="utf-8"),
            encoding="utf-8",
        )
        module = build / "session-test.albc"
        subprocess.run([args.compiler, str(combined), "-o", str(module)], check=True)
        print(f"Compiled session regression tests to {module}")
    if not args.vm:
        return

    with tempfile.TemporaryDirectory(prefix="tactical-session-test-") as tmp:
        directory = Path(tmp)
        fifo = directory / "stdout"
        os.mkfifo(fifo, 0o600)
        reader = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
        try:
            subprocess.run(
                [args.vm, "--app-id", "session-test", "--data-root", str(directory),
                 "--assets-root", str(directory), "--stdout-path", str(fifo),
                 str(module.resolve())],
                check=True,
                timeout=30,
            )
            output = b""
            while select.select([reader], [], [], 0)[0]:
                output += os.read(reader, 65536)
            print(output.decode(), end="")
            if b"SESSION PASS 5\n" not in output or b"FAIL" in output:
                raise SystemExit("Session regression tests failed")
        finally:
            os.close(reader)


if __name__ == "__main__":
    main()
