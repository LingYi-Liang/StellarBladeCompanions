// RuntimeNoticeFeed consumes the status event ring. NoticeWindow presents fresh messages without taking focus.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace StellarBladeCompanions
{
    sealed class RuntimeNoticeFeed
    {
        static readonly Dictionary<string, string[]> Names = new Dictionary<string, string[]>(StringComparer.Ordinal)
        {
            { "raven", new[] { "渡鸦", "Raven" } }, { "tachy", new[] { "迅驰", "Tachy" } },
            { "scarlet", new[] { "红莲", "Scarlet" } }, { "all", new[] { "小队", "Squad" } },
            { "codex", new[] { "图鉴", "Codex" } },
        };
        static readonly Dictionary<string, string[]> Actions = new Dictionary<string, string[]>(StringComparer.Ordinal)
        {
            { "summon", new[] { "已召唤", "summoned" } }, { "dismiss", new[] { "已离队", "dismissed" } },
            { "recall", new[] { "已召回", "recalled" } }, { "down", new[] { "倒下", "is down" } },
            { "revive", new[] { "已归队", "rejoined" } }, { "hold", new[] { "待命", "holding position" } },
            { "follow", new[] { "继续跟随", "following" } },
            { "stance_assist", new[] { "指令：主动助战", "stance: Assist" } },
            { "stance_retaliate", new[] { "指令：跟随反击", "stance: Retaliate" } },
            { "stance_passive", new[] { "指令：只跟随", "stance: Follow only" } },
            { "pass_on", new[] { "同伴穿透已开启", "walk-through enabled" } },
            { "pass_off", new[] { "同伴穿透已关闭", "walk-through disabled" } },
            { "codex_clear", new[] { "召唤物已清理", "spawns cleared" } },
        };
        static readonly Dictionary<string, string[]> Errors = new Dictionary<string, string[]>(StringComparer.Ordinal)
        {
            { "not_playable", new[] { "请等待恢复正常游玩", "wait for normal gameplay" } },
            { "not_grounded", new[] { "请先站在地面上", "stand on the ground first" } },
            { "dlc_unavailable", new[] { "所需 DLC 不可用", "required DLC unavailable" } },
            { "no_ground", new[] { "附近没有可用落点", "no navigable ground nearby" } },
            { "spawn_timeout", new[] { "游戏未确认召唤", "summon unconfirmed" } },
            { "controller_failed", new[] { "控制器接管失败", "controller unavailable" } },
            { "brain_failed", new[] { "行为组件未启动", "behavior component unavailable" } },
            { "collision_failed", new[] { "碰撞状态未确认", "collision unconfirmed" } },
            { "visibility_failed", new[] { "显示状态未确认", "visibility unconfirmed" } },
            { "spawn_failed", new[] { "召唤失败", "summon failed" } },
            { "tribe_failed", new[] { "召唤未完成", "summon incomplete" } },
            { "speed_failed", new[] { "移动速度变更失败", "movement speed change failed" } },
            { "config_error", new[] { "设置无效", "invalid settings" } },
            { "already_active", new[] { "已在场", "already present" } },
            { "not_active", new[] { "未在场", "not present" } },
            { "tree_failed", new[] { "无法开始行动", "could not start acting" } },
            { "dismiss_failed", new[] { "解散未确认", "dismissal unconfirmed" } },
            { "teleport_failed", new[] { "召回未确认", "recall unconfirmed" } },
            { "cooldown", new[] { "请等待召回冷却", "recall is on cooldown" } },
            { "invalid_id", new[] { "未知的同伴", "unknown companion" } },
            { "invalid_form", new[] { "形态不可用", "form unavailable" } },
            { "form_unavailable", new[] { "形态不可用", "form unavailable" } },
            { "invalid_args", new[] { "指令无效", "invalid command" } },
            { "busy", new[] { "正在执行指令", "another command is running" } },
            { "suspended", new[] { "模组已暂停", "mod is suspended" } },
            { "world_changed", new[] { "游戏已切换地图", "the map changed" } },
            { "codex_empty", new[] { "请先在图鉴中选择角色", "select a Codex character first" } },
        };
        static readonly string[] DownWithRevive = { "倒下，{0} 秒后归队", "is down. Rejoins in {0} s" };
        static readonly string[] Failed = { "操作失败", "action failed" };

        string session;
        long sequence;

        internal bool StartsSession(RuntimeBridgeState state)
        {
            return state != null && state.connected && state.Session != session;
        }

        internal static bool Enabled(Dictionary<string, object> config)
        {
            return config == null || !Equals(RuntimeBridge.Value(config, "notices"), false);
        }

        internal IEnumerable<string> Read(RuntimeBridgeState state, Dictionary<string, object> config,
            string language, bool gameInForeground)
        {
            if (state == null || !state.connected) yield break;
            if (StartsSession(state))
            {
                session = state.Session;
                sequence = 0;
            }
            var events = RuntimeBridge.Value(state.status, "events") as object[];
            if (events == null) yield break;

            bool show = gameInForeground && Enabled(config);
            foreach (var value in events)
            {
                var notice = value as Dictionary<string, object>;
                if (notice == null) continue;
                long next = Integer(RuntimeBridge.Value(notice, "seq"));
                if (next <= sequence) continue;
                sequence = next;
                if (!show) continue;
                var message = Message(notice, state.status, config, language == "en" ? 1 : 0);
                if (message != null) yield return message;
            }
        }

        static long Integer(object value)
        {
            if (value is int) return (int)value;
            return value is long ? (long)value : 0;
        }

        static string Message(Dictionary<string, object> notice, Dictionary<string, object> status,
            Dictionary<string, object> config, int language)
        {
            string id = RuntimeBridge.Value(notice, "id") as string;
            string action = RuntimeBridge.Value(notice, "action") as string;
            string code = RuntimeBridge.Value(notice, "code") as string;
            string[] name, text;
            if (id == null || !Names.TryGetValue(id, out name) || action == null || !Actions.TryGetValue(action, out text)
                || code == null) return null;
            if (code != "ok")
                return name[language] + " " + (Errors.TryGetValue(code, out text) ? text : Failed)[language];
            if (action == "down")
            {
                long delay = ReviveDelay(id, status, config);
                if (delay > 0) return name[language] + " " + String.Format(DownWithRevive[language], delay);
            }
            return name[language] + " " + text[language];
        }

        static long ReviveDelay(string id, Dictionary<string, object> status, Dictionary<string, object> config)
        {
            var companions = RuntimeBridge.Value(status, "companions") as object[];
            if (companions != null)
            {
                foreach (var value in companions)
                {
                    var companion = value as Dictionary<string, object>;
                    if (companion == null || !Equals(RuntimeBridge.Value(companion, "id"), id)
                        || !Equals(RuntimeBridge.Value(companion, "state"), "down")) continue;
                    return Integer(RuntimeBridge.Value(companion, "reviveRemaining"));
                }
            }
            var settings = Object(config, "companions");
            var survival = Object(Object(settings, id), "survival");
            return survival == null || !Equals(RuntimeBridge.Value(survival, "revive"), true)
                ? 0 : Integer(RuntimeBridge.Value(survival, "revive_delay"));
        }

        static Dictionary<string, object> Object(Dictionary<string, object> parent, string name)
        {
            return parent == null ? null : RuntimeBridge.Value(parent, name) as Dictionary<string, object>;
        }
    }

    sealed class NoticeWindow : Form
    {
        // WS_EX_TOPMOST | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE | WS_EX_LAYERED | WS_EX_TOOLWINDOW
        internal const int ExtendedStyles = 0x00000008 | 0x00000020 | 0x08000000 | 0x00080000 | 0x00000080;
        const int HoldMs = 2500;
        const int FadeMs = 200;
        const int PendingLimit = 8;
        const int GetClientAreaAnimation = 0x1042;
        const double VisibleOpacity = 0.9;
        static readonly Color Ink = Color.FromArgb(11, 22, 34);
        static readonly Color Edge = Color.FromArgb(62, 131, 148, 166);

        readonly Func<IntPtr> foreground;
        readonly Timer timer = new Timer { Interval = 30 };
        readonly Stopwatch elapsed = new Stopwatch();
        readonly Queue<string> queue = new Queue<string>();
        Font noticeFont;
        int dpi;
        bool fade;
        string message;
        Rectangle monitor;

        internal NoticeWindow(Func<IntPtr> foreground)
        {
            this.foreground = foreground;
            FormBorderStyle = FormBorderStyle.None;
            AutoScaleMode = AutoScaleMode.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            DoubleBuffered = true;
            BackColor = Ink;
            Opacity = VisibleOpacity;
            timer.Tick += (sender, args) => Tick();
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams
        {
            get
            {
                var parameters = base.CreateParams;
                parameters.ExStyle |= ExtendedStyles;
                return parameters;
            }
        }

        internal static IntPtr ForegroundGame(HashSet<int> gameProcesses)
        {
            if (gameProcesses.Count == 0) return IntPtr.Zero;
            var window = GetForegroundWindow();
            if (window == IntPtr.Zero) return IntPtr.Zero;
            uint pid;
            GetWindowThreadProcessId(window, out pid);
            return gameProcesses.Contains((int)pid) ? window : IntPtr.Zero;
        }

        internal void Publish(IEnumerable<string> messages, IntPtr window)
        {
            foreach (var item in messages)
            {
                if (queue.Count == PendingLimit) queue.Dequeue();
                queue.Enqueue(item);
            }
            if (window == IntPtr.Zero) Clear();
            else if (!Visible && queue.Count != 0) ShowNext(window);
        }

        internal void Clear()
        {
            queue.Clear();
            timer.Stop();
            Hide();
        }

        void ShowNext(IntPtr window)
        {
            message = queue.Dequeue();
            Place(Screen.FromHandle(window), true);
            bool enabled;
            fade = !SystemParametersInfo(GetClientAreaAnimation, 0, out enabled, 0) || enabled;
            Opacity = VisibleOpacity;
            Invalidate();
            Show();
            elapsed.Restart();
            timer.Start();
        }

        void Tick()
        {
            var window = foreground();
            if (window == IntPtr.Zero) { Clear(); return; }
            var opacity = OpacityAt(elapsed.ElapsedMilliseconds, fade);
            if (opacity <= 0)
            {
                if (queue.Count == 0) Clear();
                else ShowNext(window);
                return;
            }
            if (Opacity != opacity) Opacity = opacity;
            Place(Screen.FromHandle(window), false);
        }

        internal static double OpacityAt(long milliseconds, bool fade)
        {
            if (milliseconds < HoldMs) return VisibleOpacity;
            if (!fade) return 0;
            return VisibleOpacity * Math.Max(0, 1 - (milliseconds - HoldMs) / (double)FadeMs);
        }

        internal static Rectangle Position(Rectangle monitor, Size size, int dpi)
        {
            return new Rectangle(monitor.Left + (monitor.Width - size.Width) / 2,
                monitor.Top + WindowPlacement.Scale(24, dpi), size.Width, size.Height);
        }

        void Place(Screen screen, bool newMessage)
        {
            var bounds = screen.Bounds;
            if (!newMessage && monitor == bounds) return;
            monitor = bounds;
            int nextDpi = WindowChrome.Dpi(screen);
            if (dpi != nextDpi)
            {
                if (noticeFont != null) noticeFont.Dispose();
                dpi = nextDpi;
                noticeFont = CreateNoticeFont(WindowPlacement.Scale(13, dpi));
            }
            int pad = WindowPlacement.Scale(18, dpi);
            var measured = TextRenderer.MeasureText(message, noticeFont, Size.Empty,
                TextFormatFlags.SingleLine | TextFormatFlags.NoPadding);
            var size = new Size(Math.Min(measured.Width + 2 * pad, bounds.Width - 2 * pad), WindowPlacement.Scale(34, dpi));
            Bounds = Position(bounds, size, dpi);
            using (var outline = Capsule(new Rectangle(0, 0, Width, Height)))
            {
                var prior = Region;
                Region = new Region(outline);
                if (prior != null) prior.Dispose();
            }
        }

        static Font CreateNoticeFont(int pixels)
        {
            foreach (string family in new[] { "Segoe UI Variable Text", "Segoe UI", "Microsoft YaHei UI" })
            {
                var font = new Font(family, pixels, FontStyle.Regular, GraphicsUnit.Pixel);
                if (font.FontFamily.Name == family) return font;
                font.Dispose();
            }
            return new Font(SystemFonts.MessageBoxFont.FontFamily, pixels, FontStyle.Regular, GraphicsUnit.Pixel);
        }

        static GraphicsPath Capsule(Rectangle bounds)
        {
            int diameter = bounds.Height;
            var shape = new GraphicsPath();
            shape.AddArc(bounds.Left, bounds.Top, diameter, diameter, 90, 180);
            shape.AddArc(bounds.Right - diameter, bounds.Top, diameter, diameter, 270, 180);
            shape.CloseFigure();
            return shape;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            if (noticeFont == null) return;
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            using (var outline = Capsule(new Rectangle(1, 1, Width - 2, Height - 2)))
            using (var pen = new Pen(Edge)) e.Graphics.DrawPath(pen, outline);
            TextRenderer.DrawText(e.Graphics, message, noticeFont, ClientRectangle, Color.White,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine
                | TextFormatFlags.NoPadding | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                timer.Dispose();
                if (noticeFont != null) noticeFont.Dispose();
                if (Region != null) { Region.Dispose(); Region = null; }
            }
            base.Dispose(disposing);
        }

        [DllImport("user32.dll")]
        static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")]
        static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
        [DllImport("user32.dll")]
        static extern bool SystemParametersInfo(int action, uint parameter, [MarshalAs(UnmanagedType.Bool)] out bool value, uint flags);
    }
}
