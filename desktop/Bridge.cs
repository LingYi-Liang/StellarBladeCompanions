// RuntimeBridge monitors the v2 Runtime directory and sends one command at a time.
// Use State/Changed for snapshots and SendAsync for a matched result or a local error code.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace StellarBladeCompanions
{
    sealed class RuntimeBridgeState
    {
        public bool connected { get { return status != null; } }
        public Dictionary<string, object> status { get; private set; }
        public string reason { get; private set; }

        internal string Session { get { return connected ? (string)status["session"] : ""; } }
        internal string Fingerprint { get; private set; }

        internal RuntimeBridgeState(string reason)
        {
            this.reason = reason;
            Fingerprint = reason;
        }

        internal RuntimeBridgeState(Dictionary<string, object> status, string fingerprint)
        {
            this.status = status;
            Fingerprint = fingerprint;
        }
    }

    sealed class RuntimeResult
    {
        public bool ok { get; private set; }
        public string code { get; private set; }
        public object data { get; private set; }

        internal RuntimeResult(bool ok, string code, object data = null)
        {
            this.ok = ok;
            this.code = code;
            this.data = data;
        }
    }

    sealed class RuntimeBridge : IDisposable
    {
        const int StatusLimit = 256 * 1024;
        const int AckLimit = 64 * 1024;
        const int CodexLimit = 1024 * 1024;
        const int AckTimeoutMs = 3000;
        // Summons wait for the game to confirm each new character (a guest up to
        // eight seconds), and squad-wide commands handle every companion in turn.
        const int LongAckTimeoutMs = 15000;
        const int PollIntervalMs = 500;
        static readonly HashSet<string> LongCommands = new HashSet<string>(StringComparer.Ordinal)
        {
            "summon", "summon_all", "summon_guest", "summon_last_codex", "recall_all", "dismiss_all",
            "clear_codex", "dismiss_guest", "set_guest_combat", "refresh_appearance"
        };
        static readonly Regex SessionId = new Regex(@"\A[0-9a-fA-F]{16}\z");
        static readonly Regex ResultCode = new Regex(@"\A[a-z][a-z0-9_]{0,63}\z");
        static readonly HashSet<string> NoArguments = new HashSet<string>(StringComparer.Ordinal)
        {
            "summon_all", "dismiss_all", "recall_all",
            "clear_codex", "summon_last_codex", "cycle_stance", "toggle_pass_through",
            "reload_config", "ping", "status_now"
        };
        static readonly HashSet<string> GuestSlots = new HashSet<string>(StringComparer.Ordinal)
        {
            "guest", "guest_2", "guest_3", "guest_4", "guest_5", "guest_6"
        };
        static readonly object GuestCacheLock = new object();
        static readonly Dictionary<string, HashSet<string>> GuestRowsCache =
            new Dictionary<string, HashSet<string>>(StringComparer.OrdinalIgnoreCase);

        readonly string root;
        readonly HashSet<string> guestRows;
        readonly object monitorLock = new object();
        readonly SemaphoreSlim commands = new SemaphoreSlim(1, 1);
        readonly CancellationTokenSource shutdown = new CancellationTokenSource();
        readonly Timer periodic;
        readonly Timer signal;
        FileSystemWatcher watcher;
        volatile RuntimeBridgeState state;
        bool disposed;

        public RuntimeBridge(string runtimeRoot, string codexPath)
        {
            root = runtimeRoot;
            guestRows = ReadGuestRows(codexPath);
            state = ReadState(root, DateTimeOffset.UtcNow);
            signal = new Timer(Refresh, null, Timeout.Infinite, Timeout.Infinite);
            periodic = new Timer(Refresh, null, PollIntervalMs, PollIntervalMs);
            lock (monitorLock) WatchDirectory();
        }

        public RuntimeBridgeState State
        {
            get { return state; }
        }

        public event Action<RuntimeBridgeState> Changed;

        void WatchDirectory()
        {
            if (!Directory.Exists(root))
            {
                CloseWatcher();
                return;
            }
            if (watcher != null) return;
            try
            {
                watcher = new FileSystemWatcher(root)
                {
                    NotifyFilter = NotifyFilters.FileName | NotifyFilters.LastWrite | NotifyFilters.Size,
                };
                watcher.Changed += FileChanged;
                watcher.Created += FileChanged;
                watcher.Deleted += FileChanged;
                watcher.Renamed += FileRenamed;
                watcher.Error += WatcherError;
                watcher.EnableRaisingEvents = true;
            }
            catch (IOException) { CloseWatcher(); }
            catch (UnauthorizedAccessException) { CloseWatcher(); }
            catch (ArgumentException) { CloseWatcher(); }
            catch (Win32Exception) { CloseWatcher(); }
        }

        void FileChanged(object sender, FileSystemEventArgs args)
        {
            if (IsStateFile(args.Name)) ScheduleRefresh();
        }

        void FileRenamed(object sender, RenamedEventArgs args)
        {
            if (IsStateFile(args.Name) || IsStateFile(args.OldName)) ScheduleRefresh();
        }

        static bool IsStateFile(string name)
        {
            return String.Equals(name, "status.json", StringComparison.OrdinalIgnoreCase)
                || String.Equals(name, "heartbeat.txt", StringComparison.OrdinalIgnoreCase);
        }

        void ScheduleRefresh()
        {
            lock (monitorLock)
                if (!disposed) signal.Change(35, Timeout.Infinite);
        }

        void WatcherError(object sender, ErrorEventArgs args)
        {
            lock (monitorLock)
            {
                if (watcher == sender) CloseWatcher();
                if (!disposed) signal.Change(35, Timeout.Infinite);
            }
        }

        void Refresh(object ignored)
        {
            RuntimeBridgeState next;
            Action<RuntimeBridgeState> listener;
            lock (monitorLock)
            {
                if (disposed) return;
                WatchDirectory();
                next = ReadState(root, DateTimeOffset.UtcNow);
                if (next.Fingerprint == state.Fingerprint) return;
                state = next;
                listener = Changed;
            }
            if (listener != null) listener(next);
        }

        void CloseWatcher()
        {
            if (watcher == null) return;
            watcher.Dispose();
            watcher = null;
        }

        public void Dispose()
        {
            lock (monitorLock)
            {
                if (disposed) return;
                disposed = true;
                shutdown.Cancel();
                CloseWatcher();
                periodic.Dispose();
                signal.Dispose();
            }
        }

        internal static RuntimeBridgeState ReadState(string root, DateTimeOffset now)
        {
            if (!Directory.Exists(root)) return new RuntimeBridgeState("runtime_missing");
            string heartbeat = ReadFile(Path.Combine(root, "heartbeat.txt"), 256);
            if (heartbeat == null) return new RuntimeBridgeState("heartbeat_missing");
            var parts = heartbeat.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
            long seconds, sequence;
            if (parts.Length != 3 || !SessionId.IsMatch(parts[0])
                || !Int64.TryParse(parts[1], NumberStyles.None, CultureInfo.InvariantCulture, out seconds)
                || !Int64.TryParse(parts[2], NumberStyles.None, CultureInfo.InvariantCulture, out sequence)
                || sequence < 1)
                return new RuntimeBridgeState("heartbeat_invalid");
            double age = now.ToUnixTimeMilliseconds() / 1000d - seconds;
            if (age > 6) return new RuntimeBridgeState("heartbeat_expired");
            if (age < -1) return new RuntimeBridgeState("heartbeat_invalid");

            string text = ReadFile(Path.Combine(root, "status.json"), StatusLimit);
            if (text == null) return new RuntimeBridgeState("status_missing");
            var snapshot = ParseObject(text, StatusLimit);
            if (snapshot == null) return new RuntimeBridgeState("status_invalid");
            if (!Object.Equals(Value(snapshot, "protocol"), 2)) return new RuntimeBridgeState("protocol_mismatch");
            if (!Object.Equals(Value(snapshot, "session"), parts[0])) return new RuntimeBridgeState("session_mismatch");
            return new RuntimeBridgeState(snapshot, text);
        }

        public Task<RuntimeResult> SendAsync(string cmd, object args)
        {
            Dictionary<string, object> arguments;
            if (!ValidateCommand(cmd, args, out arguments))
                return Task.FromResult(new RuntimeResult(false, "invalid_request"));
            var copiedArgs = new Dictionary<string, object>(arguments, StringComparer.Ordinal);
            CancellationToken cancel = shutdown.Token;
            var submitted = ReadState(root, DateTimeOffset.UtcNow);
            if (!submitted.connected || cancel.IsCancellationRequested)
                return Task.FromResult(new RuntimeResult(false, "offline"));
            Task waitTask = commands.WaitAsync(cancel);
            return Task.Run(() => SendCoreAsync(cmd, copiedArgs, submitted.Session, waitTask, cancel));
        }

        async Task<RuntimeResult> SendCoreAsync(string cmd, Dictionary<string, object> arguments,
            string submittedSession, Task waitTask, CancellationToken cancel)
        {
            try
            {
                await waitTask.ConfigureAwait(false);
            }
            catch (OperationCanceledException) { return new RuntimeResult(false, "offline"); }

            var issued = false;
            try
            {
                if (cancel.IsCancellationRequested) return new RuntimeResult(false, "offline");
                var current = ReadState(root, DateTimeOffset.UtcNow);
                if (!current.connected) return new RuntimeResult(false, "offline");
                if (current.Session != submittedSession) return new RuntimeResult(false, "session_mismatch");

                var inbox = Path.Combine(root, "inbox.json");
                var id = Guid.NewGuid().ToString("N");
                var session = current.Session;
                var request = new Dictionary<string, object>
                {
                    { "id", id }, { "session", session }, { "issued", DateTimeOffset.UtcNow.ToUnixTimeSeconds() },
                    { "cmd", cmd }, { "args", arguments },
                };
                try
                {
                    Disk.WriteAtomic(inbox, new JavaScriptSerializer().Serialize(request), false);
                }
                catch (IOException) { return new RuntimeResult(false, File.Exists(inbox) ? "busy" : "io_error"); }
                catch (UnauthorizedAccessException) { return new RuntimeResult(false, "io_error"); }
                issued = true;

                var ack = Path.Combine(root, "ack.json");
                var limit = AckTimeout(cmd);
                var stopwatch = Stopwatch.StartNew();
                while (stopwatch.ElapsedMilliseconds < limit)
                {
                    cancel.ThrowIfCancellationRequested();
                    var result = ReadAck(ack, id, session);
                    if (result != null) return result;
                    var remaining = limit - stopwatch.ElapsedMilliseconds;
                    if (remaining > 0) await Task.Delay((int)Math.Min(50, remaining), cancel).ConfigureAwait(false);
                }
                return new RuntimeResult(false, "timeout");
            }
            catch (OperationCanceledException) { return new RuntimeResult(false, issued ? "timeout" : "offline"); }
            finally { commands.Release(); }
        }

        internal static int AckTimeout(string cmd)
        {
            return LongCommands.Contains(cmd) ? LongAckTimeoutMs : AckTimeoutMs;
        }

        internal static RuntimeResult ReadAck(string path, string id, string session)
        {
            var ack = ParseObject(ReadFile(path, AckLimit), AckLimit);
            if (ack == null || !Object.Equals(Value(ack, "id"), id) || !Object.Equals(Value(ack, "session"), session))
                return null;
            var ok = Value(ack, "ok");
            var code = Value(ack, "code") as string;
            var at = Value(ack, "at");
            if (!(ok is bool) || code == null || !ResultCode.IsMatch(code) || !(at is int || at is long)
                || !(Value(ack, "message") is string)) return null;
            return new RuntimeResult((bool)ok, code, Value(ack, "data"));
        }

        static HashSet<string> ReadGuestRows(string path)
        {
            const string prefix = "window.SCCodexData = ";
            var rows = new HashSet<string>(StringComparer.Ordinal);
            if (String.IsNullOrEmpty(path) || !File.Exists(path)) return rows;
            string cacheKey = null;
            try
            {
                string fullPath = Path.GetFullPath(path);
                cacheKey = fullPath + "|" + File.GetLastWriteTimeUtc(fullPath).Ticks.ToString(CultureInfo.InvariantCulture);
                lock (GuestCacheLock)
                {
                    HashSet<string> cached;
                    if (GuestRowsCache.TryGetValue(cacheKey, out cached)) return cached;
                }
            }
            catch (Exception) { cacheKey = null; }

            var script = ReadFile(path, CodexLimit);
            if (script == null) return rows;
            script = script.Trim();
            if (!script.StartsWith(prefix, StringComparison.Ordinal) || !script.EndsWith(";", StringComparison.Ordinal))
                return rows;
            string cardsJson = script.Substring(prefix.Length, script.Length - prefix.Length - 1);
            var payload = ParseObject("{\"cards\":" + cardsJson + "}", CodexLimit);
            var cards = payload == null ? null : Value(payload, "cards") as object[];
            if (cards == null) return rows;
            foreach (var card in cards)
            {
                var entry = card as Dictionary<string, object>;
                var variants = entry == null ? null : Value(entry, "variants") as object[];
                if (variants == null) continue;
                foreach (var variant in variants)
                {
                    var item = variant as Dictionary<string, object>;
                    var row = item == null ? null : Value(item, "row") as string;
                    if (!String.IsNullOrEmpty(row)) rows.Add(row);
                }
            }
            if (cacheKey != null && rows.Count > 0)
            {
                lock (GuestCacheLock) GuestRowsCache[cacheKey] = rows;
            }
            return rows;
        }

        bool ValidateCommand(string cmd, object args, out Dictionary<string, object> arguments)
        {
            arguments = args as Dictionary<string, object>;
            if (arguments == null)
            {
                if (args != null) return false;
                arguments = new Dictionary<string, object>();
            }
            if (NoArguments.Contains(cmd)) return arguments.Count == 0;
            if (cmd == "refresh_appearance")
            {
                if (arguments.Count == 0) return true;
                return arguments.Count == 1 && RuntimeConfig.IsCompanion(Value(arguments, "id") as string);
            }
            if (cmd == "summon_guest")
            {
                if (!guestRows.Contains(Value(arguments, "row") as string)) return false;
                if (arguments.Count == 1) return true;
                var role = Value(arguments, "role") as string;
                return arguments.Count == 2 && (role == "ally" || role == "enemy" || role == "wild");
            }
            if (cmd == "dismiss_guest")
            {
                if (arguments.Count == 0) return true;
                if (arguments.Count != 1) return false;
                var slotId = Value(arguments, "id") as string;
                var guestRow = Value(arguments, "row") as string;
                return (slotId != null && GuestSlots.Contains(slotId))
                    || (guestRow != null && guestRows.Contains(guestRow));
            }
            if (cmd == "set_guest_combat")
            {
                if (!(Value(arguments, "fight") is bool)) return false;
                if (arguments.Count == 1) return true;
                var slotId = Value(arguments, "id") as string;
                return arguments.Count == 2 && slotId != null && GuestSlots.Contains(slotId);
            }
            if (cmd == "hold" && arguments.Count == 0) return true;
            var id = Value(arguments, "id") as string;
            if (!RuntimeConfig.IsCompanion(id)) return false;
            switch (cmd)
            {
                case "summon":
                    return arguments.Count == 1 || (arguments.Count == 2
                        && RuntimeConfig.IsForm(id, Value(arguments, "form") as string));
                case "dismiss":
                case "recall":
                case "hold":
                    return arguments.Count == 1;
                case "set_stance":
                    return arguments.Count == 2 && RuntimeConfig.IsStance(Value(arguments, "stance") as string);
                default:
                    return false;
            }
        }

        internal static string ReadFile(string path, int limit)
        {
            try { return Disk.Read(path, limit); }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
            catch (InvalidDataException) { return null; }
            catch (DecoderFallbackException) { return null; }
        }

        internal static Dictionary<string, object> ParseObject(string text, int limit)
        {
            if (String.IsNullOrEmpty(text)) return null;
            try
            {
                return new JavaScriptSerializer { MaxJsonLength = limit, RecursionLimit = 20 }
                    .DeserializeObject(text) as Dictionary<string, object>;
            }
            catch (ArgumentException) { return null; }
            catch (InvalidOperationException) { return null; }
        }

        internal static object Value(Dictionary<string, object> values, string key)
        {
            object value;
            return values.TryGetValue(key, out value) ? value : null;
        }
    }
}
