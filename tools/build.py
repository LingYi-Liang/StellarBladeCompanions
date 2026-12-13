"""Build the standalone Win64 assistant and the release-only UE4SS mod."""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path
from urllib.parse import urlparse
from zipfile import ZIP_DEFLATED, ZipFile

from dev_deploy import BUILD_FLAVOR, BUILD_VERSION, DEV_SCRIPTS

ROOT = Path(__file__).resolve().parents[1]
NAME = "StellarBladeCompanions"
MOD_NAME = "StellarCompanions"
SDK_NAME = "microsoft.web.webview2.1.0.4191.47.nupkg"
SDK_FILES = (
    "lib/net462/Microsoft.Web.WebView2.Core.dll",
    "lib/net462/Microsoft.Web.WebView2.WinForms.dll",
    "runtimes/win-x64/native/WebView2Loader.dll",
)
UI_FILES = (
    "index.html", "tokens.css", "style.css", "pages.css", "app.js", "config.js",
    "mock-runtime.js", "changelog.js", "preview-notes.js", "pages.js", "squad.js",
    "combat-data.js", "codex-data.js", "codex.js",
    "assets/stellar-blade.ico",
    "portraits/icon_npc_raven.webp",
    "portraits/icon_npc_tachynpc.webp", "portraits/icon_npc_scarlet.webp",
)
WINDOWS = Path(os.environ.get("WINDIR", "C:/Windows"))
FRAMEWORK = WINDOWS / "Microsoft.NET/Framework64/v4.0.30319"
DESKTOP_RELEASES = ROOT / "local-diagnostics" / "desktop-releases"
DEFAULT_SDK = Path(os.environ.get(
    "STELLAR_COMPANIONS_WEBVIEW2_SDK",
    Path.home() / ".nuget" / "packages" / "microsoft.web.webview2" / "1.0.4191.47" / SDK_NAME,
))

CONFIG = """<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <startup>
    <supportedRuntime version="v4.0" sku=".NETFramework,Version=v4.8" />
  </startup>
  <runtime>
    <AppContextSwitchOverrides value="Switch.System.Net.DontEnableSchUseStrongCrypto=false;Switch.System.Net.DontEnableSystemDefaultTlsVersions=false" />
  </runtime>
  <System.Windows.Forms.ApplicationConfigurationSection>
    <add key="DpiAwareness" value="PerMonitorV2" />
  </System.Windows.Forms.ApplicationConfigurationSection>
</configuration>
"""

MANIFEST = """<?xml version="1.0" encoding="utf-8"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity name="StellarBladeCompanions" version="1.0.0.0" />
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security><requestedPrivileges>
      <requestedExecutionLevel level="asInvoker" uiAccess="false" />
    </requestedPrivileges></security>
  </trustInfo>
  <dependency>
    <dependentAssembly>
      <assemblyIdentity type="win32" name="Microsoft.Windows.Common-Controls" version="6.0.0.0"
         processorArchitecture="*" publicKeyToken="6595b64144ccf1df" language="*" />
    </dependentAssembly>
  </dependency>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
   <application><supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}" /></application>
  </compatibility>
</assembly>
"""


def write_metadata(path: Path, metadata: dict) -> None:
    path.write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")


def default_manual_config() -> dict:
    return {
        "keys": {
            "keyboard": {
                "raven": "F6",
                "tachy": "F7",
                "scarlet": "F8",
                "recall_all": "F9",
                "hold_all": "F10",
                "summon_all": "None",
                "dismiss_all": "None",
                "cycle_stance": "None",
                "toggle_pass_through": "None",
                "summon_last_codex": "None",
                "clear_codex": "None",
            },
            "gamepad": {
                "modifier": "Gamepad_LeftShoulder",
                "raven": "Gamepad_DPad_Left",
                "tachy": "Gamepad_DPad_Up",
                "scarlet": "Gamepad_DPad_Right",
                "recall_all": "Gamepad_DPad_Down",
                "hold_all": "None",
                "summon_all": "None",
                "dismiss_all": "None",
                "cycle_stance": "None",
                "toggle_pass_through": "None",
                "summon_last_codex": "None",
                "clear_codex": "None",
            },
        },
        "default_stance": "retaliate",
        "restore_squad": False,
        "pass_through": True,
        "native_ai": True,
        "disable_grabs": True,
        "reduce_impact": True,
        "notices": True,
        "sprint": True,
        "tribe_mode": "npc",
    }


