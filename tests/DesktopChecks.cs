using System;
using System.Drawing;
using System.IO;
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
        string digest = new string('a', 64);
        string latest = "{\"tag_name\":\"v2.2.1\",\"assets\":[{\"name\":\"StellarCompanions-2.2.1-mod.zip\"," +
            "\"browser_download_url\":\"https://github.com/example/mod.zip\",\"digest\":\"sha256:" + digest + "\"}]}";
        var offer = UpdateClient.ParseOffer(latest, true);
        Check(offer.version == "2.2.1" && offer.sha256 == digest, "select and verify official mod asset");
        bool rejected = false;
        try { UpdateClient.ParseOffer(latest.Replace(digest, "bad"), true); }
        catch (InvalidDataException) { rejected = true; }
        Check(rejected, "invalid release digest is rejected");
        Console.WriteLine("Desktop checks passed (window fallback, placement, installer lifecycle, locked folders, backup recovery).");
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
        }
        finally
        {
            string prefix = Path.GetFullPath(Path.GetTempPath()).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
            if (sandbox.StartsWith(prefix + "sc-desktop-", StringComparison.OrdinalIgnoreCase))
                Directory.Delete(sandbox, true);
        }
    }
}
