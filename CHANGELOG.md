# 更新记录 / Changelog

## 2.3.2（2026-11-28）

### 中文

- **全形态同伴参战**：渡鸦（人形 / Boss / 兽形）、迅驰（人形 / 感染体）、红莲（Boss，需联动 DLC）全部支持完整招式连段、突进与原版高欲望 AI 助战；修复高空跳劈与突进招式被误判为跨楼层而打断连招的问题。
- **全单位图鉴与多角色并存**：图鉴扩展至 **605 个单位**（涵盖人物、怪物、Boss、训练假体与无人机/宠物变体），支持三种召唤模式——**友方助战**（最多 6 名共存，可单独切换参战 / 只跟随或解散）、**召唤为敌人**、**野生原生**（最多 12 名共存），并提供一键清理。
- **战斗积极度与智能防脱缰**：新增受击即刻反击与近敌主动交战；战斗活动范围扩展至 26–28 米，超出边界自动快速收拢归队，既不中途发呆，也不会追怪跑丢。
- **丝滑穿透与防卡位**：修复同伴可穿透开关，伊芙与所有友方同伴之间均可顺畅穿过，狭窄通道与围攻时不挡路、不互卡。
- **营地休息与存档恢复**：在补给营地休息起身、快速旅行或换图后自动恢复在场小队与友方图鉴同伴；正常战斗倒下则按设置的复活开关与倒计时处理。
- **全操作自定义热键**：支持全部 11 项键盘热键与手柄组合键录制（含全体召唤、全体解散、切换战斗指令、切换同伴穿透、再次召唤图鉴角色、清理召唤物），任意键位均可单独清除。
- **性能与自动更新优化**：缓存原生行为树与数据表引用，消除召唤时的帧尖峰；优化状态同步写盘与高帧率轮询开销；桌面助手支持连接官方 GitHub Releases 一键检查更新与回退，更新助手包后打开即可自动同步新版 MOD。

### English

- **Full Combat Across All Forms**: Raven (Human / Boss / Beast), Tachy (Human / Infected), and Scarlet (Boss, DLC) all feature full combo chains, gap-closers, and optional high-aggression vanilla Boss AI, with seamless aerial combo handling across elevation changes.
- **Expanded 605-Unit Codex & Multi-Summon**: Browse and search **605 units** across characters, Naytibas, Bosses, and companions. Summon up to **6 concurrent friendly guests** (each with independent Fight / Follow-only & Dismiss controls) plus up to **12 Enemy or Wild spawns**, with one-click cleanup.
- **Responsive Retaliation & Smart Leashing**: Companions immediately retaliate when struck and stay aggressive within a 26–28m combat arena around EVE before cleanly regrouping—no mid-combo stalling and no wandering off across the map.
- **True Walk-Through Collision**: Restored reliable pass-through between EVE and all friendly companions so allies never block doorways, cameras, or lunges.
- **Supply Camp & Map Persistence**: Resting at Supply Camps, fast traveling, or changing maps automatically restores active squad members and friendly Codex guests, while combat defeats respect your revival settings.
- **11 Customizable Keyboard & Controller Hotkeys**: Rebind or clear any shortcut—including Summon All, Dismiss All, Cycle Stance, Toggle Walk-Through, Repeat Last Codex Summon, and Clear Codex Summons.
- **Zero-Hitch Performance & GitHub Auto-Updates**: Cached behavior trees and data tables eliminate summon hitches, throttled disk sync keeps frametimes flat at high refresh rates, and the desktop assistant checks GitHub Releases for verified one-click updates and rollbacks.

---

## 2.2.0（2026-11-27）

- **性能与稳定性**：优化文件同步与菜单态检测，消除周期性扫描开销；召唤超时自动清理迟到单位，存档读写异常不再阻塞后续指令。
- **桌面助手**：支持在助手开启状态下直接安装、在线检查更新、回退与卸载 MOD，保留用户配置与回退备份；支持离线修改生存与数值设置，异常退出自动恢复界面。

## 2.1.0（2026-11-27）

- 全新重写的 2.x 架构：采用《剑星》原生寻路与跑停动画管线，提供三种战斗姿态、原地待命、角色图鉴、持续回血与伤害倍率调节，以及中英双语星环 HUD 桌面助手与游戏内提示浮窗。