MANUAL_KEYS_GUIDE = """Stellar Companions — Pure-Lua Offline Installation & Hotkey Guide
=================================================================

1. Requirements & Manual Installation
-------------------------------------
- Requires SB-UE4SS 1.3 for Stellar Blade installed at:
  <Game Folder>\\SB\\Binaries\\Win64\\ue4ss
  (Older UE4SS builds will NOT load the scripts.)
- Extract the "StellarCompanions" folder into:
  <Game Folder>\\SB\\Binaries\\Win64\\ue4ss\\Mods\\StellarCompanions
- Make sure <Game Folder>\\SB\\Binaries\\Win64\\ue4ss\\Mods\\mods.txt contains:
  StellarCompanions : 1

2. Changing Hotkeys in Notepad (No Desktop App Needed)
------------------------------------------------------
Open "Runtime\\config.json" inside this folder with Notepad (UTF-8).
Do not edit "Scripts\\sc_config.lua" directly — keeping your changes in
"Runtime\\config.json" preserves your bindings across future script updates.

- Set any action (except keys.gamepad.modifier) to "None" to unbind it.
- Every bound key must be unique across keyboard and gamepad.
- Save "Runtime\\config.json" and press Ctrl+R in game (or restart the game)
  to reload your hotkeys immediately.

Common Keyboard Key Names:
  "F1" .. "F12", "Insert", "Delete", "Home", "End", "PageUp", "PageDown",
  "Up", "Down", "Left", "Right", "A" .. "Z", "Zero" .. "Nine",
  "NumPadZero" .. "NumPadNine", "Add", "Subtract", "Multiply", "Divide",
  "None" (unbound)

Common Controller Key Names (held together with "modifier"):
  "Gamepad_LeftShoulder"    (LB / L1 — default modifier)
  "Gamepad_RightShoulder"   (RB / R1)
  "Gamepad_LeftTrigger"     (LT / L2)
  "Gamepad_RightTrigger"    (RT / R2)
  "Gamepad_DPad_Left", "Gamepad_DPad_Up", "Gamepad_DPad_Right", "Gamepad_DPad_Down"
  "Gamepad_LeftThumbstick"  (L3), "Gamepad_RightThumbstick" (R3)
  "Gamepad_FaceButton_Bottom" (A / Cross), "Gamepad_FaceButton_Right" (B / Circle),
  "Gamepad_FaceButton_Left"   (X / Square), "Gamepad_FaceButton_Top"  (Y / Triangle)
  "None" (unbound — controller hold_all is "None" by default so LB + Y never
          conflicts with Stellar Blade's native LB + Y Beta Skill)


=================================================================
Stellar Companions — 纯 Lua 离线版安装与记事本改键说明（中文）
=================================================================

1. 前置环境与手动安装
---------------------
- 必须在游戏目录安装剑星专用 SB-UE4SS 1.3：
  <游戏目录>\\SB\\Binaries\\Win64\\ue4ss
  （旧版 UE4SS 无法加载脚本，进游戏会无反应。）
- 将压缩包内的 StellarCompanions 文件夹解压至：
  <游戏目录>\\SB\\Binaries\\Win64\\ue4ss\\Mods\\StellarCompanions
- 确认同级 Mods\\mods.txt 中包含一行：
  StellarCompanions : 1

2. 用记事本直接修改或解绑快捷键（无需桌面助手）
-----------------------------------------------
直接用记事本打开本目录下的 Runtime\\config.json 修改 "keys" 字段即可，
无需修改 Scripts\\sc_config.lua（后续覆盖更新 Scripts 不会丢失你的个人改键）：

- 将任意功能（gamepad.modifier 除外）改为 "None" 即可关闭该快捷键。
- 不同功能不能共用同一个按键名称。
- 保存 Runtime\\config.json 后，在游戏内按 Ctrl+R（或重启游戏）即可生效。

常用键名示例：
- 键盘："F1".."F12"、"Insert"、"Delete"、"Home"、"End"、"PageUp"、"PageDown"、
  "A".."Z"、"NumPadZero".."NumPadNine"、"None"（解绑）。
- 手柄："Gamepad_LeftShoulder"（LB/L1，默认修饰键）、"Gamepad_RightShoulder"（RB/R1）、
  "Gamepad_LeftTrigger"（LT/L2）、"Gamepad_RightTrigger"（RT/R2）、
  "Gamepad_DPad_Left" / "Up" / "Right" / "Down"（十字键）、
  "Gamepad_LeftThumbstick"（L3）、"Gamepad_RightThumbstick"（R3）、
  "None"（解绑；手柄 hold_all 默认已设为 "None"，避免与原版 LB+Y 贝塔技能冲突）。
"""


def prepare_manual_payload(payload: Path, manual_payload: Path) -> None:
    shutil.copytree(payload, manual_payload)
    write_metadata(manual_payload / "Runtime" / "config.json", default_manual_config())
    (manual_payload / "HOW_TO_CHANGE_KEYS.txt").write_text(MANUAL_KEYS_GUIDE, encoding="utf-8")
    for member in manual_payload.rglob("*"):
        if member.is_file() and member.suffix.lower() not in (".lua", ".json", ".txt"):
            raise ValueError(f"Unexpected non-text file in manual payload: {member}")


