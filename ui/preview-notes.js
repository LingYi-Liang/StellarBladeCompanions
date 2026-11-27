// Cumulative preview bulletins for local x.y.z-beta-N builds before promotion to stable.
window.SCPreviewNotes = {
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
