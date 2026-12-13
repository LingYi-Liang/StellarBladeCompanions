# 更新记录 / Changelog

## 2.3.7（2026-12-13）

### 中文

- **消除手柄 `LB + Y` 贝塔技能按键冲突**：手柄「全体待命」默认改为**未设置 (`None`)**（键盘仍保留 `F10`，手柄 `LB + 十字键` 四项快捷操作不变），升级或仅配置部分手柄键位时也不会再自动占用 `LB + Y/B/X/A` 等原版贝塔技能组合键；需要手柄待命快捷键的玩家可在「热键」页自由绑定（如 `LB + RT` / `LB + R3`）。
- **纯手动离线包 (`Manual.zip`) 开箱即用记事本改键**：纯文本手动安装包现已预置完整可读的 `Runtime/config.json` 与双语改键说明 `HOW_TO_CHANGE_KEYS.txt`（全程零可执行文件、零联网），纯脚本玩家无需翻改 `Scripts` 代码即可直接用记事本改键或解绑，且升级时保留个人设置。
- **桌面助手新增直观连接与 `SB-UE4SS 1.3` 排查提示**：当未安装模组、缺少前置组件或游戏已运行却尚未连上时，「小队」「图鉴」「设置」页会直接给出简明排查指引，提醒确认游戏目录已安装剑星专用 **SB-UE4SS 1.3**（旧版无法加载）并已在「设置」页点击「安装」。
- **永久固定下载直链与新手防呆指引**：构建产物新增固定命名的 `StellarCompanions-Win64.zip` 与 `StellarCompanions-Manual.zip` 最新包别名，修复文档直链随版本升级失效的问题，并在首页顶部新增醒目双语防呆说明（避免误下 GitHub 源码包）。

### English

- **Eliminated Controller `LB + Y` Beta Skill Conflict**: Controller **Hold all** now defaults to **Unbound (`None`)** (keyboard keeps `F10`, and controller `LB + D-Pad` shortcuts remain unchanged), and partial controller configs no longer auto-assign `LB + Y/B/X/A` Beta Skill chords. You can bind any preferred combo (such as `LB + RT` or `LB + R3`) on the **Hotkeys** tab.
- **Out-of-the-Box Notepad Hotkey Config for `Manual.zip`**: The pure-Lua offline manual archive (100% plain text, zero `.exe`/`.dll` binaries) now includes a ready-to-edit `Runtime/config.json` and bilingual `HOW_TO_CHANGE_KEYS.txt` so pure-Lua users can remap or disable keys in Notepad without editing `Scripts/` files.
- **Plain-Language Connection & `SB-UE4SS 1.3` Guidance**: The **Squad**, **Codex**, and **Settings** tabs now explain clearly why commands are offline—reminding players to use **SB-UE4SS 1.3** for *Stellar Blade* (older UE4SS builds stay offline) and click **Install** on the **Settings** tab.
- **Permanent Release Download Links & Beginner Guide**: Release builds now publish versionless `StellarCompanions-Win64.zip` and `StellarCompanions-Manual.zip` aliases alongside versioned packages so `releases/latest/download/...` links never break, paired with a top-of-page warning against GitHub's `Code -> Download ZIP` source button.

---

## 2.3.6（2026-11-29）

### 中文

- **新增「减弱同伴击退与硬直」开关（默认开启）**：「设置 → 小队偏好」新增「减弱同伴击退与硬直」开关，大幅降低同伴连招把敌人推远的距离与连续打出硬直的频率，便于伊芙贴身输出并让首领正常出招反击；关闭后恢复原版受击反馈（同场存在敌方同名首领时自动暂停全局衰减，确保敌方首领招式不受影响）。
- **手柄键位直选录制与 R2 扳机兼容**：热键录制新增手柄键位直选面板（含 `RT / R2`、`LT / L2` 等双平台标识），支持 PlayStation 手柄直连，并拦截桌面控制器布局将 `R2` 映射为鼠标左键引发的录制自取消与界面位移。
- **彻底修复「同伴不会被攻击」失效**：开启后为同伴同步施加免伤免受击与禁锁定保护，即使经过角色复生或反复切换策略也能稳定生效，敌人挥砍不再挂擦或击倒同伴，也绝不会因受击反击而转火同伴。
- **彻底修复战斗中敌我原地站立不动**：消除中远距离（26–48 米）追击死区，关闭多人围攻时的路径中断误判，扩大大型首领近战起手距离，并解除同伴高频打断造成的敌人出招卡死。
- **修复红莲重生泛粉红光与地图残留黑烟特效**：修复红莲战败倒地后重新归队时偶发全身持续泛粉红光的问题，并在同伴与图鉴角色解散、换装重刷或离场时彻底回收其挂载的浓烟、光环粒子与循环音效，杜绝地图特效残留。
- **全链路防卡顿与桌面端稳定性升级**：将换图时的招式参数还原耗时从数秒压缩至约 `3ms`，优化客串角色载入与桌面助手后台写盘、目录选择与排队同步，全程零卡死、零掉帧。

