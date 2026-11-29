// RuntimeConfig normalizes the runtime config, validates page submissions, and saves atomically.
using System;
using System.Collections.Generic;
using System.IO;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace StellarBladeCompanions
{
    static class RuntimeConfig
    {
        const int FileLimit = 16 * 1024;
        static readonly Regex KeyName = new Regex(@"\A[A-Za-z][A-Za-z0-9_]{0,63}\z");
        static readonly Dictionary<string, string[]> Forms = new Dictionary<string, string[]>(StringComparer.Ordinal)
        {
            { "raven", new[] { "human", "beast" } },
            { "tachy", new[] { "human", "infected" } },
            { "scarlet", new[] { "boss" } },
        };
        static readonly string[] KeyboardHoldAlternatives = { "F11", "F12", "F5", "F4", "F3" };
        static readonly string[] GamepadHoldAlternatives =
        {
            "Gamepad_FaceButton_Right", "Gamepad_FaceButton_Left", "Gamepad_FaceButton_Bottom",
            "Gamepad_RightShoulder", "Gamepad_LeftThumbstick", "Gamepad_RightThumbstick",
        };

        internal static bool IsCompanion(string id) { return id != null && Forms.ContainsKey(id); }

        internal static bool IsForm(string id, string form)
        {
            return IsCompanion(id) && Array.IndexOf(Forms[id], form) >= 0;
        }

        internal static bool IsStance(string value)
        {
            return value == "assist" || value == "retaliate" || value == "passive";
        }

        public static Dictionary<string, object> Defaults()
        {
            return new Dictionary<string, object>(StringComparer.Ordinal)
            {
                { "default_stance", "retaliate" },
                { "restore_squad", false },
                { "pass_through", true },
                { "native_ai", true },
                { "disable_grabs", true },
                { "reduce_impact", true },
                { "notices", true },
                { "sprint", true },
                { "tribe_mode", "npc" },
                { "keys", new Dictionary<string, object>
                    {
                        { "keyboard", new Dictionary<string, object>
                            {
                                { "raven", "F6" }, { "tachy", "F7" }, { "scarlet", "F8" }, { "recall_all", "F9" }, { "hold_all", "F10" },
                                { "summon_all", "None" }, { "dismiss_all", "None" }, { "cycle_stance", "None" },
                                { "toggle_pass_through", "None" }, { "summon_last_codex", "None" }, { "clear_codex", "None" },
                            }
                        },
                        { "gamepad", new Dictionary<string, object>
                            {
                                { "modifier", "Gamepad_LeftShoulder" },
                                { "raven", "Gamepad_DPad_Left" }, { "tachy", "Gamepad_DPad_Up" },
                                { "scarlet", "Gamepad_DPad_Right" }, { "recall_all", "Gamepad_DPad_Down" },
                                { "hold_all", "Gamepad_FaceButton_Top" },
                                { "summon_all", "None" }, { "dismiss_all", "None" }, { "cycle_stance", "None" },
                                { "toggle_pass_through", "None" }, { "summon_last_codex", "None" }, { "clear_codex", "None" },
                            }
                        },
                    }
                },
                { "companions", new Dictionary<string, object>
                    {
                        { "raven", Companion("human", false) }, { "tachy", Companion("human", false) },
                        { "scarlet", Companion("boss", true) },
                    }
                },
            };
        }

        static Dictionary<string, object> Companion(string form, bool hasHat)
        {
            var result = new Dictionary<string, object>
            {
                { "form", form }, { "stance", "retaliate" }, { "follow", "mid" }, { "sprint", true }, { "regroup", true },
                { "survival", new Dictionary<string, object>
                    {
                        { "regen", true }, { "regen_rate", 2 }, { "revive", true }, { "revive_delay", 20 },
                    }
                },
                { "scaling", new Dictionary<string, object>
                    {
                        { "daily", new Dictionary<string, object> { { "damage", 100 }, { "taken", 100 } } },
                        { "boss", new Dictionary<string, object> { { "damage", 120 }, { "taken", 70 } } },
                    }
                },
            };
            if (hasHat) result["hide_hat"] = false;
            return result;
        }

        public static Dictionary<string, object> Read(string root)
        {
            var saved = ReadExisting(root);
            Dictionary<string, object> normalized;
            string error;
            return saved != null && Normalize(saved, false, out normalized, out error) ? normalized : Defaults();
        }

        public static bool TryValidate(object candidate, out Dictionary<string, object> config, out string error)
        {
            return Normalize(candidate as Dictionary<string, object>, true, out config, out error);
        }

        public static void Write(string root, Dictionary<string, object> config)
        {
            if (String.IsNullOrEmpty(root)) throw new ArgumentException("A runtime directory is required.", "root");
            Dictionary<string, object> validated;
            string error;
            if (!TryValidate(config, out validated, out error)) throw new InvalidDataException(error);

            // The experimental speed override is owned by the runtime and has no desktop
            // control. Keep it when the runtime would accept it, and drop it otherwise so
            // one stale value cannot invalidate the whole file.
            var previous = ReadExisting(root);
            object value;
            if (previous != null && previous.TryGetValue("boss_speed", out value) && IsNativeSpeed(value))
                validated["boss_speed"] = value;
            if (previous != null && previous.TryGetValue("boss_speed_override", out value) && IsSpeedOverride(value))
                validated["boss_speed_override"] = value;
            var text = new JavaScriptSerializer().Serialize(validated) + "\n";
            if (System.Text.Encoding.UTF8.GetByteCount(text) > FileLimit)
                throw new InvalidDataException("Config exceeds the runtime file limit.");
            Disk.WriteAtomic(Path.Combine(root, "config.json"), text);
        }

        // The runtime writes these speeds into native single-precision fields and
        // requires a positive value that permits movement.
        internal static bool IsNativeSpeed(object value)
        {
            if (!(value is int || value is long || value is decimal || value is double)) return false;
            double speed = Convert.ToDouble(value, System.Globalization.CultureInfo.InvariantCulture);
            return speed >= (double)float.Epsilon && speed <= (double)float.MaxValue;
        }

        internal static bool IsSpeedOverride(object value)
        {
            if (value is bool) return true;
            var fields = value as Dictionary<string, object>;
            if (fields == null) return false;
            object item;
            if (fields.TryGetValue("enabled", out item) && !(item is bool)) return false;
            return !fields.TryGetValue("speed", out item) || IsNativeSpeed(item);
        }

        static Dictionary<string, object> ReadExisting(string root)
        {
            if (String.IsNullOrEmpty(root)) return null;
            return RuntimeBridge.ParseObject(RuntimeBridge.ReadFile(Path.Combine(root, "config.json"), FileLimit), FileLimit);
        }

        static bool Normalize(Dictionary<string, object> candidate, bool strict, out Dictionary<string, object> config, out string error)
        {
            config = null;
            error = "config";
            if (candidate == null) return false;
            var result = Defaults();
            if (!Apply(result, candidate, "", strict, out error)) return false;

            var allKeys = AsObject(result["keys"]);
            if (!strict)
            {
                var savedKeys = RuntimeBridge.Value(candidate, "keys") as Dictionary<string, object>;
                AssignMissingHoldKey(allKeys, savedKeys, "keyboard", KeyboardHoldAlternatives);
                AssignMissingHoldKey(allKeys, savedKeys, "gamepad", GamepadHoldAlternatives);
            }
            var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var group in allKeys)
            {
                foreach (var binding in AsObject(group.Value))
                {
                    var keyValue = (string)binding.Value;
                    if (String.Equals(keyValue, "None", StringComparison.OrdinalIgnoreCase)) continue;
                    if (used.Add(keyValue)) continue;
                    error = "keys." + group.Key + "." + binding.Key;
                    return false;
                }
            }

            var saved = RuntimeBridge.Value(candidate, "companions") as Dictionary<string, object>;
            foreach (var companion in AsObject(result["companions"]))
            {
                var fields = AsObject(companion.Value);
                var original = saved == null ? null : RuntimeBridge.Value(saved, companion.Key) as Dictionary<string, object>;
                if (original == null || !original.ContainsKey("stance")) fields["stance"] = result["default_stance"];
                if (original == null || !original.ContainsKey("sprint")) fields["sprint"] = result["sprint"];
            }
            config = result;
            return true;
        }

        static Dictionary<string, object> AsObject(object value) { return (Dictionary<string, object>)value; }

        static void AssignMissingHoldKey(Dictionary<string, object> keys, Dictionary<string, object> savedKeys,
            string group, string[] alternatives)
        {
            var saved = savedKeys == null ? null : RuntimeBridge.Value(savedKeys, group) as Dictionary<string, object>;
            if (saved != null && saved.ContainsKey("hold_all")) return;
            var bindings = AsObject(keys[group]);
            var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var binding in bindings)
            {
                var current = (string)binding.Value;
                if (binding.Key != "hold_all" && !String.Equals(current, "None", StringComparison.OrdinalIgnoreCase))
                    used.Add(current);
            }
            if (!used.Contains((string)bindings["hold_all"])) return;
            foreach (var alternative in alternatives)
            {
                if (used.Contains(alternative)) continue;
                bindings["hold_all"] = alternative;
                return;
            }
            bindings["hold_all"] = "None";
        }

        static bool Apply(Dictionary<string, object> destination, Dictionary<string, object> source,
            string parent, bool strict, out string error)
        {
            foreach (var item in source)
            {
                var path = parent + item.Key;
                object defaultValue;
                if (!destination.TryGetValue(item.Key, out defaultValue))
                {
                    if (!strict) continue;
                    error = path;
                    return false;
                }
                // A saved file falls back field by field, so one unreadable value
                // does not discard every other setting. Page submissions stay strict.
                var nested = defaultValue as Dictionary<string, object>;
                if (nested != null)
                {
                    var values = item.Value as Dictionary<string, object>;
                    if (values == null)
                    {
                        if (!strict) continue;
                        error = path;
                        return false;
                    }
                    if (!Apply(nested, values, path + ".", strict, out error)) return false;
                }
                else
                {
                    object normalized;
                    if (!ValidateValue(parent, item.Key, defaultValue, item.Value, strict, out normalized))
                    {
                        if (!strict) continue;
                        error = path;
                        return false;
                    }
                    destination[item.Key] = normalized;
                }
            }
            error = null;
            return true;
        }

        static bool ValidateValue(string parent, string name, object defaultValue, object value, bool strict, out object normalized)
        {
            normalized = value;
            if (defaultValue is bool) return value is bool;
            if (defaultValue is int)
            {
                switch (name)
                {
                    case "regen_rate":
                        if (!Integral(value, 1, strict ? 10 : 20, strict, out normalized)) return false;
                        normalized = Math.Min(10, (int)normalized);
                        return true;
                    case "revive_delay": return Integral(value, 5, 60, strict, out normalized);
                    case "damage": return Integral(value, 50, 200, strict, out normalized);
                    case "taken": return Integral(value, 30, 150, strict, out normalized);
                    default: return false;
                }
            }
            var text = value as string;
            if (text == null) return false;
            if (parent == "keys.keyboard." || parent == "keys.gamepad.")
            {
                if (String.Equals(text, "None", StringComparison.OrdinalIgnoreCase))
                {
                    if (parent == "keys.gamepad." && name == "modifier") return false;
                    normalized = "None";
                    return true;
                }
                bool gamepad = parent == "keys.gamepad.";
                bool gamepadKey = text.StartsWith("Gamepad_", StringComparison.OrdinalIgnoreCase);
                return KeyName.IsMatch(text) && gamepad == gamepadKey && (!gamepad || text.Length > 8);
            }
            switch (name)
            {
                case "form": return IsForm(parent.Split('.')[1], text);
                case "default_stance":
                case "stance": return IsStance(text);
                case "follow": return text == "near" || text == "mid" || text == "far";
                case "tribe_mode":
                    if (text == "attackable") text = "npc";
                    normalized = text;
                    return text == "npc" || text == "drone";
                default: return false;
            }
        }

        // The runtime accepts fractional values in a saved file. When reading one,
        // round to the nearest step the sliders offer; page submissions must be exact.
        static bool Integral(object value, int min, int max, bool exact, out object normalized)
        {
            normalized = null;
            if (value is double)
            {
                var floating = (double)value;
                if (!exact) floating = Math.Round(floating, MidpointRounding.AwayFromZero);
                if (!(floating >= min && floating <= max && floating == Math.Truncate(floating))) return false;
                normalized = (int)floating;
                return true;
            }
            if (!(value is int || value is long || value is decimal)) return false;
            decimal number = Convert.ToDecimal(value);
            if (!exact) number = Decimal.Round(number, MidpointRounding.AwayFromZero);
            if (number < min || number > max || number != Decimal.Truncate(number)) return false;
            normalized = (int)number;
            return true;
        }
    }
}
