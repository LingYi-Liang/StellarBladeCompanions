# Stellar Companions

《剑星》(Stellar Blade) PC 版同伴 MOD。召唤渡鸦、迅驰、红莲，和伊芙一起探索、一起战斗；也可以从图鉴里挑一个角色作为客串同伴。

![桌面助手的小队页](docs/images/squad.png)

## 功能

- **三名同伴**：渡鸦、迅驰、红莲（需 DLC）。另有感染体迅驰、兽形渡鸦两个实验形态。
- **自然跟随**：用游戏原生的寻路和跑停动作跟着伊芙；掉队时加速追赶，停下后站到两侧不挡镜头，默认可以从同伴身上穿过。快速旅行、换图后自动跟上；伊芙游泳、攀爬、下落时原地等待，过场动画中自动隐藏。
- **一起战斗**：主动助战、跟随反击、只跟随三种指令。迅驰打出轻重攻击连段，渡鸦、红莲使用各自的招式组合和突进。同伴不会攻击伊芙，不追远处或其他楼层的敌人，被拖远时会自动脱战回到伊芙身边。
- **原地待命**：一键让全队原地等待，再按一次继续跟随。
- **图鉴与客串同伴**：收录 143 个角色、555 个款式，支持搜索和分类筛选，任选一个召唤为客串同伴。怪物和 Boss 客串可以用自己的 AI 参战（实验功能）。
- **生存与数值**：持续回血，伤害与承伤倍率可调。
- **桌面助手**：小队、图鉴、热键、设置四个页面；热键录制；游戏内操作提示；一键安装、更新、回退和卸载；中文 / English 界面。
- **轻量**：游戏线程上每次巡检平均约 0.3 ms，不做全局对象扫描。

## 运行环境

- Windows 10 / 11，《剑星》Steam 版（构建号 26123051）
- SB-UE4SS 1.3
- Microsoft Edge WebView2 运行时（Windows 11 自带）

## 安装

1. 在 [Releases](../../releases) 下载 `StellarCompanions-<版本>-win64.zip` 并解压到任意文件夹。
2. 运行 `StellarBladeCompanions.exe`，在“设置”页确认游戏目录，点“安装”。
3. 启动游戏、读档进入地图即可使用。

手动安装：下载 `StellarCompanions-<版本>-mod.zip`，把其中的 `StellarCompanions` 文件夹放进 `游戏目录\SB\Binaries\Win64\ue4ss\Mods\`，再在同目录的 `mods.txt` 里加一行 `StellarCompanions : 1`。

完整说明见 [使用说明](docs/使用说明.md)，版本变化见 [更新记录](CHANGELOG.md)。

## 默认快捷键

| 操作 | 键盘 | 手柄 |
|---|---|---|
| 召唤 / 解散 渡鸦 | F6 | 按住 LB + 十字键左 |
| 召唤 / 解散 迅驰 | F7 | 按住 LB + 十字键上 |
| 召唤 / 解散 红莲 | F8 | 按住 LB + 十字键右 |
| 全体召回到身边 | F9 | 按住 LB + 十字键下 |
| 全体原地待命 / 继续跟随 | F10 | 按住 LB + Y |

热键在游戏里直接生效，也可以在助手的“热键”页修改。

## 已知限制

- 游戏的怪物 AI 只以伊芙为目标，因此同伴不会受到攻击，头顶也没有血条。
- 剧情 Boss 战建议先解散同伴。
- 敌人位于狭窄或高低差较大的地方时，体型较大的同伴有时不会上前。
- 客串参战是实验功能；飞行或爬墙的角色作为客串时可能频繁传送。

## 从源码构建

需要 Python 3.10+、Windows 自带的 .NET Framework 4.8 编译器、PATH 中的 `texlua`（运行离线测试），以及 Microsoft.Web.WebView2 的 NuGet 包（`.nupkg`）。

```
python tools/run_tests.py                                     # 离线测试
python tools/build.py --version 2.2.0 --sdk <WebView2 .nupkg>   # 打包到 dist/
python tools/dev_deploy.py                                    # 把开发版部署到游戏（自动查找 Steam 中的游戏目录）
```

| 目录 | 内容 |
|---|---|
| `runtime/Scripts/` | 游戏内运行时（UE4SS Lua） |
| `desktop/` | 桌面助手宿主（C# WinForms + WebView2） |
| `ui/` | 助手界面 |
| `tools/` | 构建、部署和测试工具 |
| `tests/` | 离线测试 |

## 声明

本项目是玩家制作的非官方 MOD，与 SHIFT UP 及 Sony Interactive Entertainment 无关。《剑星》(Stellar Blade) 及其角色、美术素材的权利归各自所有者。

---

## English

Stellar Companions is a companion mod for Stellar Blade on PC. Summon Raven, Tachy and Scarlet to follow EVE and fight alongside her, or pick any of 143 characters from the Codex as a guest companion. Companions use the game's own pathfinding and run/stop animations, and the mod adds three combat stances, a stay/follow command, healing and damage settings, and a bilingual desktop assistant for installing the mod, rebinding hotkeys and tuning each companion.

Requirements: Stellar Blade on Steam (build 26123051), SB-UE4SS 1.3, Microsoft Edge WebView2. Download the latest package from [Releases](../../releases), run `StellarBladeCompanions.exe` and click "Install" on the Settings page.

This is an unofficial fan-made mod, not affiliated with SHIFT UP or Sony Interactive Entertainment.
