using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace StellarBladeCompanions
{
    static class BridgeChecks
    {
        const string Session = "1234567890abcdef";
        const string NewSession = "1234567890abcdee";
        static readonly string CodexPath = Path.Combine("ui", "codex-data.js");
        static readonly JavaScriptSerializer Json = new JavaScriptSerializer();

        static int Main()
        {
            var root = Path.Combine(Path.GetTempPath(), "stellar-" + Guid.NewGuid().ToString("N"));
            try
            {
                Directory.CreateDirectory(root);
                CheckState(Path.Combine(root, "state"));
                CheckConfig(Path.Combine(root, "config"));
                CheckCommands(Path.Combine(root, "commands")).GetAwaiter().GetResult();
                CheckMonitor(Path.Combine(root, "watcher")).GetAwaiter().GetResult();
                Console.WriteLine("PASS: state/session, heartbeat aging, watcher/poll, config validation and atomic persistence, command envelope, guest whitelist, guest combat, ack correlation, queue, per-command timeouts without replay, and runtime-owned options.");
                return 0;
            }
            catch (Exception error)
            {
                Console.Error.WriteLine(error);
                return 1;
            }
            finally
            {
                // The randomized fixture directory is always beneath this process's temp folder.
                if (Directory.Exists(root)) Directory.Delete(root, true);
            }
        }

        static void Require(bool condition, string message)
        {
            if (!condition) throw new Exception(message);
        }

        static Dictionary<string, object> Object(params object[] items)
        {
            var result = new Dictionary<string, object>();
            for (int i = 0; i < items.Length; i += 2) result.Add((string)items[i], items[i + 1]);
            return result;
        }

        static Dictionary<string, object> At(Dictionary<string, object> value, params string[] path)
        {
            foreach (string part in path) value = (Dictionary<string, object>)value[part];
            return value;
        }

        static void Save(string root, string file, Dictionary<string, object> data)
        {
            Disk.WriteAtomic(Path.Combine(root, file), Json.Serialize(data));
        }

        static Dictionary<string, object> Read(string path)
        {
            return (Dictionary<string, object>)Json.DeserializeObject(Disk.Read(path, 32768));
        }

        static void Heartbeat(string root, string session, DateTimeOffset time, int sequence = 1)
        {
            Disk.WriteAtomic(Path.Combine(root, "heartbeat.txt"), String.Format(CultureInfo.InvariantCulture,
                "{0} {1} {2}\n", session, time.ToUnixTimeSeconds(), sequence));
        }

        static void Status(string root, string session, int protocol = 2)
        {
            Save(root, "status.json", Object("protocol", protocol, "session", session, "build", "2.0.0",
                "world", Object("state", "playable"), "companions", new object[] { Object("id", "tachy") }));
        }

        static void CheckState(string root)
        {
            var now = DateTimeOffset.FromUnixTimeSeconds(1800000000);
            Require(RuntimeBridge.ReadState(root, now).reason == "runtime_missing", "Missing runtime diagnostic.");
            Status(root, Session);
            Require(!RuntimeBridge.ReadState(root, now).connected, "A status alone cannot establish connection.");
            Heartbeat(root, Session, now.AddSeconds(-6));
            var state = RuntimeBridge.ReadState(root, now);
            Require(state.connected && state.Session == Session && (string)At(state.status, "world")["state"] == "playable",
                "Matching protocol and heartbeat exactly six seconds old should connect.");
            state.status["guest"] = Object("row", "M_ClriketA", "canFight", false, "fight", false,
                "combatReason", "tree_unavailable");
            Save(root, "status.json", state.status);
            var guest = At(RuntimeBridge.ReadState(root, now).status, "guest");
            Require(Equals(guest["canFight"], false) && Equals(guest["fight"], false)
                && Equals(guest["combatReason"], "tree_unavailable"), "Guest combat status lost data.");
            Require(RuntimeBridge.ReadState(root, now.AddMilliseconds(1)).reason == "heartbeat_expired", "Heartbeat expiry.");
            Heartbeat(root, Session, now.AddSeconds(2));
            Require(RuntimeBridge.ReadState(root, now).reason == "heartbeat_invalid", "Future heartbeat.");
            Heartbeat(root, Session, now);
            Status(root, NewSession);
            Require(RuntimeBridge.ReadState(root, now).reason == "session_mismatch", "Mismatched session.");
            Status(root, Session, 1);
            Require(RuntimeBridge.ReadState(root, now).reason == "protocol_mismatch", "Wrong protocol.");
            Disk.WriteAtomic(Path.Combine(root, "status.json"), "[1,2");
            Require(RuntimeBridge.ReadState(root, now).reason == "status_invalid", "Invalid status JSON.");
            Heartbeat(root, Session, now, 0);
            Require(RuntimeBridge.ReadState(root, now).reason == "heartbeat_invalid", "Invalid heartbeat sequence.");
        }

        static void CheckConfig(string root)
        {
            var defaults = RuntimeConfig.Read(root);
            Require((string)At(defaults, "companions", "scarlet")["form"] == "boss", "Missing file defaults.");
            Require(Equals(At(defaults, "companions", "scarlet")["hide_hat"], false)
                && !At(defaults, "companions", "raven").ContainsKey("hide_hat")
                && !At(defaults, "companions", "tachy").ContainsKey("hide_hat"), "Scarlet-only hide_hat default.");
            Require(Equals(defaults["restore_squad"], false) && Equals(defaults["pass_through"], true),
                "Squad preference defaults.");
            Require(Equals(defaults["notices"], true) && Equals(At(defaults, "keys", "keyboard")["hold_all"], "F10")
                && Equals(At(defaults, "keys", "gamepad")["hold_all"], "Gamepad_FaceButton_Top"), "Notice and hold defaults.");
            Require(Equals(defaults["tribe_mode"], "npc"), "Attackable companions should be the default.");
            var survivalDefaults = At(defaults, "companions", "raven", "survival");
            Require(Equals(survivalDefaults["revive"], true) && Equals(survivalDefaults["revive_delay"], 20),
                "Automatic rejoining should default to twenty seconds.");
            Require(Equals(survivalDefaults["regen_rate"], 2), "Regeneration should default to two percent.");
            Save(root, "config.json", Object("default_stance", "assist", "sprint", false,
                "tribe_mode", "attackable",
                "boss_speed_override", Object("enabled", true, "speed", 500),
                "keys", Object("keyboard", Object("raven", "f10"), "gamepad", Object("raven", "gamepad_facebutton_top")),
                "companions", Object("tachy", Object("form", "infected", "stance", "passive",
                    "survival", Object("regen_rate", 18)))));
            var draft = RuntimeConfig.Read(root);
            var raven = At(draft, "companions", "raven");
            var tachy = At(draft, "companions", "tachy");
            Require((string)raven["stance"] == "assist" && !(bool)raven["sprint"], "Legacy global defaults should migrate.");
            Require((string)tachy["stance"] == "passive" && (string)tachy["form"] == "infected", "Explicit fields override migration.");
            Require(Equals(draft["restore_squad"], false) && Equals(draft["pass_through"], true),
                "Config files missing squad preferences should inherit defaults.");
            Require(Equals(draft["tribe_mode"], "npc"), "The old attackable mode should migrate to npc on read.");
            Require(Equals(draft["notices"], true), "Old settings did not inherit notice defaults.");
            Require(Equals(At(draft, "keys", "keyboard")["hold_all"], "F11")
                && Equals(At(draft, "keys", "gamepad")["hold_all"], "Gamepad_FaceButton_Right")
                && Equals(At(draft, "keys", "keyboard")["raven"], "f10")
                && Equals(At(draft, "keys", "gamepad")["raven"], "gamepad_facebutton_top"), "Legacy key collision migration.");
            Require(Equals(At(tachy, "survival")["regen_rate"], 10), "Legacy regeneration must be capped without losing other settings.");

            draft["restore_squad"] = true;
            draft["pass_through"] = false;
            draft["notices"] = false;
            draft["tribe_mode"] = "drone";
            raven["form"] = "beast";
            raven["follow"] = "far";
            At(raven, "survival")["revive"] = false;
            At(raven, "survival")["revive_delay"] = 47;
            At(raven, "scaling", "boss")["taken"] = 67;
            At(draft, "keys", "keyboard")["raven"] = "F1";
            At(draft, "keys", "gamepad")["modifier"] = "Gamepad_RightShoulder";
            RuntimeConfig.Write(root, draft);
            var path = Path.Combine(root, "config.json");
            var original = File.ReadAllText(path);
            var readBack = Read(path);
            Require(Equals(readBack["restore_squad"], true) && Equals(readBack["pass_through"], false),
                "Explicit squad preferences were not written.");
            Require(Equals(readBack["notices"], false), "Disabled notices were not written.");
            Require(Equals(readBack["tribe_mode"], "drone") && (string)At(readBack, "companions", "raven")["form"] == "beast",
                "The explicit drone mode and companion form must persist.");
            var savedSurvival = At(readBack, "companions", "raven", "survival");
            Require(Equals(savedSurvival["revive"], false) && Equals(savedSurvival["revive_delay"], 47)
                && (int)At(readBack, "companions", "raven", "scaling", "boss")["taken"] == 67,
                "Revival and scaling settings must persist in valid config.");
            Require((int)At(readBack, "boss_speed_override")["speed"] == 500, "Runtime-owned option should survive.");
            Require(Directory.GetFiles(root, "*.tmp").Length == 0, "A staging file was left behind.");

            Dictionary<string, object> normalized;
            string reason;
            At(draft, "keys", "keyboard")["raven"] = "f7";
            Require(!RuntimeConfig.TryValidate(draft, out normalized, out reason) && reason.StartsWith("keys.keyboard."),
                "Case-insensitive keyboard conflict was accepted.");
            try
            {
                RuntimeConfig.Write(root, draft);
                throw new Exception("An invalid config was written.");
            }
            catch (InvalidDataException) { }
            Require(File.ReadAllText(path) == original, "Failed validation changed the published file.");
            At(draft, "keys", "keyboard")["raven"] = "F1";
            At(draft, "keys", "keyboard")["hold_all"] = "f1";
            Require(!RuntimeConfig.TryValidate(draft, out normalized, out reason) && reason == "keys.keyboard.hold_all",
                "An explicit hold hotkey conflict was accepted.");
            At(draft, "keys", "keyboard")["hold_all"] = "F11";
            At(draft, "keys", "gamepad")["raven"] = "gamepad_rightshoulder";
            Require(!RuntimeConfig.TryValidate(draft, out normalized, out reason) && reason.StartsWith("keys.gamepad."),
                "Conflict with the global modifier was accepted.");
            At(draft, "keys", "gamepad")["raven"] = "Gamepad_DPad_Left";
            At(draft, "keys", "keyboard")["cycle_stance"] = "G";
            At(draft, "keys", "keyboard")["summon_all"] = "none";
            Require(RuntimeConfig.TryValidate(draft, out normalized, out reason)
                && Equals(At(normalized, "keys", "keyboard")["cycle_stance"], "G")
                && Equals(At(normalized, "keys", "keyboard")["summon_all"], "None"),
                "Optional hotkeys and None bindings should validate.");
            At(draft, "keys", "gamepad")["modifier"] = "None";
            Require(!RuntimeConfig.TryValidate(draft, out normalized, out reason) && reason == "keys.gamepad.modifier",
                "Gamepad modifier must not accept None.");
            At(draft, "keys", "gamepad")["modifier"] = "Gamepad_RightShoulder";
            Require(!RuntimeConfig.TryValidate(Object("companions", Object("tachy", Object("form", "beast"))),
                out normalized, out reason) && reason == "companions.tachy.form", "Invalid form was accepted.");
            Require(RuntimeConfig.TryValidate(Object("companions", Object("scarlet", Object("hide_hat", true))),
                out normalized, out reason) && Equals(At(normalized, "companions", "scarlet")["hide_hat"], true),
                "Valid scarlet hide_hat was rejected.");
            foreach (var badHat in new object[] { "true", 1, null })
                Require(!RuntimeConfig.TryValidate(Object("companions", Object("scarlet", Object("hide_hat", badHat))),
                    out normalized, out reason) && reason == "companions.scarlet.hide_hat",
                    "Non-boolean scarlet hide_hat was accepted.");
            Require(!RuntimeConfig.TryValidate(Object("restore_squad", "true"), out normalized, out reason), "Boolean coercion.");
            Require(RuntimeConfig.TryValidate(Object("pass_through", true), out normalized, out reason)
                && Equals(normalized["pass_through"], true), "True pass_through was rejected.");
            Require(Equals(RuntimeConfig.Defaults()["disable_grabs"], true)
                && RuntimeConfig.TryValidate(Object("disable_grabs", false), out normalized, out reason)
                && Equals(normalized["disable_grabs"], false), "disable_grabs validation failed.");
            Require(Equals(RuntimeConfig.Defaults()["reduce_impact"], true)
                && RuntimeConfig.TryValidate(Object("reduce_impact", false), out normalized, out reason)
                && Equals(normalized["reduce_impact"], false), "reduce_impact validation failed.");
            foreach (var invalid in new object[] { "true", 1, null })
            {
                Require(!RuntimeConfig.TryValidate(Object("pass_through", invalid), out normalized, out reason)
                    && reason == "pass_through", "A non-boolean pass_through was accepted.");
                Require(!RuntimeConfig.TryValidate(Object("disable_grabs", invalid), out normalized, out reason)
                    && reason == "disable_grabs", "A non-boolean disable_grabs was accepted.");
                Require(!RuntimeConfig.TryValidate(Object("reduce_impact", invalid), out normalized, out reason)
                    && reason == "reduce_impact", "A non-boolean reduce_impact was accepted.");
                Require(!RuntimeConfig.TryValidate(Object("notices", invalid), out normalized, out reason)
                    && reason == "notices", "A non-boolean notices preference was accepted.");
            }
            foreach (var mode in new[] { "npc", "attackable", "drone" })
                Require(RuntimeConfig.TryValidate(Object("tribe_mode", mode), out normalized, out reason)
                    && Equals(normalized["tribe_mode"], mode == "attackable" ? "npc" : mode), "A valid tribe mode was not normalized.");
            Require(!RuntimeConfig.TryValidate(Object("tribe_mode", "unknown"), out normalized, out reason)
                && reason == "tribe_mode", "An unknown tribe mode was accepted.");
            Require(!RuntimeConfig.TryValidate(Object("companions", Object("tachy", Object("survival", Object("regen_rate", 5.4)))),
                out normalized, out reason), "A fractional slider value was accepted.");
            foreach (var value in new[] { 0, 1, 10, 11 })
                Require(RuntimeConfig.TryValidate(Object("companions", Object("tachy", Object("survival", Object("regen_rate", value)))),
                    out normalized, out reason) == (value >= 1 && value <= 10), "Regeneration did not enforce the new range.");
            Require(!RuntimeConfig.TryValidate(Object("companions", Object("tachy", Object("survival", Object("regen_rate", 5.00000000000000000001m)))),
                out normalized, out reason), "A fractional slider value was rounded to an integer.");
            Require(!RuntimeConfig.TryValidate(Object("companions", Object("tachy", Object("scaling", Object("daily", Object("damage", 201))))),
                out normalized, out reason), "An out-of-range slider value was accepted.");
            Require(!RuntimeConfig.TryValidate(Object("boss_speed_override", true), out normalized, out reason), "A runtime-only option crossed the page boundary.");

            // Runtime-owned speed options survive a save only in a form the runtime accepts.
            var speedRoot = Path.Combine(root, "speed");
            var speedPath = Path.Combine(speedRoot, "config.json");
            Directory.CreateDirectory(speedRoot);
            Save(speedRoot, "config.json", Object("boss_speed", 620, "boss_speed_override", true));
            RuntimeConfig.Write(speedRoot, RuntimeConfig.Read(speedRoot));
            var speeds = Read(speedPath);
            Require(Equals(speeds["boss_speed"], 620) && Equals(speeds["boss_speed_override"], true),
                "The runtime speed options were lost on save.");
            Save(speedRoot, "config.json", Object("boss_speed", 0, "boss_speed_override", Object("enabled", "yes")));
            RuntimeConfig.Write(speedRoot, RuntimeConfig.Read(speedRoot));
            speeds = Read(speedPath);
            Require(!speeds.ContainsKey("boss_speed") && !speeds.ContainsKey("boss_speed_override"),
                "Invalid runtime speed options were written back.");
            foreach (var valid in new object[] { 1, 505.5m, 3.4e38, Object("enabled", false), Object("speed", 480) })
                Require(RuntimeConfig.IsSpeedOverride(valid) || RuntimeConfig.IsNativeSpeed(valid), "A valid speed option was rejected.");
            foreach (var invalid in new object[] { -1, 3.5e38, "500", null })
                Require(!RuntimeConfig.IsNativeSpeed(invalid), "An invalid speed was accepted.");
            Require(!RuntimeConfig.IsSpeedOverride(Object("speed", null)) && !RuntimeConfig.IsSpeedOverride(new object[0]),
                "An invalid speed override was accepted.");

            // A saved file falls back field by field, and fractional values the runtime accepts are rounded.
            Save(speedRoot, "config.json", Object("default_stance", "assist", "notices", "loud",
                "companions", Object("raven", Object("follow", "nowhere", "survival", Object("regen_rate", 2.6m, "revive_delay", 33.4m)))));
            var lenient = RuntimeConfig.Read(speedRoot);
            var lenientRaven = At(lenient, "companions", "raven");
            Require(Equals(lenient["default_stance"], "assist") && Equals(lenient["notices"], true)
                && Equals(lenientRaven["follow"], "mid") && Equals(lenientRaven["stance"], "assist")
                && Equals(At(lenientRaven, "survival")["regen_rate"], 3) && Equals(At(lenientRaven, "survival")["revive_delay"], 33),
                "A saved file was discarded because of one unreadable value.");
        }

        static async Task Eventually(Func<bool> ready, string failure, int limit = 2500)
        {
            var time = Stopwatch.StartNew();
            while (time.ElapsedMilliseconds < limit)
            {
                if (ready()) return;
                await Task.Delay(20);
            }
            throw new Exception(failure);
        }

        static Dictionary<string, object> Ack(Dictionary<string, object> request, string id = null, string session = null)
        {
            return Object("id", id ?? request["id"], "session", session ?? request["session"], "ok", true,
                "code", "ok", "message", "", "at", DateTimeOffset.UtcNow.ToUnixTimeSeconds(), "data", Object("test", true));
        }

        static async Task<Dictionary<string, object>> Claim(string root)
        {
            var inbox = Path.Combine(root, "inbox.json");
            var claimed = Path.Combine(root, "inbox.processing.json");
            await Eventually(() => File.Exists(inbox), "Inbox was not published.");
            File.Move(inbox, claimed);
            var request = Read(claimed);
            File.Delete(claimed);
            return request;
        }

        static async Task CheckCommands(string root)
        {
            Status(root, Session);
            Heartbeat(root, Session, DateTimeOffset.UtcNow);
            using (var bridge = new RuntimeBridge(root, CodexPath))
            {
                Heartbeat(root, Session, DateTimeOffset.UtcNow);
                var inbox = Path.Combine(root, "inbox.json");
                var send = bridge.SendAsync("summon", Object("id", "tachy", "form", "infected"));
                var queued = bridge.SendAsync("recall_all", Object());
                var request = await Claim(root);
                Require((string)request["session"] == Session && (string)request["cmd"] == "summon"
                    && (string)At(request, "args")["form"] == "infected"
                    && Math.Abs(DateTimeOffset.UtcNow.ToUnixTimeSeconds() - Convert.ToInt64(request["issued"])) <= 5
                    && ((string)request["id"]).Length == 32, "Bad command envelope.");
                Save(root, "ack.json", Ack(request, "wrong-id"));
                await Task.Delay(160);
                Require(!send.IsCompleted && !File.Exists(inbox), "A foreign ID released the command queue.");
                Save(root, "ack.json", Ack(request, null, NewSession));
                await Task.Delay(160);
                Require(!send.IsCompleted && !File.Exists(inbox), "A foreign session released the command queue.");
                Save(root, "ack.json", Ack(request));
                var result = await send;
                Require(result.ok && result.code == "ok" && (bool)((Dictionary<string, object>)result.data)["test"], "Matched acknowledgement lost data.");
                var other = await Claim(root);
                Require((string)other["cmd"] == "recall_all" && !Equals(request["id"], other["id"]), "Queue wrote the wrong command.");
                Save(root, "ack.json", Ack(other));
                Require((await queued).ok, "Queued command failed.");

                Save(root, "inbox.json", Object("owner", "another-writer"));
                Require((await bridge.SendAsync("ping", null)).code == "busy" && (string)Read(inbox)["owner"] == "another-writer",
                    "Existing commands must never be replaced.");
                File.Delete(inbox);
                Require((await bridge.SendAsync("summon", Object("id", "scarlet", "form", "human"))).code == "invalid_request"
                    && !File.Exists(inbox), "Unvalidated form was sent.");

                foreach (var args in new[] { Object(), Object("id", "raven") })
                {
                    var hold = bridge.SendAsync("hold", args);
                    var held = await Claim(root);
                    Require(Equals(held["cmd"], "hold") && Json.Serialize(held["args"]) == Json.Serialize(args),
                        "Hold command arguments were changed.");
                    Save(root, "ack.json", Ack(held));
                    Require((await hold).ok, "Valid hold command did not complete.");
                }
                foreach (var args in new[] { Object("id", "all"), Object("id", 1), Object("toggle", true), Object("id", "raven", "extra", true) })
                    Require((await bridge.SendAsync("hold", args)).code == "invalid_request" && !File.Exists(inbox),
                        "Invalid hold arguments were sent.");

                foreach (var args in new[] { Object(), Object("id", "scarlet") })
                {
                    var refresh = bridge.SendAsync("refresh_appearance", args);
                    var refreshReq = await Claim(root);
                    Require(Equals(refreshReq["cmd"], "refresh_appearance")
                        && Json.Serialize(refreshReq["args"]) == Json.Serialize(args),
                        "refresh_appearance arguments were altered.");
                    Save(root, "ack.json", Ack(refreshReq));
                    Require((await refresh).ok, "Valid refresh_appearance did not complete.");
                }
                foreach (var badRefresh in new[] { Object("id", "unknown"), Object("id", 1), Object("extra", true) })
                    Require((await bridge.SendAsync("refresh_appearance", badRefresh)).code == "invalid_request"
                        && !File.Exists(inbox), "Invalid refresh_appearance arguments were sent.");
                Require(RuntimeBridge.AckTimeout("refresh_appearance") >= 15000, "refresh_appearance needs long timeout.");

                foreach (var args in new[] { Object(), Object("row", "N_TachyNPC"), Object("row", "n_kaya"),
                    Object("row", 30180), Object("row", "N_Kaya", "id", 30180), Object("row", "N_Kaya", "role", "boss") })
                    Require((await bridge.SendAsync("summon_guest", args)).code == "invalid_request" && !File.Exists(inbox),
                        "Invalid guest arguments were sent.");
                foreach (var badDismiss in new[] { Object("row", "N_TachyNPC"), Object("id", "guest_9"), Object("id", "guest", "row", "N_Kaya") })
                    Require((await bridge.SendAsync("dismiss_guest", badDismiss)).code == "invalid_request"
                        && !File.Exists(inbox), "Dismiss guest accepted invalid arguments.");
                foreach (var validDismiss in new[] { Object("id", "guest_2"), Object("row", "N_Kaya") })
                {
                    var dismissTarget = bridge.SendAsync("dismiss_guest", validDismiss);
                    var dismissReq = await Claim(root);
                    Require(Equals(dismissReq["cmd"], "dismiss_guest"), "Targeted dismiss_guest failed.");
                    Save(root, "ack.json", Ack(dismissReq));
                    Require((await dismissTarget).ok, "Targeted dismiss_guest acknowledgement failed.");
                }
                using (var missingCodex = new RuntimeBridge(root, Path.Combine(root, "missing-codex.js")))
                    Require((await missingCodex.SendAsync("summon_guest", Object("row", "N_Kaya"))).code == "invalid_request"
                        && !File.Exists(inbox), "A missing Codex must reject guest summons.");
                var summonGuest = bridge.SendAsync("summon_guest", Object("row", "N_Enya2"));
                var guestRequest = await Claim(root);
                Require(Equals(guestRequest["cmd"], "summon_guest") && Equals(At(guestRequest, "args")["row"], "N_Enya2"),
                    "An allowed non-default guest variant did not reach the runtime.");
                Save(root, "ack.json", Ack(guestRequest));
                Require((await summonGuest).ok, "Guest summon acknowledgement was lost.");

                foreach (var pair in new[] { new[] { "M_ClriketA", "enemy" }, new[] { "N_Dororong", "wild" }, new[] { "M_DummyA", "ally" } })
                {
                    var roleSummon = bridge.SendAsync("summon_guest", Object("row", pair[0], "role", pair[1]));
                    var roleReq = await Claim(root);
                    Require(Equals(At(roleReq, "args")["row"], pair[0]) && Equals(At(roleReq, "args")["role"], pair[1]),
                        "Expanded Codex row or role did not reach the runtime.");
                    Save(root, "ack.json", Ack(roleReq));
                    Require((await roleSummon).ok, "Role summon acknowledgement failed.");
                }
                foreach (var noArgCmd in new[] { "clear_codex", "summon_last_codex", "cycle_stance", "toggle_pass_through" })
                {
                    var op = bridge.SendAsync(noArgCmd, Object());
                    var opReq = await Claim(root);
                    Require(Equals(opReq["cmd"], noArgCmd) && At(opReq, "args").Count == 0, "Zero-arg command malformed.");
                    Save(root, "ack.json", Ack(opReq));
                    Require((await op).ok, "Zero-arg command acknowledgement failed.");
                }

                foreach (var args in new object[] { null, new object[] { true }, Object(), Object("fight", null),
                    Object("fight", "true"), Object("fight", 1), Object("fight", true, "row", "N_Kaya") })
                    Require((await bridge.SendAsync("set_guest_combat", args)).code == "invalid_request"
                        && !File.Exists(inbox), "Invalid guest combat arguments were sent.");
                foreach (var fight in new[] { true, false })
                {
                    var setGuestCombat = bridge.SendAsync("set_guest_combat", Object("fight", fight));
                    var combatRequest = await Claim(root);
                    var combatArgs = At(combatRequest, "args");
                    Require(Equals(combatRequest["cmd"], "set_guest_combat") && combatArgs.Count == 1
                        && Equals(combatArgs["fight"], fight), "Guest combat arguments were changed.");
                    var ack = Ack(combatRequest);
                    ack["data"] = Object("fight", fight);
                    Save(root, "ack.json", ack);
                    var combatResult = await setGuestCombat;
                    Require(combatResult.ok && Equals(((Dictionary<string, object>)combatResult.data)["fight"], fight),
                        "Guest combat acknowledgement was lost.");
                }

                var dismissGuest = bridge.SendAsync("dismiss_guest", Object());
                var dismissRequest = await Claim(root);
                Require(Equals(dismissRequest["cmd"], "dismiss_guest") && At(dismissRequest, "args").Count == 0,
                    "Guest dismiss was not sent without arguments.");
                Save(root, "ack.json", Ack(dismissRequest));
                Require((await dismissGuest).ok, "Guest dismiss acknowledgement was lost.");

                Heartbeat(root, Session, DateTimeOffset.UtcNow);
                var outstanding = bridge.SendAsync("reload_config", null);
                var previousSession = bridge.SendAsync("dismiss", Object("id", "raven"));
                var outstandingRequest = await Claim(root);
                Heartbeat(root, NewSession, DateTimeOffset.UtcNow);
                Status(root, NewSession);
                await Task.Delay(50);
                Save(root, "ack.json", Ack(outstandingRequest));
                Require((await outstanding).ok && (await previousSession).code == "session_mismatch" && !File.Exists(inbox),
                    "Queued work must not execute against a replacement session.");

                var timer = Stopwatch.StartNew();
                var timeout = bridge.SendAsync("ping", null);
                var lost = await Claim(root);
                Require((await timeout).code == "timeout" && timer.ElapsedMilliseconds >= 2800 && timer.ElapsedMilliseconds < 5000,
                    "Missing acknowledgement must time out at three seconds.");
                Save(root, "ack.json", Ack(lost));
                await Task.Delay(200);
                Require(!File.Exists(inbox) && Directory.GetFiles(root, "*.tmp").Length == 0, "An uncertain command was replayed.");

                foreach (var cmd in new[] { "summon", "summon_all", "summon_guest", "recall_all", "dismiss_all" })
                    Require(RuntimeBridge.AckTimeout(cmd) >= 15000, "Summons and squad-wide commands need a longer acknowledgement window.");
                Require(RuntimeBridge.AckTimeout("ping") == 3000 && RuntimeBridge.AckTimeout("recall") == 3000,
                    "Quick commands keep the short acknowledgement window.");
                Heartbeat(root, NewSession, DateTimeOffset.UtcNow);
                var slow = bridge.SendAsync("summon_all", null);
                var slowRequest = await Claim(root);
                await Task.Delay(3500);
                Require(!slow.IsCompleted, "A squad summon was abandoned at the short timeout.");
                Save(root, "ack.json", Ack(slowRequest));
                Require((await slow).ok, "A late squad summon acknowledgement was lost.");
            }
        }

        static async Task CheckMonitor(string root)
        {
            using (var bridge = new RuntimeBridge(root, CodexPath))
            {
                var online = new TaskCompletionSource<bool>();
                var expired = new TaskCompletionSource<bool>();
                bridge.Changed += state =>
                {
                    if (state.connected) online.TrySetResult(true);
                    if (!state.connected && state.reason == "heartbeat_expired") expired.TrySetResult(true);
                };
                Require(!bridge.State.connected, "Initial monitor state.");
                Status(root, Session);
                Heartbeat(root, Session, DateTimeOffset.UtcNow.AddSeconds(-4));
                await Eventually(() => online.Task.IsCompleted && bridge.State.connected, "New Runtime files were not detected.");
                await Eventually(() => expired.Task.IsCompleted && !bridge.State.connected, "Polling did not expire an unchanged heartbeat.", 3500);
                Heartbeat(root, Session, DateTimeOffset.UtcNow, 2);
                await Eventually(() => bridge.State.connected, "A fresh heartbeat did not reconnect.");
            }
        }
    }
}
