# Stellar Companions (English Guide)

**Companion & Full-Roster Codex Mod for *Stellar Blade* (PC)** · **[切换至中文介绍](README.md)** · **[Changelog](CHANGELOG.md)**

<table>
  <thead>
    <tr>
      <th width="50%">⬇️ Download Latest · v2.3.3 (English)</th>
      <th width="50%">⬇️ 下载最新版 · v2.3.3（中文）</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td>
        <p><strong><a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest/download/StellarCompanions-2.3.3-win64.zip">📦 Download Full Package (Recommended · Win64.zip)</a></strong><br>
        Includes the bilingual Desktop Assistant + In-Game Mod + User Guide.</p>
        <p><a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest/download/StellarCompanions-2.3.3-manual.zip">🗂️ Download Manual Archive (Manual.zip)</a> · <a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest">Latest Release Page</a></p>
        <p><sub>🔄 Already installed? Open <strong>Settings → Mod updates &amp; bulletin</strong> in the assistant to view release notes, update, or roll back versions.</sub></p>
      </td>
      <td>
        <p><strong><a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest/download/StellarCompanions-2.3.3-win64.zip">📦 下载完整桌面版（推荐 · Win64.zip）</a></strong><br>
        含中英双语桌面助手 + 游戏内 MOD + 使用说明，一键安装与在线更新。</p>
        <p><a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest/download/StellarCompanions-2.3.3-manual.zip">🗂️ 下载纯手动安装包（Manual.zip）</a> · <a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest">查看最新发行页</a></p>
        <p><sub>🔄 已安装旧版的用户可直接在桌面助手「设置 → 模组更新与公告」查看更新内容并一键升级或回退版本。</sub></p>
      </td>
    </tr>
  </tbody>
</table>

![Stellar Companions Desktop Assistant](docs/images/squad.png)

## Overview

**Stellar Companions** brings **Raven, Tachy, and Scarlet** to your side in *Stellar Blade* (PC) to explore and fight alongside EVE—plus a searchable **605-unit Codex** capable of summoning friendly allies, hostile sparring opponents, or wild world spawns. Managed through a native **Chinese / English Desktop Assistant** with one-click installation, verified GitHub auto-updates, rollback backups, hotkey recording, and live combat tuning.

## Key Features

- **Three Signature Companions & All Forms**: Summon Raven (Human / Boss / Beast), Tachy (Human / Infected), and Scarlet (Boss, requires DLC). Every form features full attack combos, gap-closers, and an optional high-aggression Vanilla Boss AI mode.
- **Native Locomotion & Walk-Through Collision**: Companions use *Stellar Blade*'s native pathfinding and run/stop animations, sprint to catch up, step aside when EVE stops so they never block the camera, and let EVE and fellow allies walk cleanly through one another without doorway body-blocking.
- **Tactical Stances & Smart Combat Leashing**: Switch freely between **Assist**, **Retaliate**, **Follow Only**, and **Hold Position**. Companions immediately fight back when hit, press combos within a 26–28m combat radius around EVE, and automatically regroup when pulled too far away.
- **Seamless World & Camp Persistence**: Active squad members and friendly Codex guests automatically stay with you across Supply Camp rests, fast travel, and map transitions, wait patiently while EVE climbs or swims, and hide cleanly during cutscenes.
- **605-Unit Codex (Ally / Enemy / Wild Modes)**: Search and filter 605 characters, Naytibas, Bosses, and variants:
  - **Friendly Ally**: Keep up to **6 concurrent Codex allies** following EVE, each with individual Fight / Follow-only and Dismiss controls;
  - **Hostile Enemy**: Spawn any Boss or monster in front of EVE with full hostile AI for on-demand combat practice;
  - **Wild Native**: Spawn units with their untouched vanilla faction and AI (up to **12 concurrent Enemy / Wild spawns**), with one-click cleanup.
- **Outfit Mod Compatibility & Scarlet Hat Toggle**: Summoned companions automatically inherit external character/outfit replacer mods, include a **Refresh companion appearance** button for dynamic mid-session outfit swaps, and feature a built-in **Hide bamboo hat** live toggle for Scarlet (off by default, preserving full hair when enabled).
- **Full Keyboard & Controller Customization**: Record or clear bindings for all 11 actions (keyboard keys and controller modifier combos), customize regen, revival delay, enemy targeting, and damage/defense multipliers, with optional in-game HUD toast notices.
- **Release Bulletins & Full-Package Version Rollback**: Connected to mirror-accelerated feeds and [GitHub Releases](https://github.com/LingYi-Liang/StellarBladeCompanions/releases) with SHA-256 verification, bilingual in-app release announcements, and one-click multi-version rollback that switches both the assistant and in-game mod together. Does not modify game save files.

## Requirements

- Windows 10 / 11 (64-bit), *Stellar Blade* on Steam (build `26123051`)
- **SB-UE4SS 1.3** (`<Game Folder>\SB\Binaries\Win64\ue4ss`)
- **Microsoft Edge WebView2 Runtime** (pre-installed on Windows 11)

## Quick Installation

1. Download **`StellarCompanions-2.3.3-win64.zip`** from the download box above and extract it anywhere.
2. Launch **`StellarBladeCompanions.exe`**, verify your game folder on the **Settings** tab, and click **Install**.
3. Start *Stellar Blade* and load into any save—keep the assistant open if you want live tuning or in-game hotkey notices.

> **Manual Installation**: Extract `StellarCompanions` from `StellarCompanions-2.3.3-manual.zip` into `<Game Folder>\SB\Binaries\Win64\ue4ss\Mods\` and add `StellarCompanions : 1` to `mods.txt` in that same `Mods` folder.

## Default Hotkeys

| Action | Keyboard | Controller |
|---|---|---|
| Summon / Dismiss Raven | `F6` | Hold `LB` + `D-Pad Left` |
| Summon / Dismiss Tachy | `F7` | Hold `LB` + `D-Pad Up` |
| Summon / Dismiss Scarlet | `F8` | Hold `LB` + `D-Pad Right` |
| Recall All to EVE | `F9` | Hold `LB` + `D-Pad Down` |
| Hold Position / Resume Follow | `F10` | Hold `LB` + `Y` |
| Summon All / Dismiss All / Cycle Stance / Walk-Through / Codex Repeat & Clear | Bindable on the **Hotkeys** tab | Bindable on the **Hotkeys** tab |

## Notes

- Dismiss companions before scripted story Boss encounters to avoid interfering with cinematics.
- Uninstalling from the **Settings** tab cleanly removes the mod without touching your save files.

## Build from Source

```bash
python tools/run_tests.py                                      # Run offline unit tests
python tools/build.py --version 2.3.3 --sdk <WebView2 .nupkg>  # Build release archives into dist/
```

## Disclaimer

This is an unofficial fan-made mod and is not affiliated with or endorsed by SHIFT UP or Sony Interactive Entertainment. *Stellar Blade* and all related characters and assets are trademarks and property of their respective owners.
