"""Deploy the Lua runtime to the StellarCompanions UE4SS mod folder."""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
UE4SS_PATH = Path("SB") / "Binaries" / "Win64" / "ue4ss"
STEAM_DEFAULT = Path(r"C:\Program Files (x86)\Steam")
MOD_NAME = "StellarCompanions"


def steam_libraries() -> list[Path]:
    """Steam library roots from the registry and libraryfolders.vdf."""
    roots = []
    try:
        import winreg
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam") as key:
            roots.append(Path(winreg.QueryValueEx(key, "SteamPath")[0]))
    except (ImportError, OSError):
        pass
    roots.append(STEAM_DEFAULT)
    libraries = []
    for root in roots:
        libraries.append(root)
        folders = root / "steamapps" / "libraryfolders.vdf"
        if folders.is_file():
            text = folders.read_text(encoding="utf-8", errors="replace")
            libraries += [Path(path.replace("\\\\", "\\")) for path in re.findall(r'"path"\s+"([^"]+)"', text)]
    return libraries


def detect_game() -> Path:
    """The Stellar Blade folder in a Steam library, else Steam's default location."""
    for library in steam_libraries():
        game = library / "steamapps" / "common" / "StellarBlade"
        if (game / UE4SS_PATH.parent).is_dir():
            return game
    return STEAM_DEFAULT / "steamapps" / "common" / "StellarBlade"


DEFAULT_GAME = detect_game()
DEV_SCRIPTS = {"sc_lab.lua", "sc_kit.lua"}
BUILD_FLAVOR = re.compile(rb'(?m)^(\s*(?:local[ \t]+)?BUILD_FLAVOR[ \t]*=[ \t]*)"dev"')
BUILD_VERSION = re.compile(rb'(?m)^\s*(?:local[ \t]+)?BUILD_VERSION[ \t]*=[ \t]*"([^"\r\n]+)"')
MOD_ENTRY = re.compile(rb"(?mi)^[ \t]*StellarCompanions[ \t]*:[ \t]*[01][ \t]*(?=\r?$)")


def atomic_write(path: Path, content: bytes) -> None:
    descriptor, name = tempfile.mkstemp(dir=path.parent, prefix=path.name + ".", suffix=".tmp")
    temporary = Path(name)
    try:
        with os.fdopen(descriptor, "wb") as handle:
            handle.write(content)
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def checked_path(root: Path, relative: str | Path) -> Path:
    target = root / relative
    resolved = target.resolve()
    if resolved != target or not resolved.is_relative_to(root):
        raise ValueError(f"Unexpected linked deployment path: {target}")
    return target


def enabled_registration(content: bytes) -> bytes:
    bom = b"\xef\xbb\xbf" if content.startswith(b"\xef\xbb\xbf") else b""
    body = content[len(bom):]
    # UE4SS skips any line containing a semicolon, even an inline comment.
    # Preserve those lines and ensure there is an uncommented registration.
    entry = b"StellarCompanions : 1"
    updated, count = MOD_ENTRY.subn(entry, body)
    if count:
        return bom + updated
    newline = b"\r\n" if b"\r\n" in body or not body else b"\n"
    separator = newline if body and not body.endswith((b"\r", b"\n")) else b""
    return bom + body + separator + entry + newline


def install_scripts(source: Path, scripts: Path, main_text: bytes, release: bool) -> None:
    with tempfile.TemporaryDirectory(dir=scripts.parent, prefix=".deploy-") as directory:
        stage = Path(directory)
        incoming = stage / "Scripts"
        previous = stage / "previous"
        ignore = shutil.ignore_patterns(*DEV_SCRIPTS) if release else None
        shutil.copytree(source, incoming, ignore=ignore)
        if release:
            atomic_write(incoming / "main.lua", main_text)
        if scripts.exists():
            scripts.rename(previous)
        try:
            incoming.rename(scripts)
        except OSError:
            if previous.exists():
                previous.rename(scripts)
            raise


