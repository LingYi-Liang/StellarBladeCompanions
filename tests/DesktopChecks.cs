using System;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using StellarBladeCompanions;

static class DesktopChecks
{
    static void Check(bool condition, string name)
    {
        if (!condition) throw new Exception(name);
    }

    static void Main()
    {
        BackdropAndPlacement();
        Installation();
        VersioningAndSwap();
        string digest = new string('a', 64);
        string appDigest = new string('b', 64);
        string latest = "{\"tag_name\":\"v2.2.1\",\"assets\":[" +
            "{\"name\":\"StellarCompanions-Win64.zip\",\"browser_download_url\":\"https://github.com/example/StellarCompanions-Win64.zip\",\"digest\":\"sha256:" + appDigest + "\",\"size\":1800000}," +
            "{\"name\":\"StellarCompanions-Manual.zip\",\"browser_download_url\":\"https://github.com/example/StellarCompanions-Manual.zip\",\"digest\":\"sha256:" + digest + "\",\"size\":92000}," +
            "{\"name\":\"StellarCompanions-2.2.1-win64.zip\",\"browser_download_url\":\"https://github.com/example/win64.zip\",\"digest\":\"sha256:" + appDigest + "\",\"size\":1800000}," +
            "{\"name\":\"StellarCompanions-2.2.1-mod.zip\",\"browser_download_url\":\"https://github.com/example/mod.zip\",\"digest\":\"sha256:" + digest + "\",\"size\":90000}]}";
        var offer = UpdateClient.ParseOffer(latest, true);
        Check(offer.version == "2.2.1" && offer.sha256 == digest && offer.packageKind == "mod", "select and verify official mod asset");
        var appOffer = UpdateClient.ParseOffer(latest, true, true);
        Check(appOffer.version == "2.2.1" && appOffer.sha256 == appDigest && appOffer.packageKind == "app" && appOffer.urls.Count == 3,
            "select full win64 bundle with mirror URLs when preferFullApp is true");
        string customManifest = "{\"version\":\"2.3.3\",\"date\":\"2026-11-28T04:40:00+08:00\",\"size\":1820000," +
            "\"sha256\":\"" + appDigest + "\",\"downloads\":[{\"name\":\"cn1\",\"url\":\"https://ghfast.top/https://github.com/example/StellarCompanions-2.3.3-win64.zip\"}," +
            "{\"name\":\"github\",\"url\":\"https://github.com/example/StellarCompanions-2.3.3-win64.zip\"}],\"notes\":{\"zh\":[\"标题\",\"新增内容\",\"条目\"]}}";
        var parsedManifest = UpdateClient.ParseOffer(customManifest, false, true);
        Check(parsedManifest.version == "2.3.3" && parsedManifest.packageKind == "app" && parsedManifest.urls.Count == 2 && parsedManifest.notes != null,
            "parse structured latest.json manifest with downloads and notes");
        bool rejected = false;
        try { UpdateClient.ParseOffer(latest.Replace(digest, "bad"), true); }
        catch (InvalidDataException) { rejected = true; }
        Check(rejected, "invalid release digest is rejected");
        Console.WriteLine("Desktop checks passed (window fallback, placement, beta versioning, app swap, installer lifecycle, locked folders, backup recovery).");
    }

    static void BackdropAndPlacement()
    {
        int calls = 0;
        Func<int> enable = () => { calls++; return 0; };
        Check(!WindowChrome.TryBackdrop(19045, false, enable), "Windows 10 uses the CSS backdrop");
        Check(!WindowChrome.TryBackdrop(22000, false, enable), "Windows 11 without the API uses the CSS backdrop");
        Check(!WindowChrome.TryBackdrop(22621, true, enable) && calls == 0, "high contrast uses the CSS backdrop");
        Check(WindowChrome.TryBackdrop(22621, false, enable) && calls == 1, "successful Acrylic");
        Check(!WindowChrome.TryBackdrop(22621, false, () => unchecked((int)0x80070057)), "failed HRESULT uses the CSS backdrop");
        Check(!WindowChrome.TryBackdrop(22621, false, () => { throw new EntryPointNotFoundException(); }), "missing Acrylic API");

        var standard = new WindowPlacement { width = 1180, height = 760 };
        var screen = new Rectangle(0, 0, 1920, 1080);
        Check(standard.Fit(screen, 96, true) == new Rectangle(370, 160, 1180, 760), "default size and centering");
        var saved = new WindowPlacement { x = 1800, y = -1000, width = 500, height = 300 };
        Check(saved.Fit(screen, 120, false) == new Rectangle(695, 0, 1225, 800), "minimum size, DPI and on-screen restore");
    }