### English

- **Reduce Companion Knockback & Stagger Toggle (On by Default)**: Added **Reduce companion knockback & stagger** in **Settings → Squad preferences**, preventing companion combos from pushing enemies out of EVE's melee range or stagger-locking Bosses nonstop while preserving full damage (automatically paused during mirror Boss fights so enemy Bosses keep full stock hit impact).
- **Controller Quick-Picker & R2 Hotkey Fix**: Added a controller button quick-picker during hotkey recording (with Xbox / PlayStation labels including `RT / R2` and `LT / L2`), raw PlayStation pad support, and zero-shift click protection when desktop controller layouts map `R2` to left mouse click.
- **Complete "Enemies Ignore Companions" Protection**: Companions in this mode now receive full hit/damage immunity and lock-on suppression that persists reliably across respawns and live mode switches, so enemy swings pass harmlessly through them without triggering retaliation aggro.
- **Eliminated Mid-Combat Standstills**: Closed the 26–48m pursuit dead-zone, disabled false broken-path aborts when multiple companions crowd a target, widened melee opener reach for large Bosses, and removed nonstop stagger-lock interruptions.
- **Scarlet Pink Glow & Lingering Map Smoke Cleanup**: Fixed Scarlet occasionally glowing bright pink permanently after rejoining from a defeat, and explicitly cleaned up body smoke, aura particles, and looping audio when dismissing or reloading Beast Raven and Codex units so nothing lingers on the map.
- **End-to-End Zero-Hitch Hardening**: Cut map-transition impact restoration from seconds down to ~`3ms`, eliminated cold guest load stalls, and moved desktop config writes and folder dialogs off the UI path for smooth, stutter-free play.

---

## 2.3.5（2026-11-28）

### 中文

- **新增「禁用同伴投技」开关（默认开启）**：「设置 → 小队偏好」新增「禁用同伴投技」开关，屏蔽渡鸦、红莲等首领同伴的处决与同步投技动作，彻底解决三人围攻时敌方首领被卡住定身的问题，并补全两人全套无投技高伤连招。
- **首领濒死处决保护**：当首领血量降至处决线（`<= 2.5%`）时，同伴会自动收手让出终结一击，避免在首领挑战（如荒漠潜行者）或主线首领战中因持续连击打断处决准备而导致首领残血锁血不死。
- **手柄「全部召唤」防崩溃与扳机键支持**：修复使用手柄「全部召唤」组合键时触发跨线程资源加载竞争导致游戏崩溃的问题，同时支持手柄左右扳机键（`LT` / `RT`）组合输入。
- **修复「同伴不会被攻击」即时生效**：切换「同伴不会被攻击」后会自动原地重刷已在场同伴并附加不可索敌保护，使敌人即使受击也不会反击锁定同伴；切回默认策略时同步解除。
- **修复战斗中敌我原地站立不动**：交战期间恢复同伴对敌人的实体碰撞（全程保留与伊芙及队友的顺滑穿透），防止冲入敌人身体内部导致双方移动卡死；扩大近战连招判定距离以适配大型首领体型，并修复转阶段后偶发掉回待机的问题。
- **红莲跟随响应与冲刺追赶优化**：提升红莲常速与冲刺追赶速度，使其在伊芙长距离冲刺赶路时稳定跟上不再掉队；单人或双人随行时自动紧凑编队间距，战后或挥刀破箱后转身赶路立即恢复贴身跟随。

### English

- **Disable Companion Grab Attacks Toggle (On by Default)**: Added **Disable companion grab attacks** in **Settings → Squad preferences**, preventing Boss companions (Raven, Scarlet) from using synced grab finishers that freeze enemy Bosses during multi-companion fights while expanding their full grab-free combo repertoire.
- **Boss Finisher Protection**: Companions automatically hold fire once a Boss drops to sliver HP (`<= 2.5%`), preventing continuous combo staggers from breaking finisher transitions and leaving Bosses (such as Desert Stalker in Boss Challenge) unkillable.
- **Controller "Summon All" Crash Fix & Trigger Chords**: Fixed a game crash when pressing the controller **Summon All** hotkey caused by cross-thread asset loading contention, and added analog trigger (`LT` / `RT`) combo support.
- **Live "Enemies Ignore Companions" Enforcement**: Switching **Enemies ignore companions** now reloads active companions in place immediately and applies untargetable protection so enemies never retaliate-lock onto companions.
- **Combat Standstill Fixes**: Restored solid collision against enemies during combat (while keeping full walk-through pass-through with EVE and allies) to prevent capsule-overlap movement locks, widened melee combo reach for large Bosses, and cleared stale battle-off latches after phase transitions.
- **Scarlet Follow & Sprint Catch-Up**: Increased Scarlet's normal and sprint catch-up speeds so she keeps pace with sprinting EVE, compacted squad spacing when fewer companions are active, and resumed close following immediately when moving on after attacks.

