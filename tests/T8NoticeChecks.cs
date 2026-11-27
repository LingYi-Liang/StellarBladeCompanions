using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;

namespace StellarBladeCompanions
{
    static class T8NoticeChecks
    {
        const string Session = "1234567890abcdef";
        const string Next = "1234567890abcdee";

        [STAThread]
        static int Main()
        {
            try
            {
                CheckFeed();
                CheckPresentation();
                Console.WriteLine("PASS: notice sequence and session, foreground and settings gates, text, placement, styles, and fade timing.");
                return 0;
            }
            catch (Exception error)
            {
                Console.Error.WriteLine(error);
                return 1;
            }
        }

        static void Require(bool condition, string message)
        {
            if (!condition) throw new Exception(message);
        }

        static Dictionary<string, object> Event(int seq, string id, string action, string code = "ok")
        {
            return new Dictionary<string, object>
            {
                { "seq", seq }, { "id", id }, { "action", action }, { "code", code }, { "at", 1800000000 },
            };
        }

        static RuntimeBridgeState State(string session, params object[] events)
        {
            return new RuntimeBridgeState(new Dictionary<string, object> { { "session", session }, { "events", events } }, "fixture");
        }

        static void CheckFeed()
        {
            var feed = new RuntimeNoticeFeed();
            var config = RuntimeConfig.Defaults();
            var first = Event(1, "raven", "summon");
            var second = Event(2, "tachy", "summon", "form_unavailable");
            var third = Event(3, "scarlet", "down");
            Require(feed.StartsSession(State(Session)), "The initial session must be new.");
            Require(!feed.Read(State(Session, first), config, "zh", false).Any(), "An attachment snapshot was replayed.");
            Require(!feed.StartsSession(State(Session)), "The current session should be recognized.");
            Require(feed.Read(State(Session, first, second, second, third), config, "zh", true)
                .SequenceEqual(new[] { "迅驰 形态不可用", "红莲 倒下，20 秒后归队" }), "Localized event sequence.");
            Require(!feed.Read(State(Session, first, second, third), config, "zh", true).Any(), "An unchanged ring replayed.");

            var fourth = Event(4, "all", "hold");
            Require(!feed.Read(State(Session, fourth), config, "en", false).Any(), "A background event was queued.");
            Require(!feed.Read(State(Session, fourth), config, "en", true).Any(), "A background event was replayed.");
            var fifth = Event(5, "scarlet", "revive");
            config["notices"] = false;
            Require(!feed.Read(State(Session, fifth), config, "en", true).Any(), "The opt-out preference was ignored.");
            config["notices"] = true;
            Require(!feed.Read(State(Session, fifth), config, "en", true).Any(), "An event received during opt-out replayed.");
            Require(!feed.Read(new RuntimeBridgeState("status_missing"), config, "en", true).Any()
                && !feed.Read(State(Session, fifth), config, "en", true).Any(), "Reconnecting the same session replayed events.");

            var next = State(Next, Event(1, "raven", "summon"), Event(2, "raven", "dismiss"), Event(3, "tachy", "recall"),
                Event(4, "scarlet", "revive"), Event(5, "all", "hold"), Event(6, "raven", "follow"), Event(7, "raven", "unknown"));
            Require(feed.StartsSession(next) && feed.Read(next, config, "en", true).SequenceEqual(new[]
                { "Raven summoned", "Raven dismissed", "Tachy recalled", "Scarlet rejoined", "Squad holding position", "Raven following" }),
                "The new session or English action text did not match.");

            var companions = (Dictionary<string, object>)config["companions"];
            var scarlet = (Dictionary<string, object>)companions["scarlet"];
            var survival = (Dictionary<string, object>)scarlet["survival"];
            survival["revive"] = false;
            Require(feed.Read(State(Next, Event(8, "scarlet", "down")), config, "en", true).Single() == "Scarlet is down",
                "The down message advertised a disabled rejoin.");
            var down = State(Next, Event(9, "scarlet", "down"));
            down.status["companions"] = new object[] { new Dictionary<string, object>
                { { "id", "scarlet" }, { "state", "down" }, { "reviveRemaining", 12 } } };
            Require(feed.Read(down, config, "en", true).Single() == "Scarlet is down. Rejoins in 12 s",
                "The status countdown should take precedence.");
            Require(!feed.Read(State(Next, Event(10, "guest", "summon"), Event(11, "guest", "set_guest_combat")),
                config, "en", true).Any(), "Guest events should not produce game notices.");
        }

        static void CheckPresentation()
        {
            const int topmost = 0x00000008, transparent = 0x00000020, noactivate = 0x08000000;
            const int layered = 0x00080000, toolwindow = 0x00000080;
            Require(NoticeWindow.ExtendedStyles == (topmost | transparent | noactivate | layered | toolwindow),
                "The native notice styles are incomplete.");
            using (var window = new NoticeWindow(() => IntPtr.Zero))
                Require(!window.Visible && (GetWindowLong(window.Handle, -20) & NoticeWindow.ExtendedStyles) == NoticeWindow.ExtendedStyles,
                    "The notice HWND did not receive the required extended styles.");
            Require(NoticeWindow.ForegroundGame(new HashSet<int>()) == IntPtr.Zero, "No process should match an empty game process list.");
            var monitor = new Rectangle(-1920, -300, 1920, 1080);
            Require(NoticeWindow.Position(monitor, new Size(240, 52), 144) == new Rectangle(-1080, -264, 240, 52),
                "The notice should center at the top of the game's monitor and respect its offset and DPI.");
            double full = NoticeWindow.OpacityAt(0, true);
            Require(full > 0 && full < 1 && NoticeWindow.OpacityAt(2499, true) == full
                && NoticeWindow.OpacityAt(2500, true) == full && NoticeWindow.OpacityAt(2600, true) < full
                && NoticeWindow.OpacityAt(2600, true) > 0 && NoticeWindow.OpacityAt(2700, true) == 0,
                "The notice should hold for 2.5 seconds and fade for 200 milliseconds.");
            Require(NoticeWindow.OpacityAt(2499, false) == full && NoticeWindow.OpacityAt(2500, false) == 0,
                "Disabled animation should keep the hold time and skip the fade.");
        }

        [DllImport("user32.dll")]
        static extern int GetWindowLong(IntPtr hwnd, int index);
    }
}
