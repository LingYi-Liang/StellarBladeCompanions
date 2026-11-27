"""Run the offline Lua and Python tests from the repository root."""

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def main() -> int:
    texlua = shutil.which("texlua")
    if texlua is None:
        print("texlua was not found on PATH.", file=sys.stderr)
        return 1

    lua_tests = sorted((ROOT / "tests").glob("*.lua"))
    python_tests = sorted((ROOT / "tests").glob("test_*.py"))
    if not lua_tests:
        print("No tests/*.lua files found.", file=sys.stderr)
        return 1

    scratch = ROOT / ".lab" / "tmp"
    scratch.mkdir(parents=True, exist_ok=True)
    failures = 0
    for test in lua_tests + python_tests:
        relative = test.relative_to(ROOT)
        print(f"[RUN] {relative.as_posix()}", flush=True)
        with tempfile.TemporaryDirectory(prefix=f"{test.stem}-", dir=scratch) as directory:
            env = dict(os.environ, SC_TEST_TMP=directory)
            executable = texlua if test.suffix == ".lua" else sys.executable
            completed = subprocess.run([executable, str(relative)], cwd=ROOT, env=env)
        if completed.returncode:
            failures += 1
            print(f"[FAIL] {relative.as_posix()} (exit {completed.returncode})", flush=True)
        else:
            print(f"[PASS] {relative.as_posix()}", flush=True)
    total = len(lua_tests) + len(python_tests)
    print(f"{total - failures} passed, {failures} failed.")
    return int(bool(failures))


if __name__ == "__main__":
    raise SystemExit(main())