    static void Bundle(string directory, string version)
    {
        Directory.CreateDirectory(Path.Combine(directory, "Scripts"));
        File.WriteAllText(Path.Combine(directory, "Scripts", "main.lua"), "-- offline package fixture");
        File.WriteAllText(Path.Combine(directory, "version.json"),
            "{\"product\":\"StellarCompanions\",\"version\":\"" + version + "\"}");
    }

    static void Installation()
    {
        var sandbox = Path.GetFullPath(Path.Combine(Path.GetTempPath(), "sc-desktop-" + Guid.NewGuid().ToString("N")));
        Directory.CreateDirectory(sandbox);
        try
        {
            var fakeGame = Path.Combine(sandbox, "fake-game");
            var binaries = Path.Combine(fakeGame, "SB", "Binaries", "Win64");
            var loader = Path.Combine(binaries, "ue4ss");
            var mods = Path.Combine(loader, "Mods");
            Directory.CreateDirectory(mods);
            foreach (var file in new[] { Path.Combine(binaries, Game.Shipping + ".exe"), Path.Combine(binaries, "dwmapi.dll"),
                Path.Combine(loader, "UE4SS.dll") }) File.WriteAllText(file, "");
            var modsFile = Path.Combine(mods, "mods.txt");
            File.WriteAllText(modsFile, "OtherMod : 1\r\nStellarCompanions : 0\r\n", new UTF8Encoding(true));
            var game = Game.FromPath(fakeGame);
            Check(game != null && game.LoaderRoot == loader, "game and loader discovery");
            var first = Path.Combine(sandbox, "first");
            var second = Path.Combine(sandbox, "second");
            Bundle(first, "2.0.0");
            Bundle(second, "2.0.1");

            Installer.InstallBundled(game, first, "2.0.0");
            Check(PackageStamp.ReadInstalled(game.ModRoot) == "2.0.0", "install");
            var oldScripts = Path.Combine(game.ModRoot, "Scripts");
            File.WriteAllText(Path.Combine(oldScripts, "main.lua"),
                "local BUILD_FLAVOR = \"release\"\nlocal BUILD_VERSION = \"2.0.0\"\nlocal C = require(\"sc_companions\")");
            File.WriteAllText(Path.Combine(oldScripts, "sc_companions.lua"), "return {}");
            File.WriteAllText(Path.Combine(oldScripts, "sc_bridge.lua"), "return {}");
            File.WriteAllText(Path.Combine(game.ModRoot, "version.json"),
                "{\"version\":\"2.0.0\",\"build\":\"release\",\"git\":\"5ffb853\",\"deployedAt\":\"2026-11-27T10:05:56+00:00\"}");
            Check(PackageStamp.ReadInstalled(game.ModRoot) == "2.0.0", "recognize pre-product local deployment");
            var registration = File.ReadAllBytes(modsFile);
            Check(registration[0] == 239 && File.ReadAllText(modsFile) == "OtherMod : 1\r\nStellarCompanions : 1\r\n",
                "activate the mod and preserve other registrations");
            string config = Path.Combine(game.RuntimeRoot, "config.json");
            string squad = Path.Combine(game.RuntimeRoot, "squad.json");
            string heartbeat = Path.Combine(game.RuntimeRoot, "heartbeat.txt");
            File.WriteAllText(config, "{\"restore_squad\":false}");
            File.WriteAllText(squad, "{\"active\":{\"tachy\":true}}");
            File.WriteAllText(heartbeat, "an old session");
            Installer.InstallBundled(game, second, "2.0.1");
            Check(PackageStamp.ReadInstalled(game.ModRoot) == "2.0.1" && Installer.RollbackVersion(game) == "2.0.0", "update and backup");
            Check(File.ReadAllText(config).Contains("false") && File.Exists(squad) && !File.Exists(heartbeat), "update preserves user settings");
            File.WriteAllText(config, "{\"restore_squad\":true}");
            Installer.Rollback(game);
            Check(PackageStamp.ReadInstalled(game.ModRoot) == "2.0.0" && File.ReadAllText(config).Contains("true"), "rollback keeps latest settings");
            Installer.Uninstall(game);
            Check(!game.ModInstalled && Installer.RollbackVersion(game) == "2.0.0", "uninstall remains reversible");
            Installer.InstallBundled(game, second, "2.0.1");
            Check(File.ReadAllText(config).Contains("true") && File.Exists(squad), "reinstall restores saved settings");

            // A live Runtime watcher stops Windows from moving the mod folder. The
            // blocked uninstall must keep both the installation and its backup.
            using (new RuntimeBridge(game.RuntimeRoot, Path.Combine(sandbox, "no-codex.js")))
            {
                bool blocked = false;
                try { Installer.Uninstall(game); }
                catch (IOException) { blocked = true; }
                catch (UnauthorizedAccessException) { blocked = true; }
                Check(blocked && game.ModInstalled && PackageStamp.ReadInstalled(game.ModRoot) == "2.0.1"
                    && Installer.RollbackVersion(game) == "2.0.0", "a blocked uninstall keeps the installation and its backup");
            }

            // A handle released within a second delays the move instead of failing it.
            var holder = new FileStream(Path.Combine(game.ModRoot, "version.json"), FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete);
            var release = Task.Run(() => { Thread.Sleep(300); holder.Dispose(); });
            Installer.Uninstall(game);
            release.Wait();
            Check(!game.ModInstalled && Installer.RollbackVersion(game) == "2.0.1", "a briefly held file does not fail an uninstall");
            Check(File.ReadAllText(modsFile) == "OtherMod : 1\r\n" && File.ReadAllBytes(modsFile)[0] == 239,
                "uninstall removes only the mod registration and preserves the BOM");

            // A backup set aside by an interrupted replacement is restored by the next operation.
            var work = Path.Combine(loader, ".StellarCompanions-install");
            Directory.Move(Path.Combine(work, "previous"), Path.Combine(work, "retired"));
            Check(Installer.RollbackVersion(game) == "2.0.1", "a set-aside backup stays available for rollback");
            Installer.InstallBundled(game, second, "2.0.1");
            Check(game.ModInstalled && Directory.Exists(Path.Combine(work, "previous"))
                && !Directory.Exists(Path.Combine(work, "retired")) && File.ReadAllText(config).Contains("true"),
                "a set-aside backup is restored with its settings");

            // Explicit downgrade installation (for multi-version rollback) replaces 2.0.1 with 2.0.0 while preserving settings.
            Installer.InstallBundled(game, first, "2.0.0", true);
            Check(PackageStamp.ReadInstalled(game.ModRoot) == "2.0.0" && File.ReadAllText(config).Contains("true"),
                "explicit version rollback installs older bundle while keeping settings");
        }
        finally
        {
            string prefix = Path.GetFullPath(Path.GetTempPath()).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            if (sandbox.StartsWith(prefix + "sc-desktop-", StringComparison.OrdinalIgnoreCase))
                Directory.Delete(sandbox, true);
        }
    }

