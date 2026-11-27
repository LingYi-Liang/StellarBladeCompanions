"""Submit development jobs and inspect the Stellar Companions v2 runtime."""

import argparse
import json
import math
import os
import re
import sys
import tempfile
import time
import uuid
from collections import deque
from contextlib import contextmanager
from pathlib import Path

from dev_deploy import DEFAULT_GAME, MOD_NAME, UE4SS_PATH


SESSION = re.compile(r"[0-9a-fA-F]{16}")


def positive_seconds(text: str) -> float:
    try:
        seconds = float(text)
    except ValueError as error:
        raise argparse.ArgumentTypeError("Expected a positive number of seconds.") from error
    if not math.isfinite(seconds) or seconds <= 0:
        raise argparse.ArgumentTypeError("Expected a positive number of seconds.")
    return seconds


def read_object(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError(f"Expected a JSON object in {path}.")
    return value


def publish(path: Path, text: str) -> None:
    descriptor, name = tempfile.mkstemp(dir=path.parent, prefix=path.name + ".", suffix=".tmp")
    temporary = Path(name)
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(text)
        # Both operations publish a complete file and fail if the mailbox is occupied.
        if os.name == "nt":
            temporary.rename(path)
        else:
            os.link(temporary, path)
    except FileExistsError as error:
        raise ValueError(f"Mailbox already occupied: {path}") from error
    finally:
        temporary.unlink(missing_ok=True)


@contextmanager
def command_sender(runtime: Path):
    # Hold the lock through acknowledgement so cooperating senders never lose
    # their result to a second command. Closing the file releases the OS lock.
    with (runtime / ".inbox.send.lock").open("a+b") as handle:
        handle.seek(0)
        try:
            if os.name == "nt":
                import msvcrt

                msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl

                fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as error:
            raise ValueError("A command sender already holds the inbox lock.") from error
        yield


def wait_for(path: Path, id_: str, timeout: float, session: str | None = None) -> dict | None:
    deadline = time.monotonic() + timeout
    while True:
        try:
            value = read_object(path)
        except (FileNotFoundError, PermissionError, ValueError):
            value = {}
        if value.get("id") == id_ and (session is None or value.get("session") == session):
            return value
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return None
        time.sleep(min(0.1, remaining))


def describe_heartbeat(runtime: Path, stream=None) -> None:
    try:
        session, timestamp, sequence = (runtime / "heartbeat.txt").read_text(encoding="ascii").split()
        if not SESSION.fullmatch(session):
            raise ValueError("Invalid heartbeat session.")
        age = time.time() - int(timestamp)
        print(f"Heartbeat age: {age:.1f}s | session: {session} | sequence: {int(sequence)}", file=stream)
    except (OSError, ValueError):
        print("Heartbeat age: unavailable", file=stream)


def recent_log(log: Path, count: int, *, only_sc: bool = False) -> list[str]:
    with log.open(encoding="utf-8-sig", errors="replace") as handle:
        if only_sc:
            return list(deque((line for line in handle if "[SC]" in line), maxlen=count))
        tail = deque(handle, maxlen=count)
        return [line for line in tail if "[SC]" in line or "Error" in line]


def show_timeout(runtime: Path, log: Path, wait_for_name: str, id_: str) -> int:
    print(f"Timed out waiting for {wait_for_name} {id_}. Outcome unconfirmed.", file=sys.stderr)
    describe_heartbeat(runtime, sys.stderr)
    try:
        lines = recent_log(log, 20, only_sc=True)
        if lines:
            print("Last 20 [SC] entries:", file=sys.stderr)
            print("".join(lines).rstrip("\r\n"), file=sys.stderr)
        else:
            print("No [SC] entries in UE4SS.log.", file=sys.stderr)
    except OSError as error:
        print(f"Could not read UE4SS.log: {error}", file=sys.stderr)
    return 1


def submit_job(runtime: Path, code: str, timeout: float) -> tuple[dict | None, str]:
    dev = runtime / "dev"
    directory = dev / "lab"
    if not (dev / "enabled").is_file() or not directory.is_dir():
        raise ValueError("The development channel is unavailable. Use a development deployment.")
    if (directory / "running.lua").exists():
        raise ValueError("A lab job is already running.")

    id_ = uuid.uuid4().hex
    publish(directory / "job.lua", f"--@id {id_}\n{code}")
    return wait_for(directory / f"result-{id_}.json", id_, timeout), id_


def run_job(runtime: Path, log: Path, source: Path, timeout: float) -> int:
    result, id_ = submit_job(runtime, source.read_text(encoding="utf-8-sig"), timeout)
    if result is None:
        return show_timeout(runtime, log, "lab result", id_)

    for line in result.get("lines", []):
        print(line)
    if "value" in result:
        print(json.dumps(result["value"], ensure_ascii=False, indent=2))
    if result.get("ok") is True:
        return 0
    print(result.get("traceback") or result.get("error") or "Lab job failed.", file=sys.stderr)
    return 1


def print_status(runtime: Path) -> int:
    try:
        status = read_object(runtime / "status.json")
    except (OSError, ValueError) as error:
        print(f"Could not read status.json: {error}", file=sys.stderr)
        describe_heartbeat(runtime, sys.stderr)
        return 1
    print(json.dumps(status, ensure_ascii=False, indent=2))
    print(f"Session: {status.get('session', 'unavailable')}")
    describe_heartbeat(runtime)
    return 0


def submit_command(runtime: Path, command: str, args, timeout: float,
                   *, expected_session: str | None = None) -> tuple[dict | None, str]:
    with command_sender(runtime):
        session = read_object(runtime / "status.json").get("session")
        if not isinstance(session, str) or not SESSION.fullmatch(session):
            raise ValueError("status.json has no valid v2 session ID.")
        if expected_session is not None and session != expected_session:
            raise ValueError("The runtime session changed before the command was sent.")
        if (runtime / "inbox.processing.json").exists():
            raise ValueError("A command is already being processed.")
        id_ = uuid.uuid4().hex
        request = {"id": id_, "session": session, "issued": int(time.time()), "cmd": command, "args": args}
        publish(runtime / "inbox.json", json.dumps(request, ensure_ascii=False, allow_nan=False))
        return wait_for(runtime / "ack.json", id_, timeout, session), id_


def send(runtime: Path, log: Path, command: str, arguments: str, timeout: float) -> int:
    acknowledgement, id_ = submit_command(runtime, command, json.loads(arguments), timeout)
    if acknowledgement is None:
        return show_timeout(runtime, log, "acknowledgement", id_)
    print(json.dumps(acknowledgement, ensure_ascii=False, indent=2))
    return int(acknowledgement.get("ok") is not True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, default=DEFAULT_GAME, help="Stellar Blade installation directory")
    commands = parser.add_subparsers(dest="action", required=True)
    run = commands.add_parser("run", help="Submit a Lua source file")
    run.add_argument("source", type=Path)
    run.add_argument("--timeout", type=positive_seconds, default=125.0, metavar="SECONDS")
    evaluate = commands.add_parser("eval", help="Submit a Lua snippet")
    evaluate.add_argument("code")
    evaluate.add_argument("--timeout", type=positive_seconds, default=125.0, metavar="SECONDS")
    commands.add_parser("status", help="Show status and heartbeat")
    sender = commands.add_parser("send", help="Send a v2 runtime command")
    sender.add_argument("command")
    sender.add_argument("arguments", nargs="?", default="{}", metavar="JSON")
    sender.add_argument("--timeout", type=positive_seconds, default=12.0, metavar="SECONDS")
    tail = commands.add_parser("log", help="Filter the last N lines of UE4SS.log")
    tail.add_argument("count", type=int, nargs="?", default=100, metavar="N")
    options = parser.parse_args()
    ue4ss = options.game / UE4SS_PATH
    runtime = ue4ss / "Mods" / MOD_NAME / "Runtime"
    log = ue4ss / "UE4SS.log"
    try:
        if options.action == "run":
            return run_job(runtime, log, options.source, options.timeout)
        if options.action == "eval":
            with tempfile.TemporaryDirectory(prefix="stellar-lab-") as directory:
                source = Path(directory) / "eval.lua"
                source.write_text(options.code, encoding="utf-8")
                return run_job(runtime, log, source, options.timeout)
        if options.action == "status":
            return print_status(runtime)
        if options.action == "send":
            return send(runtime, log, options.command, options.arguments, options.timeout)
        if options.count < 1:
            parser.error("N must be positive.")
        print("".join(recent_log(log, options.count)), end="")
    except (OSError, ValueError) as error:
        print(f"Lab command failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