def write_stable_alias(source_zip: Path, alias_zip: Path, digest: str) -> None:
    shutil.copy2(source_zip, alias_zip)
    alias_zip.with_name(alias_zip.name + ".sha256").write_text(
        f"{digest}  {alias_zip.name}\n", encoding="ascii"
    )


def https(value: str) -> str:
    parsed = urlparse(value)
    if parsed.scheme != "https" or not parsed.hostname or parsed.username:
        raise argparse.ArgumentTypeError("An absolute HTTPS URL is required")
    return value


def make_archive(path: Path, folder: Path, prefix: str = "", *, runtime_dir: bool = False) -> str:
    with ZipFile(path, "w", ZIP_DEFLATED) as archive:
        for member in sorted(folder.rglob("*")):
            if member.is_file():
                archive.write(member, prefix + member.relative_to(folder).as_posix())
            elif runtime_dir and member.name == "Runtime":
                archive.writestr(prefix + member.relative_to(folder).as_posix() + "/", b"")
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    path.with_name(path.name + ".sha256").write_text(f"{digest}  {path.name}\n", encoding="ascii")
    return digest


def compile_panel(stage: Path, sdk_path: Path) -> None:
    licenses = stage / "licenses"
    licenses.mkdir()
    with ZipFile(sdk_path) as sdk:
        for member in SDK_FILES:
            (stage / Path(member).name).write_bytes(sdk.read(member))
        for member in sdk.namelist():
            if "/" not in member and member.lower().startswith("license"):
                (licenses / ("WebView2-" + member)).write_bytes(sdk.read(member))

    manifest = stage.parent / "app.manifest"
    manifest.write_text(MANIFEST, encoding="utf-8")
    refs = [
        "System.Drawing", "System.Windows.Forms", "System.Web.Extensions", "System.Net.Http",
        "System.IO.Compression",
    ]
    script_files = sorted((ROOT / "desktop").glob("*.cs"))
    exe = stage / (NAME + ".exe")
    subprocess.run([
        str(FRAMEWORK / "csc.exe"), "/nologo", "/target:winexe", "/platform:x64",
        "/optimize+", "/utf8output", "/codepage:65001", f"/out:{exe}",
        f"/win32manifest:{manifest}", f"/win32icon:{stage / 'ui' / 'assets' / 'stellar-blade.ico'}",
        *[f"/r:{ref}.dll" for ref in refs],
        f"/r:{stage / 'Microsoft.Web.WebView2.Core.dll'}",
        f"/r:{stage / 'Microsoft.Web.WebView2.WinForms.dll'}",
        *map(str, script_files),
    ], check=True)
    exe.with_suffix(".exe.config").write_text(CONFIG, encoding="utf-8")


def copy_mod(source: Path, payload: Path, version: str) -> None:
    if not (source / "Scripts" / "main.lua").is_file():
        raise FileNotFoundError("Missing runtime/Scripts/main.lua")
    for member in sorted((source / "Scripts").rglob("*.lua")):
        if member.name in DEV_SCRIPTS:
            continue
        relative = member.relative_to(source)
        if not re.fullmatch(r"Scripts/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.lua", relative.as_posix()):
            raise ValueError(f"Unexpected mod script path: {relative}")
        target = payload / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(member, target)
    main = payload / "Scripts" / "main.lua"
    content, replacements = BUILD_FLAVOR.subn(rb'\g<1>"release"', main.read_bytes())
    if replacements != 1:
        raise ValueError('Expected one BUILD_FLAVOR = "dev" in runtime/Scripts/main.lua.')
    match = BUILD_VERSION.search(content)
    if not match:
        raise ValueError("BUILD_VERSION is missing in runtime/Scripts/main.lua.")
    main.write_bytes(content[:match.start(1)] + version.encode("ascii") + content[match.end(1):])
    (payload / "Runtime").mkdir()
    (payload / "enabled.txt").touch()
    write_metadata(payload / "version.json", {"product": MOD_NAME, "version": version})


def release_version(explicit: str | None) -> str:
    if explicit is not None:
        return explicit
    metadata = ROOT / "version.json"
    if not metadata.is_file():
        raise ValueError("Pass --version x.y.z or add a version.json file with a version field.")
    data = json.loads(metadata.read_text(encoding="utf-8-sig"))
    value = data.get("version") if isinstance(data, dict) else None
    if not isinstance(value, str):
        raise ValueError("version.json must contain a string version.")
    return value


