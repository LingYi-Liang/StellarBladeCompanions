// Structured bilingual release bulletins and version history (newest first).
window.SCChangelog = [
  {
    version: "2.3.7",
    date: "2026-12-13T12:55:00+08:00",
    canSwitch: true,
    notes: {
      zh: [
        "手柄 LB+Y 贝塔技能冲突修复、纯手动包开箱记事本改键、连接排查提示与永久下载直链",
        "新增内容",
        "纯手动安装包（Manual.zip）内置完整可读的 Runtime/config.json 与中英双语改键说明 HOW_TO_CHANGE_KEYS.txt（全程纯文本零可执行文件），不用打开桌面助手也能用记事本直接改键或解绑。",
        "「小队」「图鉴」「设置」页新增简明连接排查提示：游戏运行中尚未连上或召唤灰置时，直观提示确认安装剑星专用 SB-UE4SS 1.3 并在「设置」页点击「安装」。",
        "发布构建新增固定命名的 StellarCompanions-Win64.zip 与 StellarCompanions-Manual.zip 最新直链包，并补充首页防误下源码提示。",
        "体验调整",
        "手柄「全体待命」默认改为未设置（键盘仍为 F10，手柄 LB + 十字键保持不变），彻底消除与《剑星》原版 LB + Y 贝塔技能的按键冲突；升级或局部配置时也不会再自动占用 LB + Y/B/X/A 技能键。"
      ],
      en: [
        "Controller LB+Y Beta Skill conflict fix, Notepad-ready Manual.zip config, connection troubleshooting hints, and permanent download links",
        "What's new",
        "Pure-Lua Manual.zip archives now ship with a pre-formatted Runtime/config.json and bilingual HOW_TO_CHANGE_KEYS.txt (100% plain text, zero binaries) for easy Notepad hotkey editing.",
        "Added clear connection guidance across Squad, Codex, and Settings reminding players to install SB-UE4SS 1.3 (older builds stay offline) and click Install in Settings when commands are unavailable.",
        "Added stable versionless StellarCompanions-Win64.zip and StellarCompanions-Manual.zip release assets with permanent download links and a beginner source-ZIP warning.",
        "Adjustments",
        "Controller Hold all is now Unbound by default (keyboard keeps F10; controller LB + D-Pad shortcuts remain unchanged), eliminating the native LB + Y Beta Skill conflict without auto-assigning LB + face-button combos."
      ]
    }
  },
  {
    version: "2.3.6",
    date: "2026-11-29T12:42:00+08:00",
    canSwitch: true,
    notes: {
      zh: [
        "同伴免受击与防发呆彻底修复、击退硬直衰减开关、红莲去粉光与地图零特效残留及 R2 热键绑定",
        "新增内容",
        "「设置 → 小队偏好」新增「减弱同伴击退与硬直」开关（默认开启）：大幅降低同伴连招把敌人推远的距离与连续打出硬直的频率，便于伊芙贴身输出并让首领正常出招反击；同场存在敌方同名首领时自动暂停覆盖。",
        "热键录制新增手柄键位直选面板（含 RT / R2、LT / L2 等双平台标识），支持 PlayStation 手柄直连，录制开启时键位零位移。",
        "体验调整",
        "全链路防卡顿加固：换图还原耗时压至约 3 毫秒，客串助战载入零额外扫描，桌面助手配置保存与额外客串列表刷新全程顺滑不吞点击。",
        "问题修复",
        "彻底修复「同伴不会被攻击」阵营策略失效的问题：开启后同步施加免伤免受击与禁锁定保护，复生或反复切换均稳定生效，敌人挥砍不再挂擦或转火同伴。",
        "彻底修复战斗中同伴与敌人偶发原地站立不动的问题：消除 26–48 米追击死区，关闭围攻路径中断误判，扩大大型首领近战起手距离并解除连续打断卡死。",
        "修复红莲战败重归后偶发全身持续泛粉红光的问题，并彻底清理兽形渡鸦及各类图鉴角色解散或重刷后残留在地面上的黑烟、光效与音效。",
        "修复热键菜单无法绑定手柄 R2 键（桌面布局映射左键自取消）及重载设置后扳机键失效的问题。"
      ],
      en: [
        "Complete untargetable immunity, combat standstill fixes, knockback & stagger toggle, Scarlet glow & map FX cleanup, and R2 hotkey support",
        "What's new",
        "Added Reduce companion knockback & stagger in Settings → Squad preferences (on by default): keeps companion combos from pushing enemies out of EVE's melee range or stagger-locking Bosses nonstop, automatically pausing during mirror Boss fights.",
        "Added a controller button quick-picker in Hotkeys (including RT / R2 and LT / L2 labels) with raw PlayStation pad support and zero layout shift while recording.",
        "Adjustments",
        "End-to-end anti-hitch hardening: cut map-transition restoration down to ~3 ms, removed extra guest load scans, and kept desktop config saves and multi-guest controls responsive without dropped clicks.",
        "Fixes",
        "Fixed Enemies ignore companions still allowing enemy hits or aggro: companions now receive persistent hit/damage immunity and lock-on suppression across respawns and live mode switches.",
        "Fixed companions and enemies standing still during combat by closing the 26–48m pursuit dead-zone, disabling false broken-path aborts in multi-ally melee, widening large-Boss reach, and removing nonstop stagger-locks.",
        "Fixed Scarlet occasionally glowing bright pink permanently after rejoining from a defeat, and eliminated lingering smoke, aura particles, and looping audio left on the map after dismissing Beast Raven or Codex units.",
        "Fixed being unable to bind R2 in the Hotkeys menu when desktop controller layouts map R2 to left-click, and preserved trigger polling across live config reloads."
      ]
    }
  },
  {
    version: "2.3.5",
    date: "2026-11-28T20:58:00+08:00",
    canSwitch: true,
    notes: {
      zh: [
        "首领防投技与残血处决保护、手柄全部召唤防崩溃、阵营即时生效及红莲跟随优化",
        "新增内容",
        "「设置 → 小队偏好」新增「禁用同伴投技」开关（默认开启）：屏蔽渡鸦、红莲等首领同伴的处决与投技动作，彻底解决三人围攻时敌方首领被卡住定身的问题，同时补全两人全套无投技高伤连招。",
        "体验调整",
        "提升红莲常速与冲刺追赶速度，使其在伊芙长距离冲刺赶路时稳定跟上不再掉队；单人或双人随行时自动紧凑编队间距，缩短红莲起步等待距离。",
        "问题修复",
        "修复使用手柄「全部召唤」组合键时引发游戏崩溃的问题，同时兼容手柄扳机键（LT / RT）组合输入。",
        "修复首领挑战（如荒漠潜行者）中首领濒死阶段被同伴连击打断处决准备、导致残血锁血不死的问题：首领血量降至处决线（≤ 2.5%）时同伴会自动收手让出终结一击。",
        "修复「同伴不会被攻击」阵营策略未生效的问题：切换该选项后会自动原地重刷已在场同伴并附加不可索敌保护，彻底避免同伴攻击敌人后被反击锁定。",
        "修复战斗中敌人与同伴偶发原地站立不动的问题：交战期间恢复同伴对敌人的实体碰撞（保留与伊芙及队友穿透）防止重叠卡死移动，扩大对大型首领的近战判定半径，并清理阶段演出后的待机锁。",
        "修复红莲在无近敌时滞留警戒慢走的问题，战后或破箱后转身赶路立即恢复贴身跟随。"
      ],
      en: [
        "Boss grab & finisher protection, controller Summon All crash fix, live untargetable sync, and Scarlet follow tuning",
        "What's new",
        "Added Disable companion grab attacks in Settings → Squad preferences (on by default): prevents Boss companions from using synced grab finishers that freeze enemy Bosses while expanding their full grab-free combo repertoire.",
        "Adjustments",
        "Increased Scarlet's normal and sprint catch-up speeds so she keeps pace with sprinting EVE without falling behind, and dynamically compacted squad spacing when fewer companions are active.",
        "Fixes",
        "Fixed a game crash when using the controller Summon All hotkey, and added analog trigger (LT / RT) combo support.",
        "Fixed Bosses (such as Desert Stalker in Boss Challenge) becoming unkillable at sliver HP when companions interrupted their finisher transition; companions now hold fire once a Boss drops to <= 2.5% HP.",
        "Fixed Enemies ignore companions not taking effect: switching this option now reloads active companions in place immediately and applies untargetable protection so enemies never retaliate-lock onto companions.",
        "Fixed enemies and companions occasionally standing still in combat: restored solid collision against enemies during fights (while keeping EVE/ally pass-through), widened melee combo reach for large Bosses, and cleared stale battle-off latches after phase transitions.",
        "Fixed Scarlet staying in combat alert when no nearby enemies are engaged and resumed close following immediately when running on after attacks."
      ]
    }
  },
  {
    version: "2.3.4",
    date: "2026-11-28T06:40:00+08:00",
    canSwitch: true,
    notes: {
      zh: [
        "红莲精准摘帽、外观模组热刷新与全链路流畅度升级",
        "新增内容",
        "红莲卡片新增「外观」栏与「摘下斗笠」开关（默认关闭）：精准隐藏斗笠与帽檐毛领，完整保留长发、披肩、袖口与长靴，在场时切换即时生效；默认关闭以完全保留外部外观替换模组原貌。",
        "红莲卡片与「设置 → 小队偏好」新增「刷新同伴外观」按钮：游戏途中切换动态换装模组后可一键原地重刷场上同伴与友方助战角色外观，保留当前形态、指令与待命状态。",
        "「设置 → 模组更新与公告」支持双语更新公告、镜像加速检测与一键整包升级/历史版本回退，切换后桌面助手与游戏内模组同步变为所选版本号并保留个人设置。",
        "体验调整",
        "大幅降低换图、首次召唤及多同伴随行时的瞬时开销；桌面助手改为后台检测进程与缓存列表，界面操作全程零卡顿；图鉴单批加载提升至 36 张。",
        "问题修复",
        "修正 2.3.3 开启红莲「摘下斗笠」时误隐藏披肩与长靴的问题，载入后自动恢复此前被隐藏的外衣部分。",
        "修复中距离索敌导致同伴战斗模式反复切换与频繁传送的问题；修复极端情况下同伴槽位持续忙碌、空中刷新外观掉队及回退旧版本后被自动覆盖的问题。"
      ],
      en: [
        "Scarlet bamboo hat toggle, outfit refresh, and zero-hitch stability",
        "What's new",
        "Added an Appearance card and Hide bamboo hat switch for Scarlet (off by default): cleanly hides her bamboo hat and fur trim while keeping her long hair, coat, sleeves, and boots intact, updating live while she is present.",
        "Added Refresh companion appearance in Scarlet's card and Settings → Squad preferences to reload active companions and friendly Codex allies in place after switching dynamic outfit mods.",
        "Settings → Mod updates & bulletin supports bilingual release notes, mirror-accelerated downloads, and full-package version switching/rollback that updates both the assistant and the in-game mod together.",
        "Adjustments",
        "Eliminated map-transition, first-summon, and multi-companion frame hitches, moved assistant process/archive checks off the UI thread, and expanded Codex batch rendering to 36 cards.",
        "Fixes",
        "Fixed Scarlet's hat toggle in 2.3.3 hiding her coat and boots instead of her bamboo hat, automatically restoring any previously hidden coat sections.",
        "Fixed mid-range enemy locks causing repeated combat mode switching and warps, bounded cleanup/speed retries so slots never stay busy, preserved squad membership if appearance refresh fails, and prevented auto-sync from overwriting rollbacks."
      ]
    }
  },
  {
    version: "2.3.3",
    date: "2026-11-28T04:40:00+08:00",
    canSwitch: true,
    notes: {
      zh: [
        "红莲摘帽开关、外观模组热刷新与整包版本回退",
        "新增内容",
        "红莲卡片新增「外观」栏与「摘下斗笠」开关（默认关闭）。开启后隐藏红莲的斗笠与帽檐毛领并保留完整长发，在场状态下切换开关即可即时生效，离队或回收时自动还原；默认关闭以完全保留外部角色替换模组的原始效果。",
        "红莲卡片与「设置 → 小队偏好」新增「刷新同伴外观」按钮。外部角色模型或材质替换模组原本就会自动跟随生效；若在游戏内中途切换了动态换装模组，点一下即可让场上同伴与友方助战角色重新载入最新外观，并保留当前形态、指令与待命状态。",
        "「设置 → 模组更新与公告」新增完整更新公告与多版本回退记录。可直接查看当前版本与待安装新版本的中英双语公告，并支持一键升级或切回已发布的历史版本（升级或回退后桌面助手与游戏内模组同步切换至对应版本号，个人设置与小队状态自动保留）。",
        "支持本机内测版本号（如 x.y.z-beta-N）与累积内测公告显示，方便在正式发布前先行验证新功能。",
        "体验调整",
        "顶部状态栏新增当前助手版本号与通道标识；在线检查与历史版本下载同时接入镜像加速源与 GitHub 官方源，全部经 SHA-256 校验后自动替换。",
        "问题修复",
        "修正此前在线更新仅替换游戏内脚本、未同步升级桌面助手界面与版本号的问题。",
        "本版已通过全部自动回归、界面交互与安装包校验；红莲摘下斗笠后的游戏内实际画面细节欢迎实机反馈。"
      ],
      en: [
        "Scarlet hat toggle, appearance mod refresh, and full-version rollback",
        "What's new",
        "Added an Appearance card and a Hide bamboo hat switch for Scarlet (off by default). Turning it on hides her hat and fur trim while keeping her full long hair, updates live while she is present, and restores cleanly on dismissal. Leaving it off preserves external model-replacer mods untouched.",
        "Added Refresh companion appearance in Scarlet's card and Settings → Squad preferences. External character replacement mods already apply automatically; if you switch dynamic outfit mods mid-session, click Refresh to reload active companions and friendly Codex allies in place while preserving their form, stance, and hold state.",
        "Upgraded Settings → Mod updates & bulletin with bilingual release announcements and multi-version rollback. View full release notes before updating and switch forward or roll back to previous releases—both the desktop assistant and the in-game mod switch to the selected version number while keeping your settings.",
        "Added local beta version support (x.y.z-beta-N) and cumulative beta preview bulletins for pre-release testing.",
        "Adjustments",
        "The top bar now shows the active assistant version and release channel, and online updates check both mirror acceleration lines and GitHub Releases with SHA-256 verification.",
        "Fixes",
        "Fixed online updates previously replacing only the in-game script files without updating the desktop assistant UI and version number.",
        "Automated regressions, UI checks, and package verification passed; live in-game visual feedback on Scarlet's hat toggle is welcome."
      ]
    }
  },
  {
    version: "2.3.2",
    date: "2026-11-28T03:00:00+08:00",
    canSwitch: true,
    notes: {
      zh: [
        "全形态高机动连段、605 单位图鉴与多同伴并存",
        "新增内容",
        "渡鸦（人形 / 兽形）、迅驰（人形 / 感染形态）与红莲（需联动 DLC）全部支持完整近战连段、突进招式与「原版高攻 AI」开关。",
        "图鉴扩展至 605 个单位（人物、怪物、Boss 与无人机变体），支持最多 6 名友方助战同伴并存（可单独切换参战 / 只跟随或解散）及最多 12 名敌方或野生单位同场。",
        "热键页支持全部 11 项键盘快捷键与手柄组合键录制，任意快捷键均可单独清除。",
        "体验调整",
        "优化受击即刻反击与 26–28 米战斗活动边界，超出范围自动收拢归队；优化召唤准备流程，消除召唤瞬间卡顿。",
        "问题修复",
        "修复高空跳劈招式被误判跨楼层而中断连段的问题；修复同伴穿透开关与补给营地休息后的自动恢复逻辑。"
      ],
      en: [
        "Full-form Boss movesets, 605-unit Codex, and multi-companion support",
        "What's new",
        "Raven (Human / Beast), Tachy (Human / Infected), and Scarlet (NIKKE DLC) support full melee combo chains, gap-closers, and a Vanilla Boss AI toggle.",
        "Expanded the Codex to 605 units with up to 6 concurrent friendly guests (each with Fight / Follow-only and Dismiss controls) and up to 12 Enemy or Wild spawns.",
        "Added recording and per-action unbinding across all 11 keyboard shortcuts and controller button combos.",
        "Adjustments",
        "Improved hit retaliation and 26–28 m combat leashing, and streamlined summon preparation to eliminate summon hitches.",
        "Fixes",
        "Fixed aerial leap attacks being interrupted by floor-height checks, restored reliable walk-through collision between EVE and all allies, and preserved squads across Supply Camp rests."
      ]
    }
  },
  {
    version: "2.2.0",
    date: "2026-11-27T18:00:00+08:00",
    canSwitch: false,
    notes: {
      zh: [
        "桌面助手安装管理与文件同步优化",
        "新增内容",
        "桌面助手支持直接安装、卸载、检查更新与本地备份回退，切换操作自动保留个人设置与上次小队。",
        "问题修复",
        "优化状态文件写入频率与菜单态判断，召唤超时自动回收迟到单位。"
      ],
      en: [
        "Desktop mod management and file sync optimizations",
        "What's new",
        "Added one-click install, uninstall, update check, and local backup rollback in Settings while preserving user preferences.",
        "Fixes",
        "Reduced status file writes, improved menu detection, and cleaned up late-arriving summons after a timeout."
      ]
    }
  }
];
