using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.WinForms;
using StellarBladeCompanions;

static class WebViewChecks
{
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer();
    static readonly string Session = "bcad0123bcad0123";
    static string runtime, version;
    static int seq;
    static bool success;
    static void Check(bool condition, string message) { if (!condition) throw new Exception(message); }
    static string Runtime(string file) { return Path.Combine(runtime, file); }
    static void Write(string file, object value) { Disk.WriteAtomic(Runtime(file), Json.Serialize(value)); }
    static void Pulse(int delta = 0)
    {
        Disk.WriteAtomic(Runtime("heartbeat.txt"), Session + " " + (DateTimeOffset.UtcNow.ToUnixTimeSeconds() + delta) + " " + ++seq + "\n");
    }
    static async Task Wait(Func<Task<bool>> condition)
    {
        var clock = Stopwatch.StartNew();
        while (clock.Elapsed.TotalSeconds < 12)
        {
            if (await condition()) return;
            await Task.Delay(35);
        }
        throw new Exception("Expected WebView state was not reached.");
    }
    static async Task Yes(WebView2 web, string code)
    {
        await Wait(async () => web.CoreWebView2 != null && await web.ExecuteScriptAsync("Boolean(" + code + ")") == "true");
    }
    static async Task<Dictionary<string, object>> Inbox(string name)
    {
        string inbox = Runtime("inbox.json");
        await Wait(() => Task.FromResult(File.Exists(inbox)));
        string processing = Runtime("inbox.processing.json");
        File.Move(inbox, processing);
        var cmd = Json.Deserialize<Dictionary<string, object>>(Disk.Read(processing, 65536));
        Check((string)cmd["cmd"] == name && (string)cmd["session"] == Session, "command envelope");
        return cmd;
    }
    static void Ack(Dictionary<string, object> cmd)
    {
        Write("ack.json", new { id = cmd["id"], session = Session, ok = true, code = "ok", message = "Completed.", at = DateTimeOffset.UtcNow.ToUnixTimeSeconds() });
        File.Delete(Runtime("inbox.processing.json"));
    }
    static object Status(bool active)
    {
        return new { protocol = 2, session = Session, build = version, flavor = "release",
            world = new { state = "playable" }, features = new { survival = false, scaling = false },
            companions = active ? new object[] { new { id = "raven", state = "following", distance = 340, form = "human" } } : new object[0] };
    }
    static async Task Exercise(Window form, WebView2 web, Timer heartbeat)
    {
        await Yes(web, "document.querySelector('.link[data-connected=true]')");
        form.HandlePageFailure(Microsoft.Web.WebView2.Core.CoreWebView2ProcessFailedKind.GpuProcessExited);
        form.HandlePageFailure(Microsoft.Web.WebView2.Core.CoreWebView2ProcessFailedKind.UtilityProcessExited);
        Console.WriteLine("window bounds: " + form.Bounds);
        Console.WriteLine(await web.ExecuteScriptAsync("JSON.stringify({acrylic:document.documentElement.dataset.acrylic,nativeDrag:document.documentElement.dataset.nativeDrag,viewport:[innerWidth,innerHeight],dpr:devicePixelRatio})"));
        var opened = form.Bounds;
        Check(!opened.IsEmpty && form.WindowState == FormWindowState.Normal, "initial native window");
        await web.ExecuteScriptAsync("document.querySelector('.unit[data-id=raven] .toggle').click()");
        var summon = await Inbox("summon");
        var args = (Dictionary<string, object>)summon["args"];
        Check((string)args["id"] == "raven", "validated summon");
        Write("status.json", Status(true));
        Ack(summon);
        await Yes(web, "document.querySelector('.unit[data-id=raven][data-on=\"1\"]')");
        await web.ExecuteScriptAsync("document.querySelector('[data-seg=follow] [data-value=far]').click()");
        var reload = await Inbox("reload_config");
        Check(Disk.Read(Runtime("config.json"), 16384).Contains("\"follow\":\"far\""), "config persisted before reload");
        Ack(reload);
        await Yes(web, "document.querySelector('#notice')?.textContent.includes('设置已同步。')");
        var previous = web;
        await form.RecreateBrowser();
        web = (WebView2)form.Controls[0];
        Check(previous.IsDisposed && previous != web, "recovery replaced the failed control");
        await Yes(web, "document.querySelector('.link[data-connected=true]')");
        heartbeat.Stop();
        Pulse(-8);
        await Yes(web, "document.querySelector('.link[data-connected=false]')");
        await web.ExecuteScriptAsync("chrome.webview.postMessage({v:1,type:'maximize',id:'test-max'})");
        await Wait(() => Task.FromResult(form.WindowState == FormWindowState.Maximized));
        await web.ExecuteScriptAsync("chrome.webview.postMessage({v:1,type:'maximize',id:'test-restore'})");
        await Wait(() => Task.FromResult(form.WindowState == FormWindowState.Normal));
        Check(form.Bounds == opened, "maximizing and restoring preserves bounds");
        success = true;
        await web.ExecuteScriptAsync("document.querySelector('[data-window=close]').click()");
    }
    [STAThread] static int Main(string[] args)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        if (args.Length != 1) throw new ArgumentException("Pass a writable directory for the isolated fixture.");
        string root = Path.Combine(Path.GetFullPath(args[0]), "sc-webview-" + Guid.NewGuid().ToString("N"));
        version = PackageStamp.Read(AppDomain.CurrentDomain.BaseDirectory);
        var game = Path.Combine(root, "game");
        var binaries = Path.Combine(game, "SB", "Binaries", "Win64");
        var loader = Path.Combine(binaries, "ue4ss");
        var mod = Path.Combine(loader, "Mods", "StellarCompanions");
        runtime = Path.Combine(mod, "Runtime");
        Directory.CreateDirectory(runtime);
        Directory.CreateDirectory(Path.Combine(mod, "Scripts"));
        foreach (var file in new[] { Path.Combine(binaries, "SB-Win64-Shipping.exe"), Path.Combine(binaries, "dwmapi.dll"),
            Path.Combine(loader, "UE4SS.dll"), Path.Combine(mod, "Scripts", "main.lua") }) File.WriteAllText(file, "");
        Disk.WriteAtomic(Path.Combine(mod, "version.json"), Json.Serialize(new { product = Game.ModName, version }));
        Environment.SetEnvironmentVariable("STELLAR_COMPANIONS_GAME", game);
        Write("status.json", Status(false));
        Pulse();
        var profile = Path.Combine(root, "profile");
        using (var form = new Window(profile))
        using (var heartbeat = new Timer { Interval = 2200 })
        using (var watchdog = new Timer { Interval = 30000 })
        {
            var web = (WebView2)form.Controls[0];
            heartbeat.Tick += (s, e) => Pulse();
            form.Shown += async (s, e) =>
            {
                try { await Exercise(form, web, heartbeat); }
                catch (Exception error) { Console.WriteLine(error); form.Close(); }
            };
            watchdog.Tick += (s, e) => { Console.WriteLine("WebView smoke test timed out."); form.Close(); };
            watchdog.Start();
            heartbeat.Start();
            Application.Run(form);
        }
        if (!success) return 1;
        var preferences = Preferences.Load(Path.Combine(profile, "settings-v2.json"), Json);
        Check(preferences.window != null && preferences.window.width >= WindowPlacement.MinimumWidth,
            "size persisted");
        Console.WriteLine("PASS: WinForms and WebView2, simulated v2 state, summon/ack, config/reload, heartbeat, maximize/restore, close and placement persistence.");
        return 0;
    }
}


