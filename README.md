# Stellar Companions

**《剑星》(Stellar Blade) PC 版同伴与全单位图鉴 MOD** · **Companion & Full-Roster Codex Mod for Stellar Blade (PC)**

[中文介绍](#中文介绍) · [English Guide](#english-guide) · [Standalone English README](README_EN.md) · [更新记录 / Changelog](CHANGELOG.md)

<table>
  <thead>
    <tr>
      <th width="50%">⬇️ 下载最新版（中文直链）</th>
      <th width="50%">⬇️ Download Latest Release (English)</th>
    </tr>
  </thead>
  <tbody>
    <tr>
      <td>
        <p><strong><a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest/download/StellarCompanions-Win64.zip">📦 下载完整桌面版（推荐 · StellarCompanions-Win64.zip）</a></strong><br>
        含中英双语桌面助手（<code>StellarBladeCompanions.exe</code>）+ 605 单位图鉴 + 游戏内 MOD，支持一键安装、热键录制与在线更新。</p>
        <p><strong><a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest/download/StellarCompanions-Manual.zip">🗂️ 下载纯 Lua 离线脚本包（StellarCompanions-Manual.zip）</a></strong><br>
        100% 纯文本脚本（零 <code>.exe</code> / <code>.dll</code>、零联网），自带 <code>Runtime/config.json</code> 记事本改键配置 · <a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest">查看最新发行页</a></p>
        <p><sub>🔄 已安装旧版桌面助手的用户，可直接在助手「设置 → 模组更新与公告」一键检测并升级或回退版本。</sub></p>
      </td>
      <td>
        <p><strong><a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest/download/StellarCompanions-Win64.zip">📦 Download Full Desktop Package (Recommended · Win64.zip)</a></strong><br>
        Includes <code>StellarBladeCompanions.exe</code> bilingual Desktop Assistant + 605-unit Codex + one-click install &amp; auto-updater.</p>
        <p><strong><a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest/download/StellarCompanions-Manual.zip">🗂️ Download Pure-Lua Offline Archive (Manual.zip)</a></strong><br>
        100% plain-text scripts (zero <code>.exe</code> / <code>.dll</code> binaries, zero network access) with Notepad-ready <code>Runtime/config.json</code> · <a href="https://github.com/LingYi-Liang/StellarBladeCompanions/releases/latest">Latest Release Page</a></p>
        <p><sub>🔄 Already installed? Open <strong>Settings → Mod updates &amp; bulletin</strong> in the assistant to update or roll back in one click.</sub></p>
      </td>
    </tr>
  </tbody>
</table>

> [!IMPORTANT]
> **新手下载防呆提示 / Beginner Download Notice**
> - **请勿点击本页右上角绿色的 `Code -> Download ZIP` 按钮！** 那是未编译的源代码仓库，里面**没有** `StellarBladeCompanions.exe` 桌面程序。请直接点击上方表格中的下载链接（或在右侧 **Releases → Assets** 中下载）。
> - **Do NOT click the green `Code -> Download ZIP` button at the top-right of GitHub!** That downloads uncompiled source code without `StellarBladeCompanions.exe`. Always use the direct links in the table above (or **Releases → Assets**).
> - **前置必装 / Required Loader**：无论选择完整桌面版还是纯 Lua 离线版，游戏目录都必须安装剑星专用 **SB-UE4SS 1.3**（位于 `SB\Binaries\Win64\ue4ss`；旧版 UE4SS 无法加载脚本，会导致进游戏后按键无反应或显示“游戏未连接”）。

![Stellar Companions Desktop Assistant](docs/images/squad.png)

---

## 中文介绍

让**渡鸦、迅驰、红莲**与伊芙在《剑星》的世界里并肩探索、协同作战；或者打开内置的 **605 单位全角色图鉴**，自由召唤友方助战同伴、敌对挑战 Boss 或野生原生单位。配备原生星环风格的 **中 / 英双语桌面助手**，支持一键安装、GitHub 在线检查更新、版本回退、热键录制与实时属性微调。

### 核心亮点

- **三名核心同伴与全形态战斗**：支持渡鸦（人形 / Boss / 兽形）、迅驰（人形 / 感染体）、红莲（Boss，需联动 DLC）。全部形态均配备完整连段、突进招式与原版高欲望 Boss AI 开关。
- **原生寻路跟随与无阻挡穿透**：使用游戏原生导航与跑停动画自然跟随，落后自动加速追赶，停步分列两侧不挡镜头；伊芙与所有友方同伴之间支持顺畅移动穿透，窄门与混战互不卡位。
- **三种战术指令与智能防脱缰**：提供 **主动助战 / 跟随反击 / 只跟随** 及一键 **原地待命**；同伴受击即刻还手，在伊芙周围 26–28 米交战圈内积极连攻，超出范围自动收拢归队，不发呆也不跑丢。
- **全场景无缝衔接**：补给营地休息起身、快速旅行、跨图加载后自动恢复在场小队与友方客串；攀爬、游泳、滑索时原地等待；过场动画自动隐藏。
- **605 单位图鉴与三种召唤身份**：涵盖人物、怪物、Boss 与无人机/宠物款式，支持搜索与分类筛选：
  - **友方助战**：最多 **6 名**图鉴同伴同时在场，各自可独立切换“参战 / 只跟随”或单独解散；
  - **召唤为敌人**：在面前生成原版敌对 AI，随时随地自由对战练刀；
  - **野生原生**：保留原版阵营与行为逻辑（敌对与野生合计最多 **12 名**共存），支持一键清理。
- **外观模组兼容与红莲摘帽开关**：同伴与图鉴单位直接采用游戏内角色资源，外部服装/模型替换模组会自动跟随生效；红莲额外内置 **「摘下斗笠」** 实时开关（默认关闭以保留外部模组原貌，开启后隐藏斗笠与毛领并保留完整长发）与 **「刷新同伴外观」** 按钮。
- **全按键自定义与双语桌面助手**：11 项键盘快捷键与手柄组合键均可自由录制或单独解绑；支持游戏内顶部操作提示浮窗、持续回血、复活倒计时及伤害 / 承伤倍率调节。
- **更新公告与整包多版本回退**：桌面助手内置镜像加速与 GitHub Releases 双通道更新检测，提供中英双语更新公告预览与历史版本一键切换/回退（桌面助手与游戏内模组同步切换至所选版本号，零存档污染）。

### 运行环境

- Windows 10 / 11（64 位），《剑星》Steam 版（构建号 `26123051`）
- **SB-UE4SS 1.3**（安装于 `游戏目录\SB\Binaries\Win64\ue4ss`）
- **Microsoft Edge WebView2 运行时**（Windows 11 系统自带）

### 三步快速安装

1. 点击上方下载 **`StellarCompanions-Win64.zip`** 并解压到任意文件夹。
2. 运行 **`StellarBladeCompanions.exe`**，在 **「设置」** 页确认游戏目录与 `SB-UE4SS 1.3` 状态后点击 **「安装」**。
3. 启动游戏并读档进入场景即可使用（保持桌面助手在后台运行可实时调整参数并显示游戏内提示）。

> **纯 Lua 离线手动安装**：下载 `StellarCompanions-Manual.zip`（纯文本脚本，不含任何 `.exe` / `.dll`），将其中的 `StellarCompanions` 文件夹解压至 `游戏目录\SB\Binaries\Win64\ue4ss\Mods\`，并在同目录 `mods.txt` 中添加一行 `StellarCompanions : 1`。如需修改或解绑快捷键，直接用记事本编辑 `StellarCompanions\Runtime\config.json`（详见包内 `HOW_TO_CHANGE_KEYS.txt` 或 [使用说明](docs/使用说明.md)）。

### 默认快捷键

| 操作 | 键盘默认键 | 手柄默认组合键 |
|---|---|---|
| 召唤 / 解散 渡鸦 | `F6` | 按住 `LB` + `十字键左` |
| 召唤 / 解散 迅驰 | `F7` | 按住 `LB` + `十字键上` |
| 召唤 / 解散 红莲 | `F8` | 按住 `LB` + `十字键右` |
| 全体召回到身边 | `F9` | 按住 `LB` + `十字键下` |
| 全体原地待命 / 继续跟随 | `F10` | 默认未设置（避让原版 `LB + Y` 贝塔技能，可自由绑定） |
| 全体召唤 / 全体解散 / 切换指令 / 切换穿透 / 图鉴重召与清理 | 可在助手「热键」页或 `config.json` 绑定 | 可在助手「热键」页或 `config.json` 绑定 |

### 使用贴士

- 推进主线剧情专属 Boss 演出战前，建议先解散同伴以免干扰过场演出。
- 本 MOD 纯运行于内存与独立配置目录，**不修改任何游戏存档文件**，随时可在助手「设置」页一键卸载。

---

## English Guide

**Stellar Companions** brings **Raven, Tachy, and Scarlet** to your side in *Stellar Blade* (PC) to explore and fight alongside EVE—plus a searchable **605-unit Codex** capable of summoning friendly allies, hostile sparring opponents, or wild world spawns. Managed through a sleek **Chinese / English Desktop Assistant** with one-click installation, verified GitHub auto-updates, rollback backups, hotkey recording, and live combat tuning.

### Key Features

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
- **Release Bulletins & Full-Package Version Rollback**: Connected to mirror-accelerated feeds and [GitHub Releases](https://github.com/LingYi-Liang/StellarBladeCompanions/releases) with SHA-256 verification, bilingual in-app release announcements, and one-click multi-version rollback that switches both the assistant and in-game mod together.

### Requirements

- Windows 10 / 11 (64-bit), *Stellar Blade* on Steam (build `26123051`)
- **SB-UE4SS 1.3** (`<Game Folder>\SB\Binaries\Win64\ue4ss`)
- **Microsoft Edge WebView2 Runtime** (pre-installed on Windows 11)

### Quick Installation

1. Download **`StellarCompanions-Win64.zip`** from the download box at the top of this page and extract it anywhere.
2. Launch **`StellarBladeCompanions.exe`**, verify your game folder and `SB-UE4SS 1.3` status on the **Settings** tab, and click **Install**.
3. Start *Stellar Blade* and load into any save—keep the assistant open if you want live tuning or in-game hotkey notices.

> **Pure-Lua Manual Installation**: Extract `StellarCompanions` from `StellarCompanions-Manual.zip` (100% plain-text scripts, zero `.exe` / `.dll` files) into `<Game Folder>\SB\Binaries\Win64\ue4ss\Mods\` and add `StellarCompanions : 1` to `mods.txt` in that same `Mods` folder. To customize or unbind hotkeys without the desktop app, edit `StellarCompanions\Runtime\config.json` in Notepad (see `HOW_TO_CHANGE_KEYS.txt` inside the archive).

### Default Hotkeys

| Action | Keyboard | Controller |
|---|---|---|
| Summon / Dismiss Raven | `F6` | Hold `LB` + `D-Pad Left` |
| Summon / Dismiss Tachy | `F7` | Hold `LB` + `D-Pad Up` |
| Summon / Dismiss Scarlet | `F8` | Hold `LB` + `D-Pad Right` |
| Recall All to EVE | `F9` | Hold `LB` + `D-Pad Down` |
| Hold Position / Resume Follow | `F10` | Unbound by default (avoids native `LB + Y` Beta Skill; bindable) |
| Summon All / Dismiss All / Cycle Stance / Walk-Through / Codex Repeat & Clear | Bindable on **Hotkeys** tab or `config.json` | Bindable on **Hotkeys** tab or `config.json` |

---

## Build from Source / 从源码构建

Requires Python 3.10+, .NET Framework 4.8 (`csc.exe` included with Windows), `texlua` on `PATH` (for offline Lua unit tests), and the `Microsoft.Web.WebView2` NuGet `.nupkg` archive.

```bash
python tools/run_tests.py                        # Run offline unit tests
python tools/build.py --sdk <WebView2 .nupkg>    # Build release archives into dist/
```

| Folder / 目录 | Contents / 说明 |
|---|---|
| `runtime/Scripts/` | In-game UE4SS Lua runtime / 游戏内 Lua 运行时 |
| `desktop/` | C# WinForms + WebView2 desktop host & GitHub updater / 桌面助手宿主与更新器 |
| `ui/` | Bilingual desktop interface / 中英双语前端界面 |
| `tools/` | Packaging & test runners / 构建与测试脚本 |
| `tests/` | Offline Lua, Python, C#, and UI test suites / 自动化测试套件 |

## Disclaimer / 声明

本项目是玩家制作的非官方开源 MOD，与 SHIFT UP 及 Sony Interactive Entertainment 无关。《剑星》(Stellar Blade) 及其角色、名称与美术素材的相关权利归各自所有者所有。

This is an unofficial fan-made mod and is not affiliated with or endorsed by SHIFT UP or Sony Interactive Entertainment. *Stellar Blade* and all related characters and assets are trademarks and property of their respective owners.