def deploy(game: Path, release: bool, dry_run: bool) -> None:
    source = ROOT / "runtime" / "Scripts"
    main_text = (source / "main.lua").read_bytes()
    version_match = BUILD_VERSION.search(main_text)
    if version_match is None:
        raise ValueError("BUILD_VERSION is missing in runtime/Scripts/main.lua.")
    version = version_match[1].decode("ascii")
    flavor = "release" if release else "dev"
    if release:
        main_text, replacements = BUILD_FLAVOR.subn(rb'\g<1>"release"', main_text)
        if replacements != 1:
            raise ValueError("Expected one BUILD_FLAVOR = \"dev\" in runtime/Scripts/main.lua.")

    game = game.resolve()
    ue4ss = checked_path(game, UE4SS_PATH)
    mods = checked_path(ue4ss, "Mods")
    mod = checked_path(mods, MOD_NAME)
    scripts = checked_path(mod, "Scripts")
    stamp_path = checked_path(mod, "version.json")
    enabled_path = checked_path(mod, "enabled.txt")
    runtime = checked_path(mod, "Runtime")
    dev = checked_path(runtime, "dev")
    mods_file = checked_path(mods, "mods.txt")
    if not release:
        dev_flag = checked_path(dev, "enabled")
        lab = checked_path(dev, "lab")

    now = datetime.now(timezone.utc)
    backup = checked_path(ROOT, Path("backups") / f"deploy-{now:%Y%m%dT%H%M%S%fZ}")
    print(f"{'Dry run' if dry_run else 'Deploy'} {version} ({flavor}) to {mod}")
    print(f"Back up existing Scripts and version.json to {backup}, if present.")
    print(f"Replace {scripts} from {source}.")
    print(f"Create {runtime} if needed and preserve its user data.")
    if release:
        print("Set BUILD_FLAVOR to release, exclude sc_lab.lua and sc_kit.lua, and remove Runtime/dev.")
    else:
        print("Create Runtime/dev/lab and enable the development channel.")
    print(f"Ensure enabled.txt exists, enable {MOD_NAME} in {mods_file}, and write version.json.")
    if dry_run:
        return
    if not ue4ss.is_dir():
        raise FileNotFoundError(f"UE4SS install directory was not found: {ue4ss}")
    if scripts.exists() and not scripts.is_dir():
        raise ValueError(f"Expected a Scripts directory: {scripts}")

    git = subprocess.run(
        ["git", "rev-parse", "--short", "HEAD"], cwd=ROOT, check=True,
        capture_output=True, text=True,
    ).stdout.strip()
    stamp = {
        "product": MOD_NAME,
        "version": version,
        "build": flavor,
        "git": git,
        "deployedAt": now.isoformat(timespec="seconds"),
    }
    if scripts.exists() or stamp_path.exists():
        backup.mkdir(parents=True)
        if scripts.exists():
            shutil.copytree(scripts, backup / "Scripts", symlinks=True)
        if stamp_path.exists():
            shutil.copy2(stamp_path, backup / "version.json")

    runtime.mkdir(parents=True, exist_ok=True)
    install_scripts(source, scripts, main_text, release)
    if release:
        if dev.exists():
            shutil.rmtree(dev)
    else:
        lab.mkdir(parents=True, exist_ok=True)
        if not dev_flag.exists():
            atomic_write(dev_flag, b"")
    if not enabled_path.exists():
        atomic_write(enabled_path, b"")
    existing_mods = mods_file.read_bytes() if mods_file.exists() else b""
    updated_mods = enabled_registration(existing_mods)
    if updated_mods != existing_mods:
        atomic_write(mods_file, updated_mods)
    atomic_write(stamp_path, (json.dumps(stamp, indent=2) + "\n").encode("utf-8"))
    print(f"Deployed {stamp_path}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, default=DEFAULT_GAME, help="Stellar Blade installation directory")
    parser.add_argument("--release", action="store_true", help="Deploy with the development channel removed")
    parser.add_argument("--dry-run", action="store_true", help="Print the deployment plan without writing files")
    args = parser.parse_args()
    try:
        deploy(args.game, args.release, args.dry_run)
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        print(f"Deployment failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
