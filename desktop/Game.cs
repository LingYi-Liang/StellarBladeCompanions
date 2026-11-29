using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Win32;

namespace StellarBladeCompanions
{
    sealed class Game
    {
        public const string ModName = "StellarCompanions";
        public const string Shipping = "SB-Win64-Shipping";
        public readonly string Root;
        public readonly string Binaries;

        Game(string root, string binaries)
        {
            Root = root;
            Binaries = binaries;
        }

        public string Exe { get { return Path.Combine(Binaries, Shipping + ".exe"); } }

        public string LoaderRoot
        {
            get
            {
                if (!File.Exists(Path.Combine(Binaries, "dwmapi.dll"))) return null;
                string split = Path.Combine(Binaries, "ue4ss");
                if (File.Exists(Path.Combine(split, "UE4SS.dll"))) return split;
                if (File.Exists(Path.Combine(Binaries, "UE4SS.dll"))) return Binaries;
                return null;
            }
        }

        public string ModRoot
        {
            get
            {
                var loader = LoaderRoot;
                return loader == null ? null : Path.Combine(loader, "Mods", ModName);
            }
        }

        public string RuntimeRoot
        {
            get
            {
                var mod = ModRoot;
                return mod == null ? null : Path.Combine(mod, "Runtime");
            }
        }

        public bool ModInstalled
        {
            get
            {
                var mod = ModRoot;
                return mod != null && File.Exists(Path.Combine(mod, "Scripts", "main.lua"));
            }
        }

        const int ProcessQueryLimitedInformation = 0x1000;
        const int ErrorAccessDenied = 5;
        const uint StillActive = 259;
        readonly object processCacheLock = new object();
        HashSet<int> cachedPids = new HashSet<int>();
        int lastFullScanTick;
        bool hasScannedProcesses;

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr OpenProcess(int desiredAccess, bool inheritHandle, int processId);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        static extern bool QueryFullProcessImageNameW(IntPtr process, int flags, StringBuilder exeName, ref int size);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetExitCodeProcess(IntPtr process, out uint exitCode);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool CloseHandle(IntPtr handle);

        bool MatchesRunningGame(int pid, bool requireActiveCheck)
        {
            IntPtr handle = OpenProcess(ProcessQueryLimitedInformation, false, pid);
            if (handle == IntPtr.Zero)
                return !requireActiveCheck && Marshal.GetLastWin32Error() == ErrorAccessDenied;
            try
            {
                if (requireActiveCheck)
                {
                    uint code;
                    if (!GetExitCodeProcess(handle, out code) || code != StillActive)
                        return false;
                }
                var buffer = new StringBuilder(1024);
                int capacity = buffer.Capacity;
                if (!QueryFullProcessImageNameW(handle, 0, buffer, ref capacity))
                    return !requireActiveCheck;
                return String.Equals(buffer.ToString(0, capacity), Exe, StringComparison.OrdinalIgnoreCase);
            }
            finally
            {
                CloseHandle(handle);
            }
        }

        public HashSet<int> Processes(bool forceFresh = false)
        {
            int now = Environment.TickCount;
            if (!forceFresh)
            {
                lock (processCacheLock)
                {
                    if (hasScannedProcesses)
                    {
                        uint ttl = cachedPids.Count > 0 ? 3000u : 1500u;
                        if (unchecked((uint)(now - lastFullScanTick)) < ttl)
                        {
                            if (cachedPids.Count == 0) return new HashSet<int>();
                            var stillRunning = new HashSet<int>();
                            foreach (int pid in cachedPids)
                            {
                                if (MatchesRunningGame(pid, true)) stillRunning.Add(pid);
                            }
                            if (stillRunning.Count > 0)
                            {
                                cachedPids = stillRunning;
                                return new HashSet<int>(stillRunning);
                            }
                        }
                    }
                }
            }

            var result = new HashSet<int>();
            Process[] processes = null;
            try { processes = Process.GetProcessesByName(Shipping); }
            catch (InvalidOperationException) { }
            catch (System.ComponentModel.Win32Exception) { }
            if (processes != null)
            {
                foreach (var process in processes)
                {
                    using (process)
                    {
                        try
                        {
                            if (MatchesRunningGame(process.Id, false))
                                result.Add(process.Id);
                        }
                        catch (InvalidOperationException) { }
                        catch (System.ComponentModel.Win32Exception) { }
                    }
                }
            }
            lock (processCacheLock)
            {
                cachedPids = new HashSet<int>(result);
                lastFullScanTick = now;
                hasScannedProcesses = true;
            }
            return result;
        }

