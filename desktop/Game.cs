using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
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

        public HashSet<int> Processes()
        {
            var result = new HashSet<int>();
            foreach (var process in Process.GetProcessesByName(Shipping))
            {
                using (process)
                {
                    try
                    {
                        if (String.Equals(process.MainModule.FileName, Exe, StringComparison.OrdinalIgnoreCase))
                            result.Add(process.Id);
                    }
                    catch (System.ComponentModel.Win32Exception)
                    {
                        // A game run at higher integrity is detectable by name even when its path is inaccessible.
                        result.Add(process.Id);
                    }
                    catch (InvalidOperationException) { }
                }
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
                try
                {
                    if (replace && File.Exists(path))
                        File.Replace(staging, path, null);
                    else
                        File.Move(staging, path);
                }
                catch (FileNotFoundException)
                {
                    File.Move(staging, path);
                }
            }
            finally
            {
                if (File.Exists(staging)) File.Delete(staging);
            }
        }
    }
}

