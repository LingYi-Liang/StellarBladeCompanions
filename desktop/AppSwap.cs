// Atomic in-place desktop assistant swap, version archive, and zip extraction.
// Modeled on PhantomGladiator's AppUpdate.cs (C# 5 / .NET Framework 4.8).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;

namespace StellarBladeCompanions
{
    static class AppSwap
    {
        const string BackupPrefix = ".sc-app-swap-";
        const string CompleteMarker = "StellarCompanionsAppSwapV1";

        public static void Apply(string from, string to)
        {
            from = Path.GetFullPath(from.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
            to = Path.GetFullPath(to.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
            if (String.Equals(from, to, StringComparison.OrdinalIgnoreCase)) return;
            var backup = Path.Combine(to, BackupPrefix + Guid.NewGuid().ToString("N"));
            var previous = Path.Combine(backup, "files");
            Directory.CreateDirectory(previous);
            var saved = new List<string>();
            var added = new List<string>();
            try
            {
                foreach (var source in Directory.GetFileSystemEntries(from))
                {
                    var name = Path.GetFileName(source);
                    if (name.StartsWith(BackupPrefix, StringComparison.Ordinal)) continue;
                    var target = Path.Combine(to, name);
                    if (Directory.Exists(target) || File.Exists(target))
                    {
                        MoveEntry(target, Path.Combine(previous, name));
                        saved.Add(name);
                    }
                    added.Add(target);
                    if (Directory.Exists(source)) CopyTree(source, target);
                    else CopyFile(source, target, false);
                }
                var marker = Path.Combine(backup, "marking");
                File.WriteAllText(marker, CompleteMarker);
                File.Move(marker, Path.Combine(backup, "complete"));
            }
            catch (Exception error)
            {
                var errors = new List<Exception> { error };
                foreach (var path in added)
                    try { RemoveEntry(path); } catch (Exception failure) { errors.Add(failure); }
                foreach (var name in saved)
                    try { MoveEntry(Path.Combine(previous, name), Path.Combine(to, name)); }
                    catch (Exception failure) { errors.Add(failure); }
                if (errors.Count > 1)
                    throw new IOException("Assistant update recovery was incomplete; backup preserved at " + backup,
                        new AggregateException(errors));
                try { RemoveEntry(backup); } catch (Exception) { }
                throw new IOException(error.Message, error);
            }
        }

        public static void Cleanup(string dir)
        {
            if (String.IsNullOrEmpty(dir) || !Directory.Exists(dir)) return;
            foreach (var path in Directory.GetDirectories(Path.GetFullPath(dir), BackupPrefix + "*"))
            {
                var name = Path.GetFileName(path);
                Guid id;
                if (!name.StartsWith(BackupPrefix, StringComparison.Ordinal) ||
                    !Guid.TryParseExact(name.Substring(BackupPrefix.Length), "N", out id)) continue;
                try
                {
                    if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) continue;
                    var marker = Path.Combine(path, "complete");
                    if (!File.Exists(marker) || File.ReadAllText(marker) != CompleteMarker) continue;
                    RemoveEntry(Path.Combine(path, "files"));
                    RemoveEntry(path);
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }

        internal static void CopyTree(string from, string to)
        {
            Directory.CreateDirectory(to);
            foreach (var dir in Directory.GetDirectories(from, "*", SearchOption.AllDirectories))
            {
                var rel = dir.Substring(from.Length + 1);
                if (rel.StartsWith(BackupPrefix, StringComparison.Ordinal)) continue;
                Directory.CreateDirectory(Path.Combine(to, rel));
            }
            foreach (var file in Directory.GetFiles(from, "*", SearchOption.AllDirectories))
            {
                var rel = file.Substring(from.Length + 1);
                if (rel.StartsWith(BackupPrefix, StringComparison.Ordinal)) continue;
                var dest = Path.Combine(to, rel);
                Directory.CreateDirectory(Path.GetDirectoryName(dest));
                CopyFile(file, dest, true);
            }
        }

        static void RetryIo(Action action)
        {
            const int attempts = 10;
            for (int attempt = 1; ; attempt++)
            {
                try
                {
                    action();
                    return;
                }
                catch (IOException)
                {
                    if (attempt >= attempts) throw;
                    Thread.Sleep(120);
                }
                catch (UnauthorizedAccessException)
                {
                    if (attempt >= attempts) throw;
                    Thread.Sleep(120);
                }
            }
        }

        static void CopyFile(string from, string to, bool overwrite)
        {
            RetryIo(() => File.Copy(from, to, overwrite));
        }

        internal static void RemoveEntry(string path)
        {
            RetryIo(() =>
            {
                if (Directory.Exists(path)) Directory.Delete(path, true);
                else if (File.Exists(path)) File.Delete(path);
            });
        }

        static void MoveEntry(string from, string to)
        {
            RetryIo(() =>
            {
                if (Directory.Exists(from)) Directory.Move(from, to);
                else File.Move(from, to);
            });
        }
    }

    sealed class LocalBundle
    {
        public string Version { get; set; }
        public string Root { get; set; }
        public bool IsSibling { get; set; }
    }

    static class VersionArchive
    {
        const string ExeName = "StellarBladeCompanions.exe";
        const int MaxBundleEntries = 1024;
        const long MaxBundleBytes = 128L * 1024 * 1024;

        public static string ReadBundleVersion(string folder)
        {
            if (String.IsNullOrEmpty(folder) || !Directory.Exists(folder)) return null;
            try
            {
                if ((File.GetAttributes(folder) & FileAttributes.ReparsePoint) != 0) return null;
                if (!File.Exists(Path.Combine(folder, ExeName))) return null;
                var appVer = PackageStamp.Read(folder);
                var modRoot = Path.Combine(folder, "mod", Game.ModName);
                var modVer = PackageStamp.Read(modRoot);
                if (appVer == null || modVer == null || appVer != modVer) return null;
                if (!File.Exists(Path.Combine(modRoot, "Scripts", "main.lua"))) return null;
                return appVer;
            }
            catch (Exception) { return null; }
        }

        static IEnumerable<LocalBundle> Discover(string appFolder, string dataFolder)
        {
            var results = new Dictionary<string, LocalBundle>(StringComparer.Ordinal);
            if (!String.IsNullOrEmpty(appFolder))
            {
                var trimmed = Path.GetFullPath(appFolder.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
                var parent = Path.GetDirectoryName(trimmed);
                var leaf = Path.GetFileName(trimmed);
                if (!String.IsNullOrEmpty(parent) && Directory.Exists(parent) &&
                    leaf.StartsWith(Game.ModName + "-", StringComparison.OrdinalIgnoreCase))
                {
                    foreach (var dir in Directory.GetDirectories(parent, Game.ModName + "-*"))
                    {
                        var ver = ReadBundleVersion(dir);
                        if (ver != null && !results.ContainsKey(ver))
                            results[ver] = new LocalBundle { Version = ver, Root = Path.GetFullPath(dir), IsSibling = true };
                    }
                }
            }
            if (!String.IsNullOrEmpty(dataFolder))
            {
                var store = Path.Combine(dataFolder, "versions");
                if (Directory.Exists(store))
                {
                    foreach (var dir in Directory.GetDirectories(store, Game.ModName + "-*"))
                    {
                        var ver = ReadBundleVersion(dir);
                        if (ver != null && !results.ContainsKey(ver))
                            results[ver] = new LocalBundle { Version = ver, Root = Path.GetFullPath(dir), IsSibling = false };
                    }
                }
            }
            return results.Values.OrderByDescending(item => item.Version,
                Comparer<string>.Create((a, b) => PackageStamp.CompareVersions(a, b)));
        }

        public static string[] ListLocalVersions(string appFolder, string dataFolder)
        {
            try { return Discover(appFolder, dataFolder).Select(item => item.Version).ToArray(); }
            catch (Exception) { return new string[0]; }
        }

        public static LocalBundle FindLocal(string appFolder, string dataFolder, string targetVersion)
        {
            var normalized = PackageStamp.NormalizeVersion(targetVersion);
            return Discover(appFolder, dataFolder).FirstOrDefault(item => item.Version == normalized);
        }

        public static void ArchiveCurrent(string appFolder, string dataFolder)
        {
            if (String.IsNullOrEmpty(appFolder) || String.IsNullOrEmpty(dataFolder)) return;
            var currentVersion = ReadBundleVersion(appFolder);
            if (currentVersion == null) return;
            var trimmed = Path.GetFullPath(appFolder.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
            if (Discover(appFolder, dataFolder).Any(item => item.Version == currentVersion
                && !String.Equals(item.Root, trimmed, StringComparison.OrdinalIgnoreCase))) return;
            var store = Path.Combine(dataFolder, "versions");
            Directory.CreateDirectory(store);
            var target = Path.Combine(store, Game.ModName + "-" + currentVersion);
            var stage = target + ".tmp-" + Guid.NewGuid().ToString("N");
            try
            {
                AppSwap.CopyTree(trimmed, stage);
                if (Directory.Exists(target)) Directory.Delete(target, true);
                Directory.Move(stage, target);
            }
            finally
            {
                if (Directory.Exists(stage)) try { Directory.Delete(stage, true); } catch (Exception) { }
            }
        }

        public static string UnpackFullArchive(byte[] archive, string stagingRoot, string expectedVersion)
        {
            expectedVersion = PackageStamp.NormalizeVersion(expectedVersion);
            if (Directory.Exists(stagingRoot)) Directory.Delete(stagingRoot, true);
            Directory.CreateDirectory(stagingRoot);
            var fullRoot = Path.GetFullPath(stagingRoot).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            using (var zip = new ZipArchive(new MemoryStream(archive), ZipArchiveMode.Read))
            {
                if (zip.Entries.Count > MaxBundleEntries)
                    throw new InvalidDataException("The release archive contains too many entries.");
                long total = 0;
                var buffer = new byte[16 * 1024];
                foreach (var entry in zip.Entries)
                {
                    var rel = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                    if (String.IsNullOrEmpty(rel) || Path.IsPathRooted(rel)) continue;
                    var dest = Path.GetFullPath(Path.Combine(stagingRoot, rel));
                    if (!dest.StartsWith(fullRoot, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("Unsafe path in release archive: " + entry.FullName);
                    if (entry.FullName.EndsWith("/", StringComparison.Ordinal) ||
                        entry.FullName.EndsWith("\\", StringComparison.Ordinal))
                    {
                        Directory.CreateDirectory(dest);
                        continue;
                    }
                    if (entry.Length > MaxBundleBytes || total + entry.Length > MaxBundleBytes)
                        throw new InvalidDataException("The expanded release archive is too large.");
                    Directory.CreateDirectory(Path.GetDirectoryName(dest));
                    using (var input = entry.Open())
                    using (var output = new FileStream(dest, FileMode.Create, FileAccess.Write))
                    {
                        int read;
                        while ((read = input.Read(buffer, 0, buffer.Length)) != 0)
                        {
                            total += read;
                            if (total > MaxBundleBytes)
                                throw new InvalidDataException("The expanded release archive is too large.");
                            output.Write(buffer, 0, read);
                        }
                    }
                }
            }
            foreach (var exe in Directory.GetFiles(stagingRoot, ExeName, SearchOption.AllDirectories))
            {
                var candidate = Path.GetDirectoryName(exe);
                if (ReadBundleVersion(candidate) == expectedVersion) return candidate;
            }
            throw new InvalidDataException("The downloaded package did not contain Stellar Companions " + expectedVersion + ".");
        }

        public static void TryUpdateDesktopShortcut(string currentExe, string targetFolder)
        {
            object shell = null;
            object shortcut = null;
            try
            {
                var desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                if (String.IsNullOrEmpty(desktop)) return;
                var link = Path.Combine(desktop, "Stellar Companions.lnk");
                if (!File.Exists(link)) return;
                var targetExe = Path.Combine(targetFolder, ExeName);
                var iconPath = Path.Combine(targetFolder, "ui", "assets", "stellar-blade.ico");
                if (!File.Exists(targetExe)) return;
                var shellType = Type.GetTypeFromProgID("WScript.Shell");
                if (shellType == null) return;
                shell = Activator.CreateInstance(shellType);
                shortcut = shellType.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { link });
                if (shortcut == null) return;
                var scType = shortcut.GetType();
                var existing = scType.InvokeMember("TargetPath", BindingFlags.GetProperty, null, shortcut, null) as string;
                if (!String.IsNullOrEmpty(existing) && !String.IsNullOrEmpty(currentExe) &&
                    !String.Equals(Path.GetFileName(existing), ExeName, StringComparison.OrdinalIgnoreCase))
                    return;
                scType.InvokeMember("TargetPath", BindingFlags.SetProperty, null, shortcut, new object[] { targetExe });
                scType.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, shortcut, new object[] { targetFolder });
                if (File.Exists(iconPath))
                    scType.InvokeMember("IconLocation", BindingFlags.SetProperty, null, shortcut, new object[] { iconPath + ",0" });
                scType.InvokeMember("Save", BindingFlags.InvokeMethod, null, shortcut, null);
            }
            catch (Exception) { }
            finally
            {
                if (shortcut != null && Marshal.IsComObject(shortcut)) Marshal.FinalReleaseComObject(shortcut);
                if (shell != null && Marshal.IsComObject(shell)) Marshal.FinalReleaseComObject(shell);
            }
        }

        public static void LaunchReplacement(string targetFolder, int waitPid)
        {
            var exe = Path.Combine(targetFolder, ExeName);
            Process.Start(new ProcessStartInfo(exe, "--wait-for " + waitPid)
            {
                UseShellExecute = false,
                WorkingDirectory = targetFolder,
            });
        }
    }
}