        public static Game FromPath(string path)
        {
            if (String.IsNullOrWhiteSpace(path)) return null;
            try
            {
                var root = Path.GetFullPath(path.Trim());
                var binaries = Path.Combine(root, "SB", "Binaries", "Win64");
                if (File.Exists(Path.Combine(binaries, Shipping + ".exe"))) return new Game(root, binaries);
                if (!File.Exists(Path.Combine(root, Shipping + ".exe"))) return null;
                var win = new DirectoryInfo(root);
                var binariesParent = win.Parent;
                var sb = binariesParent == null ? null : binariesParent.Parent;
                if (sb != null && sb.Parent != null &&
                    String.Equals(win.Name, "Win64", StringComparison.OrdinalIgnoreCase) &&
                    String.Equals(binariesParent.Name, "Binaries", StringComparison.OrdinalIgnoreCase) &&
                    String.Equals(sb.Name, "SB", StringComparison.OrdinalIgnoreCase))
                    return new Game(sb.Parent.FullName, root);
                return null;
            }
            catch (ArgumentException) { return null; }
            catch (NotSupportedException) { return null; }
            catch (PathTooLongException) { return null; }
        }

        public static Game Detect()
        {
            var roots = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            using (var steamUser = Registry.CurrentUser.OpenSubKey(@"Software\Valve\Steam"))
            {
                if (steamUser != null)
                {
                    var steamPath = steamUser.GetValue("SteamPath") as string;
                    if (!String.IsNullOrWhiteSpace(steamPath)) roots.Add(steamPath);
                }
            }
            using (var steamMachine = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\WOW6432Node\Valve\Steam"))
            {
                if (steamMachine != null)
                {
                    var steamPath = steamMachine.GetValue("InstallPath") as string;
                    if (!String.IsNullOrWhiteSpace(steamPath)) roots.Add(steamPath);
                }
            }
            var defaultRoot = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Steam");
            if (Directory.Exists(defaultRoot)) roots.Add(defaultRoot);
            foreach (var steam in roots.ToArray())
            {
                var libraries = Path.Combine(steam, "steamapps", "libraryfolders.vdf");
                if (!File.Exists(libraries)) continue;
                try
                {
                    foreach (Match entry in Regex.Matches(File.ReadAllText(libraries), "\"path\"\\s*\"([^\"]+)\""))
                        roots.Add(entry.Groups[1].Value.Replace(@"\\", @"\"));
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
            foreach (var steam in roots)
            {
                var game = FromPath(Path.Combine(steam, "steamapps", "common", "StellarBlade"));
                if (game != null) return game;
            }
            return null;
        }
    }

    static class Disk
    {
        static readonly Encoding Utf8 = new UTF8Encoding(false, true);

        public static string Read(string path, int maxBytes)
        {
            using (var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                if (input.Length > maxBytes) throw new InvalidDataException("A data file is larger than expected.");
                using (var reader = new StreamReader(input, Utf8))
                    return reader.ReadToEnd();
            }
        }

        public static void WriteAtomic(string path, string contents, bool replace = true)
        {
            var folder = Path.GetDirectoryName(path);
            Directory.CreateDirectory(folder);
            var staging = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                File.WriteAllText(staging, contents, Utf8);
                int attempts = replace ? 5 : 1;
                for (int attempt = 1; ; attempt++)
                {
                    try
                    {
                        if (replace && File.Exists(path))
                            File.Replace(staging, path, null);
                        else
                            File.Move(staging, path);
                        break;
                    }
                    catch (FileNotFoundException)
                    {
                        File.Move(staging, path);
                        break;
                    }
                    catch (IOException)
                    {
                        if (attempt >= attempts) throw;
                        Thread.Sleep(50);
                    }
                    catch (UnauthorizedAccessException)
                    {
                        if (attempt >= attempts) throw;
                        Thread.Sleep(50);
                    }
                }
            }
            finally
            {
                try { if (File.Exists(staging)) File.Delete(staging); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
    }
}

