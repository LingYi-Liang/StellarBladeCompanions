// Cumulative preview bulletins for local x.y.z-beta-N builds before promotion to stable.
window.SCPreviewNotes = {
  "2.3.6": {
    base: "2.3.5",
    title: {
      zh: "同伴受击免疫与防发呆修复、击退与硬直强度衰减、红莲重生去粉光及 R2 热键绑定",
      en: "Untargetable squad immunity, combat stall elimination, knockback & stagger reduction, Scarlet glow cleanup, and R2 hotkey binding"
    },
    added: [
      [
        {
          since: 1,
          zh: "设置页新增「减弱同伴击退与硬直」开关（默认开启）：大幅降低同伴连招把敌人推远的距离与连续打出硬直的频率，便于伊芙贴身输出并让首领正常出招反击；关闭后恢复原版受击反馈（同场存在敌方同名首领时自动暂停对改招的全局覆盖，避免影响敌方首领招式）。",
          en: "Added a Reduce companion knockback & stagger toggle in Settings (on by default), preventing companion combos from pushing enemies out of EVE's melee range or stagger-locking Bosses nonstop while preserving full damage and hit effects."
        }
      ],
      [
        {
          since: 1,
          zh: "热键录制支持手柄键位直选面板（含 RT / R2、LT / L2 等双平台标识），并兼容 PlayStation 手柄直连及桌面控制器映射环境。",
          en: "Added an inline controller button quick-picker during hotkey recording (with Xbox / PlayStation labels including RT / R2 and LT / L2) alongside raw PlayStation pad support."
        }
      ]
    ],
    adjustments: [
      [
        {
          since: 2,
          zh: "全链路防卡顿与对象池兼容加固：消除换图还原时的集中查表尖峰、角色复用后阵营免疫漏施、大型首领贴身距离差，以及桌面端配置写入与手柄录制的界面抖动。",
          en: "End-to-end anti-hitch and object-pool hardening: eliminated map-transition table-restore spikes, preserved targeting immunity across recycled pooled pawns, widened melee opener reach for large Boss capsules, and prevented UI layout shifts or stalls during controller hotkey recording and config saves."
        }
      ]
    ],
    fixes: [
      [
        {
          since: 1,
          zh: "彻底修复「同伴不会被攻击」阵营策略失效的问题：开启后为同伴同步施加免伤免受击与禁锁定保护，敌人挥砍不再挂擦或击倒同伴，也绝不会因受击反击而转火同伴。",
          en: "Fixed Enemies ignore companions still allowing enemy hits or aggro: companions in this mode now receive full hit/damage immunity and lock-on suppression so enemy swings pass harmlessly through them without triggering retaliation aggro."
        }
      ],
      [
        {
          since: 1,
          zh: "彻底修复战斗中同伴与敌人偶发原地站立不动的问题：消除中远距离（26–48 米）追击死区，关闭多人围攻时的路径中断误判，并解除同伴高频打断造成的敌人出招卡死。",
          en: "Fixed companions and enemies standing still during combat by eliminating the 26–48m chase dead-zone, disabling false broken-path aborts when multiple companions crowd a target, and removing nonstop stagger-lock interruptions."
        }
      ],
      [
        {
          since: 1,
          zh: "修复红莲战败倒地后重新归队时偶发全身持续泛粉红光的问题，并彻底解决兽形渡鸦及各类图鉴角色在解散、换装重刷或离场消失后在地面残留黑烟、粒子光效与循环音效的问题。",
          en: "Fixed Scarlet occasionally glowing bright pink permanently after rejoining from a defeat, and eliminated lingering smoke, aura particles, and looping audio left on the map after dismissing or reloading Beast Raven and Codex units."
        }
      ],
      [
        {
          since: 1,
          zh: "修复热键菜单无法绑定手柄 R2 键的问题：拦截桌面端将 R2 映射为鼠标左键引发的录制自取消，并修复重载设置后扳机键模拟轴失效的问题。",
          en: "Fixed being unable to bind R2 in the Hotkeys menu when desktop controller layouts map R2 to left-click, and preserved analog trigger polling across live config reloads."
        }
      ]
    ]
  },
  "2.3.5": {
    base: "2.3.4",
    title: {
      zh: "Boss 战防投技与残血处决保护、手柄全部召唤防崩溃及红莲跟随优化",
      en: "Boss grab & finisher protection, controller Summon All crash fix, and Scarlet follow improvements"
    },
    added: [
      [
        {
          since: 2,
          zh: "设置页新增「禁用同伴投技」开关（默认开启）：屏蔽渡鸦、红莲等 Boss 同伴的处决与投技动作，彻底解决三人围攻时敌方 Boss 被卡住定身的问题，同时补全两人全套无投技高伤连招。",
          en: "Added a Disable companion grab attacks toggle in Settings (on by default), preventing Boss companions' grab finishers from freezing enemy Bosses while expanding their full grab-free combo repertoire."
        }
      ]
    ],
    adjustments: [
      [
        {
          since: 1,
          zh: "提升红莲常速与冲刺追赶速度，使其在伊芙长距离冲刺赶路时能够稳定跟上而不再掉队传送；单人或双人随行时自动紧凑编队间距，缩短红莲起步等待距离。",
          en: "Increased Scarlet's normal and sprint catch-up speeds so she keeps pace with sprinting EVE without falling behind, and dynamically compacted squad spacing when fewer companions are active so solo Scarlet starts moving sooner."
        }
      ]
    ],
    fixes: [
      [
        {
          since: 4,
          zh: "修复「同伴不会被攻击」阵营策略未生效的问题：切换该选项后会自动重刷已在场同伴以立即切换阵营，并附加原生不可索敌保护，彻底避免同伴攻击敌人后被反击锁定。",
          en: "Fixed Enemies ignore companions not taking effect: switching this option now reloads active companions in place immediately and applies native untargetable protection so enemies never retaliate-lock onto companions."
        }
      ],
      [
        {
          since: 4,
          zh: "修复战斗中敌人与同伴偶发原地站立不动的问题：交战期间恢复同伴对敌人的实体碰撞（仅保留与伊芙及队友的穿透）防止胶囊体重叠卡死敌人移动，扩大近战连招判定半径适配大型首领体型，并修复阶段演出后反击姿态偶发掉回待机的状态锁。",
          en: "Fixed enemies and companions occasionally standing still in combat: restored solid collision against enemies during fights (while keeping EVE/ally pass-through) to prevent capsule-overlap movement locks, widened melee combo reach for large Bosses, and cleared stale battle-off latches after phase transitions."
        }
      ],
      [
        {
          since: 3,
          zh: "修复手柄「全部召唤」组合键触发异步资源加载竞争导致游戏崩溃的问题，同时兼容手柄扳机键（LT / RT）组合输入。",
          en: "Fixed a game crash when using the controller Summon All hotkey caused by cross-thread asset loading contention, and added analog trigger (LT / RT) chord support."
        }
      ],
      [
        {
          since: 3,
          zh: "修复首领挑战（如荒漠潜行者）中 Boss 濒死阶段被同伴持续连击打断处决准备、导致残血锁血不死的问题：Boss 血量降至处决线（≤ 2.5%）时同伴会自动收手让出终结一击。",
          en: "Fixed Bosses (such as Desert Stalker in Boss Challenge) becoming unkillable at sliver HP when companions interrupted their finisher transition; companions now hold fire once a Boss drops to <= 2.5% HP so EVE can land the finisher cleanly."
        }
      ],
      [
        {
          since: 1,
          zh: "修复红莲在周围无近处敌人时仍滞留在警戒状态、原地慢走或需拉开很远才追赶的问题；战后或挥刀破箱后转身赶路时立即恢复贴身跟随，并加快对远处无效目标的忽略响应。",
          en: "Fixed Scarlet staying in combat alert and pacing or waiting at long range when no nearby enemies are engaged, resumed close following immediately when running on after attacks, and ignored out-of-range targets on the first check."
        }
      ]
    ]
  },
  "2.3.4": {
    base: "2.3.3",
    title: {
      zh: "红莲斗笠精准摘除、全链路防卡顿与版本回退稳定性升级",
      en: "Accurate Scarlet hat hiding, end-to-end hitch elimination, and reliable version rollback"
    },
    added: [],
    adjustments: [
      [
        {
          since: 2,
          zh: "大幅降低游戏换图、首次召唤同伴及多人随行时的瞬时开销，桌面助手改为后台检测进程与缓存列表，操作界面全程零卡顿；图鉴单批加载数量提升至 36 张。",
          en: "Eliminated map-transition, first-summon, and multi-companion frame hitches in game, moved assistant process/archive polling off the UI thread, and expanded Codex batch rendering to 36 cards."
        }
      ]
    ],
    fixes: [
      [
        {
          since: 1,
          zh: "修正红莲斗笠材质槽映射（改用斗笠专属槽位与帽檐毛领槽位），精准隐藏斗笠本体并完整保留外衣、袖口与靴子；热重载时自动恢复此前被隐藏的外衣部分。",
          en: "Fixed Scarlet's hat material slot mapping so only her bamboo hat and fur trim are hidden while keeping her coat, sleeves, and boots intact, automatically restoring any previously hidden coat sections on reload."
        }
      ],
      [
        {
          since: 2,
          zh: "修复中距离索敌导致同伴战斗模式反复切换与频繁传送的问题；修复极端情况下槽位持续忙碌、刷新外观失败丢失入队状态及版本回退后被自动覆盖的问题。",
          en: "Fixed mid-range enemy locks causing repeated combat mode switching and warps, bounded cleanup/speed retries so slots never stay busy, preserved squad membership if appearance refresh fails, and prevented auto-sync from overwriting intentional rollbacks."
        }
      ]
    ]
  },
  "2.3.3": {
    base: "2.3.2",
    title: {
      zh: "红莲摘帽开关、外观模组热刷新与整包版本回退",
      en: "Scarlet hat toggle, appearance mod refresh, and full-version rollback"
    },
    added: [
      [
        {
          since: 1,
          zh: "红莲卡片新增「外观」栏与「摘下斗笠」开关（默认关闭），开启后隐藏斗笠与帽檐毛领并保留原版长发，在场时切换即时生效。",
          en: "Added an Appearance card and Hide bamboo hat switch for Scarlet (off by default), hiding her hat and fur trim while keeping her long hair."
        }
      ],
      [
        {
          since: 1,
          zh: "新增「刷新同伴外观」按钮，中途切换动态换装模组后可一键重刷场上同伴与友方助战角色外观。",
          en: "Added Refresh companion appearance to reload active companions and friendly Codex allies in place after switching dynamic outfit mods."
        }
      ],
      [
        {
          since: 1,
          zh: "「设置 → 模组更新与公告」新增双语更新公告、历史版本列表与一键整包升级/回退，升级或回退后桌面助手与游戏内模组同步切换至对应版本号。",
          en: "Added bilingual update bulletins, release history, and full-package version switching/rollback in Settings."
        }
      ]
    ],
    adjustments: [
      [
        {
          since: 1,
          zh: "顶部状态栏显示当前助手版本号与内测标记，下载源支持镜像加速与 SHA-256 校验。",
          en: "Displayed the active version and beta badge in the header, with mirror acceleration and SHA-256 verification."
        }
      ]
    ],
    fixes: [
      [
        {
          since: 1,
          zh: "修正此前在线更新仅替换脚本文件、未同步更新桌面助手本身版本号的问题。红莲摘帽效果待游戏内实机复核。",
          en: "Fixed online updates only replacing script files instead of updating the assistant version. Scarlet's hat toggle awaits live visual check."
        }
      ]
    ]
  }
};