    static void FullBundle(string folder, string version)
    {
        Directory.CreateDirectory(Path.Combine(folder, "ui"));
        File.WriteAllText(Path.Combine(folder, "StellarBladeCompanions.exe"), "stub-" + version);
        File.WriteAllText(Path.Combine(folder, "ui", "index.html"), "<html>" + version + "</html>");
        File.WriteAllText(Path.Combine(folder, "version.json"),
            "{\"product\":\"StellarCompanions\",\"version\":\"" + version + "\"}");
        Bundle(Path.Combine(folder, "mod", "StellarCompanions"), version);
    }

    static void VersioningAndSwap()
    {
        Check(!PackageStamp.IsBeta("2.3.3") && PackageStamp.IsBeta("2.3.3-beta-1"), "beta detection");
        Check(PackageStamp.NormalizeVersion("2.3.3-beta-2") == "2.3.3-beta-2", "beta normalization");
        Check(PackageStamp.CompareVersions("2.3.2", "2.3.3-beta-1") < 0, "2.3.2 < 2.3.3-beta-1");
        Check(PackageStamp.CompareVersions("2.3.3-beta-1", "2.3.3-beta-2") < 0, "beta-1 < beta-2");
        Check(PackageStamp.CompareVersions("2.3.3-beta-2", "2.3.3") < 0, "beta-2 < 2.3.3 stable");
        Check(PackageStamp.CompareVersions("2.3.3", "2.3.3") == 0, "equal versions");

        var sandbox = Path.GetFullPath(Path.Combine(Path.GetTempPath(), "sc-swap-" + Guid.NewGuid().ToString("N")));
        Directory.CreateDirectory(sandbox);
        try
        {
            var releases = Path.Combine(sandbox, "releases");
            var app232 = Path.Combine(releases, "StellarCompanions-2.3.2");
            var app233 = Path.Combine(releases, "StellarCompanions-2.3.3");
            var dataDir = Path.Combine(sandbox, "data");
            FullBundle(app232, "2.3.2");
            FullBundle(app233, "2.3.3");

            var locals = VersionArchive.ListLocalVersions(app233, dataDir);
            Check(locals.Length == 2 && locals[0] == "2.3.3" && locals[1] == "2.3.2", "discover sibling bundles sorted newest-first");

            var standalone = Path.Combine(sandbox, "standalone-install");
            FullBundle(standalone, "2.3.2");
            VersionArchive.ArchiveCurrent(standalone, dataDir);
            Check(VersionArchive.FindLocal(standalone, dataDir, "2.3.2") != null, "archive standalone install before swap");

            // Even when the user's folder is itself named StellarCompanions-2.3.3 (no other sibling copies),
            // ArchiveCurrent must copy it into dataDir\versions before an in-place AppSwap overwrites it.
            var singleNamed = Path.Combine(sandbox, "single-folder", "StellarCompanions-2.3.3");
            var singleData = Path.Combine(sandbox, "single-data");
            FullBundle(singleNamed, "2.3.3");
            VersionArchive.ArchiveCurrent(singleNamed, singleData);
            Check(Directory.Exists(Path.Combine(singleData, "versions", "StellarCompanions-2.3.3")),
                "ArchiveCurrent must not self-match the active StellarCompanions-x.y.z folder");

            byte[] zipBytes;
            using (var ms = new MemoryStream())
            {
                using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, true))
                {
                    foreach (var file in Directory.GetFiles(app233, "*", SearchOption.AllDirectories))
                    {
                        var rel = "StellarCompanions-2.3.3/" + file.Substring(app233.Length + 1).Replace('\\', '/');
                        var entry = zip.CreateEntry(rel);
                        using (var output = entry.Open())
                        using (var input = File.OpenRead(file))
                            input.CopyTo(output);
                    }
                }
                zipBytes = ms.ToArray();
            }

            var unpacked = VersionArchive.UnpackFullArchive(zipBytes, Path.Combine(sandbox, "stage"), "2.3.3");
            AppSwap.Apply(unpacked, standalone);
            Check(VersionArchive.ReadBundleVersion(standalone) == "2.3.3", "AppSwap updated standalone install to 2.3.3");
            Check(Directory.GetDirectories(standalone, ".sc-app-swap-*").Length == 1, "AppSwap left completed backup before restart");
            AppSwap.Cleanup(standalone);
            Check(Directory.GetDirectories(standalone, ".sc-app-swap-*").Length == 0, "AppSwap.Cleanup removed completed backup");
        }
        finally
        {
            if (Directory.Exists(sandbox)) Directory.Delete(sandbox, true);
        }
    }
}