def build(args: argparse.Namespace) -> None:
    version = release_version(args.version)
    version_match = re.fullmatch(r"([0-9]+\.[0-9]+\.[0-9]+)(?:-beta-([1-9][0-9]*))?", version)
    if not version_match or any(
        part != str(int(part)) or int(part) > 2**31 - 1 for part in version_match.group(1).split(".")
    ):
        raise ValueError("Use a numeric x.y.z or x.y.z-beta-N version")
    if not args.sdk.is_file():
        raise FileNotFoundError(f"Pass --sdk pointing to a cached WebView2 SDK .nupkg: {args.sdk}")

    update_desktop = getattr(args, "update_desktop", False)
    output = (args.out or (DESKTOP_RELEASES if update_desktop else ROOT / "dist")).resolve()
    output.mkdir(parents=True, exist_ok=True)
    label = f"{MOD_NAME}-{version}"
    app_folder = output / label
    update_name = f"{label}-mod.zip"
    full_name = f"{label}-win64.zip"
    manual_name = f"{label}-manual.zip"
    stable_full_name = f"{MOD_NAME}-Win64.zip"
    stable_manual_name = f"{MOD_NAME}-Manual.zip"
    archive_names = tuple(item for name in (update_name, manual_name, full_name) for item in (name, name + ".sha256"))
    stable_names = tuple(item for name in (stable_manual_name, stable_full_name) for item in (name, name + ".sha256"))
    update_manifest = f"{label}-update.json"
    artifact_names = archive_names + ((update_manifest,) if args.mod_url else ())
    for name in (label, *artifact_names):
        if (output / name).exists():
            raise FileExistsError(f"{output / name} already exists. Choose a new --out folder or a new version.")

    with tempfile.TemporaryDirectory(prefix="stellar-panel-", dir=output) as build_root:
        work = Path(build_root)
        stage = work / label
        stage.mkdir()
        ui_root = ROOT / "ui"
        ui_sources = [ui_root / relative for relative in UI_FILES]
        ui_sources.extend(sorted((ui_root / "assets" / "portraits").glob("*.webp")))
        for source in ui_sources:
            target = stage / "ui" / source.relative_to(ui_root)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)
        if (ROOT / "LICENSE").is_file():
            shutil.copy2(ROOT / "LICENSE", stage)
        # User-facing documents travel with the package.
        for source, name in ((ROOT / "docs" / "使用说明.md", "使用说明.md"), (ROOT / "CHANGELOG.md", "更新记录.md")):
            if source.is_file():
                shutil.copy2(source, stage / name)
        write_metadata(stage / "version.json", {"product": MOD_NAME, "version": version})
        if args.update_feed:
            (stage / "update-url.txt").write_text(args.update_feed + "\n", encoding="utf-8")
        payload = stage / "mod" / MOD_NAME
        copy_mod(ROOT / "runtime", payload, version)
        compile_panel(stage, args.sdk)

        update_hash = make_archive(work / update_name, payload)
        manual_payload = work / "manual-mod"
        prepare_manual_payload(payload, manual_payload)
        manual_hash = make_archive(work / manual_name, manual_payload, MOD_NAME + "/", runtime_dir=True)
        full_hash = make_archive(work / full_name, stage, label + "/", runtime_dir=True)
        write_stable_alias(work / manual_name, work / stable_manual_name, manual_hash)
        write_stable_alias(work / full_name, work / stable_full_name, full_hash)
        if args.mod_url:
            write_metadata(work / update_manifest, {
                "version": version,
                "url": args.mod_url,
                "sha256": update_hash,
            })
        stage.rename(app_folder)
        for name in artifact_names:
            (work / name).rename(output / name)
        for name in stable_names:
            os.replace(work / name, output / name)

    print(app_folder)
    print(output / full_name)
    print(output / stable_full_name)
    print(output / manual_name)
    print(output / stable_manual_name)
    print(output / update_name)
    shortcut_script = ROOT / "tools" / "Update-DesktopShortcut.ps1"
    if (update_desktop or output == DESKTOP_RELEASES.resolve()) and shortcut_script.is_file():
        subprocess.run([
            str(WINDOWS / "System32/WindowsPowerShell/v1.0/powershell.exe"),
            "-NoProfile", "-NonInteractive", "-File", str(shortcut_script),
            "-PackageDirectory", str(app_folder), "-RestartRunning",
        ], check=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", help="Release version (defaults to the version in version.json)")
    parser.add_argument("--sdk", type=Path, default=DEFAULT_SDK)
    parser.add_argument("--out", type=Path, help="Output directory (defaults to dist, or desktop-releases for local delivery)")
    parser.add_argument("--update-desktop", action="store_true",
                        help="Point the user's desktop shortcut at the completed build and refresh an open assistant")
    parser.add_argument("--update-feed", type=https, help="HTTPS URL of the update manifest")
    parser.add_argument("--mod-url", type=https, help="HTTPS URL of this version's mod ZIP")
    build(parser.parse_args())


if __name__ == "__main__":
    main()