---

## 2.3.4（2026-11-28）

### 中文

- **修正红莲「摘下斗笠」槽位**：精准隐藏斗笠本体与帽檐毛领，完整保留红莲的长发、外衣披肩、袖口与长靴；热重载或更新后自动恢复此前被隐藏的外衣部分。
- **全链路防卡顿与性能优化**：消除游戏换图、首次召唤未预载形态与近距池复用时的瞬时扫描开销，错峰刷新多同伴穿透并缓存已审核招式表；桌面助手将进程检测、版本扫描与命令读写全部移出界面线程，图鉴单批加载提升至 36 张，全程零卡顿。
- **战斗索敌与回退稳定性修复**：修复中距离索敌导致同伴战斗模式反复切换与频繁传送的问题；为移速恢复与清理加上重试上限，根除极端情况下的槽位永久忙碌；修复空中刷新外观丢失入队状态，以及回退旧版本后重启助手被自动覆盖的问题。

### English

- **Accurate Scarlet Hat Hiding**: Fixed Scarlet's hat slot mapping so only her bamboo hat and fur trim are hidden while keeping her full hair, coat, sleeves, and boots intact, automatically restoring any previously hidden coat sections.
- **Zero-Hitch Runtime & Assistant Performance**: Eliminated map-transition, first-summon, and close-range pool-reuse scans in game, staggered multi-companion collision refreshes, moved all desktop process/archive/file I/O off the UI thread, and raised Codex batch rendering to 36 cards.
- **Combat Leash & Rollback Reliability**: Fixed mid-range enemy locks causing repeated combat mode switching and warps, bounded cleanup/speed retries so companion slots never stay busy, preserved squad membership when appearance refresh fails mid-air, and prevented auto-sync from overwriting intentional version rollbacks.

---

## 2.3.3（2026-11-28）

### 中文

- **红莲「摘下斗笠」开关**：红莲同伴卡片新增 **「外观」** 栏与 **「摘下斗笠」** 开关（默认关闭）。开启后直接隐藏斗笠与帽檐毛领并完整保留红莲原本的长发造型，在场状态下切换即可即时生效，解散或回收进对象池前自动还原；默认关闭以 100% 保留外部角色模型或去帽替换模组的原始效果。
- **外观模组热刷新**：红莲卡片与 **「设置 → 小队偏好」** 新增 **「刷新同伴外观」** 按钮。外部 `.pak` 角色模型与材质替换模组原本就会自动对召唤同伴生效；若在游戏内中途切换了动态换装模组，点击即可让场上同伴与友方助战角色原地重新载入最新外观，并保留当前形态、战斗指令与待命状态。
- **更新公告与整包多版本回退**：「设置 → 模组更新与公告」新增中英双语更新公告、镜像加速源检测与历史版本列表。无论是升级新版本还是回退至旧版本（如 `2.3.3` ⇄ `2.3.2`），桌面助手与游戏内模组均会同步切换至所选版本号，个人设置与小队状态自动保留；同时支持本机 `x.y.z-beta-N` 内测版构建与累积内测公告预览。

### English

- **Scarlet "Hide Bamboo Hat" Toggle**: Added an **Appearance** card and a **Hide bamboo hat** switch for Scarlet (off by default). Turning it on hides her bamboo hat and fur trim live while keeping her full long hair, and restores cleanly before dismissal. Leaving it off preserves external character or hat-removal replacer mods untouched.
- **Appearance Mod Refresh**: Added **Refresh companion appearance** in Scarlet's card and **Settings → Squad preferences**. External `.pak` model/texture replacer mods already apply automatically to summoned companions; if you switch dynamic outfit mods mid-session, click Refresh to reload active squad members and friendly Codex allies in place while keeping their form, stance, and hold state.
- **Release Bulletins & Full-Package Multi-Version Rollback**: Upgraded **Settings → Mod updates & bulletin** with bilingual announcements, mirror-accelerated release feeds, local beta build support (`x.y.z-beta-N`), and one-click version switching/rollback—both the desktop assistant and the in-game mod switch together to the selected version number while keeping your settings.

---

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
