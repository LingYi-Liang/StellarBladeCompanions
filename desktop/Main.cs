// WinForms/WebView2 entry point. Only the packaged page can call the versioned host API.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Linq;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace StellarBladeCompanions
{
    sealed class Preferences
    {
        public string gamePath { get; set; }
        public string language { get; set; }
        public string lastSyncedAppVersion { get; set; }
        public WindowPlacement window { get; set; }

        public static Preferences Load(string path, JavaScriptSerializer json)
        {
            Preferences result = null;
            try { result = json.Deserialize<Preferences>(Disk.Read(path, 128 * 1024)); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            catch (ArgumentException) { }
            catch (InvalidOperationException) { }
            result = result ?? new Preferences();
            if (result.language != "en" && result.language != "zh")
            {
                string zone = TimeZoneInfo.Local.Id;
                result.language = new[] { "China Standard Time", "Taipei Standard Time", "Singapore Standard Time",
                    "Asia/Shanghai", "Asia/Hong_Kong", "Asia/Macau", "Asia/Taipei", "Asia/Singapore", "Asia/Urumqi" }
                    .Contains(zone, StringComparer.OrdinalIgnoreCase) ? "zh" : "en";
            }
            return result;
        }
    }

    sealed class Window : Form
    {
        const int WireVersion = 1;
        const int CaptionStyle = 0x00C00000;
        const string Host = "stellar-companions.local";
        const string Page = "https://" + Host + "/index.html";
        readonly JavaScriptSerializer json = new JavaScriptSerializer { MaxJsonLength = 1024 * 1024, RecursionLimit = 32 };
        WebView2 web = new WebView2();
        bool recoveringBrowser;
        CoreWebView2Environment browserEnvironment;
        CoreWebView2 pageCore;
        readonly System.Windows.Forms.Timer installPoll = new System.Windows.Forms.Timer { Interval = 1000 };
        readonly string appFolder = AppDomain.CurrentDomain.BaseDirectory;
        readonly Icon productIcon;
        readonly string dataFolder, settingsPath, payload, version;
        readonly Preferences preferences;
        readonly UpdateClient updates;
        readonly NoticeWindow notices;
        Game game;
        HashSet<int> gameProcesses = new HashSet<int>();
        RuntimeNoticeFeed noticeFeed = new RuntimeNoticeFeed();
        RuntimeBridge bridge;
        Dictionary<string, object> config;
        string[] cachedLocalVersions = new string[0];
        string installedVersion, rollbackVersion, runtimePath, lastPush, diagnostic;
        bool installed, loaderFound, gameRunning, pageReady, acrylic, nativeDrag, installBusy, configBusy, dialogBusy, autoSyncAttempted, pollingInstall, closing;
        int localVerSeq;
        Rectangle lastNormal;
        int lastNormalDpi = 96;

        public Window(string dataFolder)
        {
            this.dataFolder = dataFolder;
            settingsPath = Path.Combine(dataFolder, "settings-v2.json");
            payload = Path.Combine(appFolder, "mod", Game.ModName);
            version = PackageStamp.Read(appFolder);
            if (version == null) throw new InvalidDataException("version.json");
            string savedPreferences = File.Exists(settingsPath) ? settingsPath : Path.Combine(dataFolder, "settings.json");
            preferences = Preferences.Load(savedPreferences, json);
            string feedFile = Path.Combine(appFolder, "update-url.txt");
            updates = new UpdateClient(File.Exists(feedFile) ? Disk.Read(feedFile, 4096).Trim() : UpdateClient.OfficialFeed);
            string forcedGame = Environment.GetEnvironmentVariable("STELLAR_COMPANIONS_GAME");
            game = String.IsNullOrWhiteSpace(forcedGame)
                ? Game.FromPath(preferences.gamePath) ?? Game.Detect()
                : Game.FromPath(forcedGame);
            notices = new NoticeWindow(ForegroundGame);

            Text = "Stellar Companions";
            productIcon = new Icon(Path.Combine(appFolder, "ui", "assets", "stellar-blade.ico"));
            Icon = productIcon;
            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.Sizable;
            StartPosition = FormStartPosition.Manual;
            BackColor = WindowChrome.Fallback;
            web.DefaultBackgroundColor = WindowChrome.Fallback;
            web.Dock = DockStyle.Fill;
            Controls.Add(web);
            RestorePlacement();
            installPoll.Tick += (sender, args) => PollInstallStateAsync();
        }

        void RestorePlacement()
        {
            var placement = preferences.window;
            var screen = Screen.PrimaryScreen;
            bool center = placement == null;
            if (placement != null)
            {
                var point = new Point(placement.x, placement.y);
                foreach (var candidate in Screen.AllScreens)
                    if (candidate.Bounds.Contains(point)) { screen = candidate; break; }
            }
            else
            {
                placement = new WindowPlacement { width = WindowPlacement.DefaultWidth, height = WindowPlacement.DefaultHeight };
            }
            lastNormalDpi = WindowChrome.Dpi(screen);
            UpdateMinimum(lastNormalDpi);
            Bounds = placement.Fit(screen.WorkingArea, lastNormalDpi, center);
            lastNormal = Bounds;
            if (placement.maximized) WindowState = FormWindowState.Maximized;
        }

        void UpdateMinimum(int dpi)
        {
            MinimumSize = new Size(WindowPlacement.Scale(WindowPlacement.MinimumWidth, dpi),
                WindowPlacement.Scale(WindowPlacement.MinimumHeight, dpi));
        }

        protected override CreateParams CreateParams
        {
            get
            {
                // Keep sizing and system commands. Removing WS_CAPTION here
                // also keeps WinForms' client-to-window size calculations correct.
                var parameters = base.CreateParams;
                parameters.Style &= ~CaptionStyle;
                return parameters;
            }
        }

        protected override void WndProc(ref Message message)
        {
            if (WindowChrome.HasCustomFrame(message))
            {
                var proposed = WindowChrome.ProposedFrame(message);
                base.WndProc(ref message);
                WindowChrome.RemoveCaption(ref message, proposed);
                return;
            }
            base.WndProc(ref message);
        }

        protected override void OnDpiChanged(DpiChangedEventArgs args)
        {
            UpdateMinimum(args.DeviceDpiNew);
            base.OnDpiChanged(args);
            TrackNormalBounds();
        }

        protected override void OnResize(EventArgs args) { base.OnResize(args); TrackNormalBounds(); }
        protected override void OnMove(EventArgs args) { base.OnMove(args); TrackNormalBounds(); }

        void TrackNormalBounds()
        {
            if (IsHandleCreated && WindowState == FormWindowState.Normal)
            {
                lastNormal = Bounds;
                lastNormalDpi = DeviceDpi;
            }
        }

        protected override async void OnLoad(EventArgs args)
        {
            base.OnLoad(args);
            await InitializePage();
        }

        async Task InitializePage()
        {
            try
            {
                UpdateMinimum(DeviceDpi);
                ApplyBackdrop();
                CoreWebView2Environment environment = null;
                for (int attempt = 1; ; attempt++)
                {
                    try
                    {
                        environment = await CoreWebView2Environment.CreateAsync(null, Path.Combine(dataFolder, "WebView2"));
                        await web.EnsureCoreWebView2Async(environment);
                        break;
                    }
                    catch (WebView2RuntimeNotFoundException) { throw; }
                    catch (Exception)
                    {
                        if (closing || IsDisposed || attempt >= 5) throw;
                    }
                    await Task.Delay(250);
                }
                if (closing || IsDisposed) return;
                var core = web.CoreWebView2;
                pageCore = core;
                browserEnvironment = environment;
                environment.BrowserProcessExited += BrowserExited;
                core.SetVirtualHostNameToFolderMapping(Host, Path.Combine(appFolder, "ui"), CoreWebView2HostResourceAccessKind.Deny);
                core.Settings.AreDevToolsEnabled = DevToolsEnabled();
                core.Settings.AreDefaultContextMenusEnabled = false;
                core.Settings.IsStatusBarEnabled = false;
                core.Settings.IsZoomControlEnabled = false;
                try
                {
                    // Reload, print, find and similar browser shortcuts have no place in the app.
                    // Text editing shortcuts stay available; DevTools keeps F12 for diagnostics.
                    core.Settings.AreBrowserAcceleratorKeysEnabled = DevToolsEnabled();
                }
                catch (NotImplementedException) { }
                catch (NotSupportedException) { }
                catch (System.Runtime.InteropServices.COMException) { }
                try
                {
                    core.Settings.IsNonClientRegionSupportEnabled = true;
                    nativeDrag = true;
                }
                catch (NotImplementedException) { nativeDrag = false; }
                catch (NotSupportedException) { nativeDrag = false; }
                catch (System.Runtime.InteropServices.COMException) { nativeDrag = false; }
                core.NewWindowRequested += (sender, e) => e.Handled = true;
                core.NavigationStarting += (sender, e) =>
                {
                    e.Cancel = !String.Equals(e.Uri, Page, StringComparison.Ordinal);
                    if (!e.Cancel) { pageReady = false; lastPush = null; }
                };
                core.FrameNavigationStarting += (sender, e) => e.Cancel = true;
                core.WebMessageReceived += Receive;
                core.ProcessFailed += PageProcessFailed;
                RefreshInstallState(runtimePath == null);
                core.Navigate(Page);
                installPoll.Start();
            }
            catch (WebView2RuntimeNotFoundException)
            {
                ShowError("需要 Microsoft Edge WebView2 运行时。", "Microsoft Edge WebView2 Runtime is required.");
            }
            catch (Exception error)
            {
                if (!closing && !IsDisposed)
                {
                    if (DevToolsEnabled())
                    {
                        try { Disk.WriteAtomic(Path.Combine(dataFolder, "startup-error.txt"), error.ToString()); }
                        catch (IOException) { }
                        catch (UnauthorizedAccessException) { }
                    }
                    ShowError("无法打开桌面助手。请检查安装包和 WebView2 运行时。", "Could not open the assistant. Check the package and WebView2 Runtime.");
                }
            }
        }

        static bool DevToolsEnabled()
        {
            return Environment.GetEnvironmentVariable("STELLAR_COMPANIONS_DEVTOOLS") == "1";
        }

        async void BrowserExited(object sender, CoreWebView2BrowserProcessExitedEventArgs args)
        {
            if (sender == browserEnvironment && args.BrowserProcessExitKind == CoreWebView2BrowserProcessExitKind.Failed)
            {
                try { await RecreateBrowser(); }
                catch (Exception) { }
            }
        }

        internal async Task RecreateBrowser()
        {
            if (closing || IsDisposed || recoveringBrowser) return;
            recoveringBrowser = true;
            pageReady = false;
            lastPush = null;
            await Task.Yield();
            try
            {
                if (closing || IsDisposed) return;
                if (browserEnvironment != null) browserEnvironment.BrowserProcessExited -= BrowserExited;
                browserEnvironment = null;
                pageCore = null;
                Controls.Remove(web);
                web.Dispose();
                web = new WebView2 { Dock = DockStyle.Fill, DefaultBackgroundColor = WindowChrome.Fallback };
                Controls.Add(web);
                await InitializePage();
            }
            finally { recoveringBrowser = false; }
        }

        void PageProcessFailed(object sender, CoreWebView2ProcessFailedEventArgs args)
        {
            if (sender == pageCore) HandlePageFailure(args.ProcessFailedKind);
        }

        internal void HandlePageFailure(CoreWebView2ProcessFailedKind kind)
        {
            if (closing || IsDisposed || recoveringBrowser) return;
            if (kind != CoreWebView2ProcessFailedKind.RenderProcessExited
                && kind != CoreWebView2ProcessFailedKind.RenderProcessUnresponsive
                && kind != CoreWebView2ProcessFailedKind.BrowserProcessExited) return;
            pageReady = false;
            lastPush = null;
            // The environment event signals that the failed browser has actually exited.
            if (kind == CoreWebView2ProcessFailedKind.BrowserProcessExited) return;
            try { web.CoreWebView2.Reload(); }
            catch (InvalidOperationException) { }
            catch (System.Runtime.InteropServices.COMException) { }
        }

        // Posting fails once the browser process is gone. Treat the page as absent
        // instead of letting the exception escape a timer or message handler.
        bool Post(string message)
        {
            if (closing || IsDisposed) return false;
            try
            {
                var core = web.CoreWebView2;
                if (core == null) return false;
                core.PostWebMessageAsJson(message);
                return true;
            }
            catch (InvalidOperationException) { }
            catch (System.Runtime.InteropServices.COMException) { }
            pageReady = false;
            lastPush = null;
            return false;
        }

        void ApplyBackdrop()
        {
            acrylic = WindowChrome.TryBackdrop(Handle);
            if (!acrylic) return;
            try
            {
                web.DefaultBackgroundColor = Color.Transparent;
                BackColor = Color.Black;
            }
            catch (ArgumentException) { UseFallbackBackground(); }
            catch (NotImplementedException) { UseFallbackBackground(); }
            catch (System.Runtime.InteropServices.COMException) { UseFallbackBackground(); }
        }

        void UseFallbackBackground()
        {
            WindowChrome.ResetBackdrop(Handle);
            web.DefaultBackgroundColor = BackColor = WindowChrome.Fallback;
            acrylic = false;
        }

        void ShowError(string zh, string en)
        {
            MessageBox.Show(this, preferences.language == "en" ? en : zh, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
            Close();
        }

        void SavePreferences() { Disk.WriteAtomic(settingsPath, json.Serialize(preferences)); }

        void MarkAppVersionSynced()
        {
            autoSyncAttempted = true;
            if (String.Equals(preferences.lastSyncedAppVersion, version, StringComparison.Ordinal)) return;
            preferences.lastSyncedAppVersion = version;
            try { SavePreferences(); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }

        async void RefreshLocalVersionsAsync()
        {
            if (closing || IsDisposed) return;
            int seq = ++localVerSeq;
            try
            {
                var found = await Task.Run(() => VersionArchive.ListLocalVersions(appFolder, dataFolder));
                if (closing || IsDisposed || seq != localVerSeq) return;
                if (!cachedLocalVersions.SequenceEqual(found, StringComparer.Ordinal))
                {
                    cachedLocalVersions = found;
                    Push();
                }
            }
            catch (Exception) { }
        }

        async void PollInstallStateAsync()
        {
            if (closing || IsDisposed || installBusy || pollingInstall) return;
            pollingInstall = true;
            try
            {
                var currentGame = game;
                var probed = await Task.Run(() =>
                {
                    string path = currentGame == null ? null : currentGame.RuntimeRoot;
                    bool hasMod = currentGame != null && currentGame.ModInstalled;
                    var procs = currentGame == null ? new HashSet<int>() : currentGame.Processes();
                    return new { path, hasMod, procs };
                });
                if (closing || IsDisposed || installBusy || currentGame != game) return;
                gameProcesses = probed.procs;
                gameRunning = gameProcesses.Count != 0;
                loaderFound = probed.path != null;
                if (probed.hasMod != installed || !String.Equals(probed.path, runtimePath, StringComparison.OrdinalIgnoreCase))
                {
                    RefreshInstallState(true);
                    return;
                }
                if (!autoSyncAttempted && !String.Equals(preferences.lastSyncedAppVersion, version, StringComparison.Ordinal)
                    && installed && loaderFound && !gameRunning
                    && (bridge == null || !bridge.State.connected)
                    && BundledUpdateAvailable() && Directory.Exists(payload))
                {
                    await RunInitialAutoSyncAsync(currentGame, probed.path);
                    return;
                }
                Push();
            }
            catch (Exception error)
            {
                diagnostic = error.Message;
            }
            finally
            {
                pollingInstall = false;
            }
        }

        async Task RunInitialAutoSyncAsync(Game targetGame, string path)
        {
            if (closing || IsDisposed || installBusy) return;
            MarkAppVersionSynced();
            installBusy = true;
            try
            {
                ReleaseBridge();
                await Task.Run(() => Installer.InstallBundled(targetGame, payload, version));
                installedVersion = PackageStamp.ReadInstalled(targetGame.ModRoot);
                rollbackVersion = Installer.RollbackVersion(targetGame);
                diagnostic = null;
            }
            catch (Exception error) { diagnostic = error.Message; }
            finally
            {
                installBusy = false;
                if (!closing && !IsDisposed)
                {
                    ReplaceBridge(path);
                    RefreshLocalVersionsAsync();
                    Push();
                }
            }
        }

        void RefreshInstallState(bool force)
        {
            if (closing || installBusy) return;
            string path = game == null ? null : game.RuntimeRoot;
            bool hasMod = game != null && game.ModInstalled;
            gameProcesses = game == null ? new HashSet<int>() : game.Processes();
            gameRunning = gameProcesses.Count != 0;
            loaderFound = path != null;
            if (force || hasMod != installed || !String.Equals(path, runtimePath, StringComparison.OrdinalIgnoreCase))
            {
                installed = hasMod;
                runtimePath = path;
                installedVersion = null;
                diagnostic = null;
                if (hasMod)
                {
                    try
                    {
                        Installer.VerifyRuntimeTarget(game);
                        installedVersion = PackageStamp.ReadInstalled(game.ModRoot);
                    }
                    catch (Exception error) { diagnostic = error.Message; }
                }
                rollbackVersion = Installer.RollbackVersion(game);
                bool willAutoSync = !autoSyncAttempted
                    && !String.Equals(preferences.lastSyncedAppVersion, version, StringComparison.Ordinal)
                    && installed && loaderFound && !gameRunning
                    && BundledUpdateAvailable() && Directory.Exists(payload);
                if (willAutoSync)
                {
                    ReleaseBridge();
                    var _ = RunInitialAutoSyncAsync(game, path);
                    RefreshLocalVersionsAsync();
                    Push();
                    return;
                }
                ReplaceBridge(hasMod ? path : null);
            }
            if (!autoSyncAttempted && !String.Equals(preferences.lastSyncedAppVersion, version, StringComparison.Ordinal)
                && installed && loaderFound && !gameRunning
                && (bridge == null || !bridge.State.connected)
                && BundledUpdateAvailable() && Directory.Exists(payload))
            {
                var _ = RunInitialAutoSyncAsync(game, path);
            }
            RefreshLocalVersionsAsync();
            Push();
        }

        // The bridge watches and polls the Runtime folder. Those handles stop
        // Windows from moving the mod folder, so installation work releases it.
        void ReleaseBridge()
        {
            if (bridge != null) bridge.Dispose();
            bridge = null;
        }

        void ReplaceBridge(string path)
        {
            ReleaseBridge();
            config = RuntimeConfig.Defaults();
            noticeFeed = new RuntimeNoticeFeed();
            notices.Clear();
            if (path == null) return;
            try
            {
                Installer.VerifyRuntimeTarget(game);
                config = RuntimeConfig.Read(path);
                var current = new RuntimeBridge(path, Path.Combine(appFolder, "ui", "codex-data.js"));
                bridge = current;
                // Existing events predate this attachment. Establish the cursor without displaying them.
                notices.Publish(noticeFeed.Read(current.State, config, preferences.language, false), IntPtr.Zero);
                current.Changed += snapshot =>
                {
                    if (closing || IsDisposed) return;
                    try { BeginInvoke((Action)(() => { if (bridge == current) Push(); })); }
                    catch (InvalidOperationException) { }
                };
            }
            catch (Exception error) { diagnostic = error.Message; }
        }

        bool BundledUpdateAvailable()
        {
            return installedVersion != null && PackageStamp.CompareVersions(version, installedVersion) > 0;
        }

        IntPtr ForegroundGame() { return NoticeWindow.ForegroundGame(gameProcesses); }

        void Push()
        {
            if (closing || IsDisposed) return;
            var state = bridge == null ? null : bridge.State;
            if (noticeFeed.StartsSession(state)) notices.Clear();
            var foreground = state != null && state.connected && RuntimeNoticeFeed.Enabled(config)
                ? ForegroundGame() : IntPtr.Zero;
            notices.Publish(noticeFeed.Read(state, config, preferences.language, foreground != IntPtr.Zero), foreground);
            if (!pageReady) return;
            string connection = state == null ? (!installed || installBusy ? "offline" : "io_error") : state.reason;
            var message = json.Serialize(new
            {
                v = WireVersion, type = "state", connected = state != null && state.connected,
                status = state == null ? null : state.status, config, acrylic, nativeDrag,
                settings = new
                {
                    gamePath = game == null ? "" : game.Root,
                    gameFound = game != null, ue4ss = loaderFound, installed, installedVersion,
                    packageVersion = version, isBeta = PackageStamp.IsBeta(version),
                    localVersions = cachedLocalVersions,
                    rollbackAvailable = rollbackVersion != null, rollbackVersion,
                    updateConfigured = updates.Configured, bundledUpdateAvailable = BundledUpdateAvailable(),
                    gameRunning, language = preferences.language, installBusy,
                },
                diagnostics = new { connection, runtimePath, detail = diagnostic },
            });
            if (message == lastPush) return;
            if (Post(message)) lastPush = message;
        }

        static object Field(Dictionary<string, object> message, string key)
        {
            object value;
            message.TryGetValue(key, out value);
            return value;
        }

        async void Receive(object sender, CoreWebView2WebMessageReceivedEventArgs args)
        {
            if (closing || !String.Equals(args.Source, Page, StringComparison.Ordinal)) return;
            Dictionary<string, object> message;
            try
            {
                string raw = args.WebMessageAsJson;
                if (raw.Length > 64 * 1024) return;
                message = json.DeserializeObject(raw) as Dictionary<string, object>;
            }
            catch (ArgumentException) { return; }
            catch (InvalidOperationException) { return; }
            if (message == null || !Object.Equals(Field(message, "v"), WireVersion)) return;
            string id = Field(message, "id") as string;
            string type = Field(message, "type") as string;
            if (String.IsNullOrEmpty(id) || id.Length > 128 || String.IsNullOrEmpty(type)) return;
            if (!pageReady && type != "ready") return;
            RuntimeResult result;
            try { result = await Dispatch(type, message); }
            catch (Exception error)
            {
                diagnostic = error.Message;
                result = Result(false, "io_error");
                Push();
            }
            if (pageReady)
                Post(json.Serialize(new { v = WireVersion, type = "result", id, result.ok, result.code, result.data }));
        }

        static RuntimeResult Result(bool ok, string code, object data = null)
        {
            return new RuntimeResult(ok, code, data);
        }

        async Task<RuntimeResult> Dispatch(string type, Dictionary<string, object> message)
        {
            switch (type)
            {
                case "ready":
                    pageReady = true;
                    lastPush = null;
                    Push();
                    return Result(true, "ok");
                case "minimize":
                    WindowState = FormWindowState.Minimized;
                    return Result(true, "ok");
                case "close":
                    if (installBusy) return Result(false, "busy");
                    BeginInvoke((Action)Close);
                    return Result(true, "ok");
                case "drag":
                    if (!nativeDrag) WindowChrome.Drag(Handle);
                    return Result(true, "ok");
                case "maximize":
                    WindowState = WindowState == FormWindowState.Maximized ? FormWindowState.Normal : FormWindowState.Maximized;
                    return Result(true, "ok");
                case "command":
                    return bridge == null || installBusy ? Result(false, "offline")
                        : await bridge.SendAsync(Field(message, "cmd") as string, Field(message, "args"));
                case "saveConfig":
                    return await SaveRuntimeConfig(Field(message, "config"));
                case "saveSettings":
                    return SaveLanguage(Field(message, "language") as string);
                case "selectGame":
                    if (installBusy || configBusy || dialogBusy) return Result(false, "busy");
                    dialogBusy = true;
                    try
                    {
                        await Task.Yield();
                        if (closing || IsDisposed) return Result(false, "cancelled");
                        using (var picker = new FolderBrowserDialog())
                        {
                            picker.Description = preferences.language == "en" ? "Choose the Stellar Blade folder" : "选择《剑星》游戏目录";
                            picker.ShowNewFolderButton = false;
                            if (game != null) picker.SelectedPath = game.Root;
                            return picker.ShowDialog(this) == DialogResult.OK ? SetGame(picker.SelectedPath) : Result(false, "cancelled");
                        }
                    }
                    finally { dialogBusy = false; }
                case "setGamePath":
                    return SetGame(Field(message, "path") as string);
                case "checkUpdate":
                    return await CheckUpdatesAsync();
                case "applyVersion":
                    return await ApplyVersionAsync(Field(message, "version") as string);
                case "install":
                case "uninstall":
                case "update":
                case "rollback":
                    return await ChangeInstallation(type);
                default:
                    return Result(false, "invalid_request");
            }
        }

        RuntimeResult SaveLanguage(string language)
        {
            if (language != "zh" && language != "en") return Result(false, "invalid_request");
            var old = preferences.language;
            preferences.language = language;
            try { SavePreferences(); }
            catch { preferences.language = old; throw; }
            Push();
            return Result(true, "saved");
        }

        RuntimeResult SetGame(string path)
        {
            if (installBusy || configBusy) return Result(false, "busy");
            var candidate = path != null && path.Length <= 1024 ? Game.FromPath(path) : null;
            if (candidate == null) return Result(false, "invalid_game_path");
            var old = preferences.gamePath;
            preferences.gamePath = candidate.Root;
            try { SavePreferences(); }
            catch { preferences.gamePath = old; throw; }
            game = candidate;
            RefreshInstallState(true);
            return Result(true, "ok");
        }

        async Task<RuntimeResult> SaveRuntimeConfig(object candidate)
        {
            if (installBusy || configBusy) return Result(false, "busy");
            if (game == null) return Result(false, "game_missing");
            if (!loaderFound) return Result(false, "ue4ss_missing");
            if (!installed || bridge == null) return Result(false, "mod_not_installed");
            Dictionary<string, object> validated;
            string error;
            if (!RuntimeConfig.TryValidate(candidate, out validated, out error))
            {
                diagnostic = error;
                Push();
                return Result(false, "invalid_config");
            }
            var current = bridge;
            var targetGame = game;
            var targetPath = runtimePath;
            configBusy = true;
            try
            {
                config = await Task.Run(() =>
                {
                    Installer.VerifyRuntimeTarget(targetGame);
                    RuntimeConfig.Write(targetPath, validated);
                    return RuntimeConfig.Read(targetPath);
                });
                if (closing || IsDisposed) return Result(false, "cancelled");
                diagnostic = null;
                Push();
                if (!current.State.connected) return Result(true, "saved_offline", new { saved = true });
                var result = await current.SendAsync("reload_config", new Dictionary<string, object>());
                return Result(result.ok, result.ok ? "saved" : result.code, new { saved = true });
            }
            finally { configBusy = false; }
        }

        async Task<RuntimeResult> CheckUpdatesAsync()
        {
            if (installBusy) return Result(false, "busy");
            var localVersions = await Task.Run(() => VersionArchive.ListLocalVersions(appFolder, dataFolder));
            cachedLocalVersions = localVersions;
            if (!updates.Configured)
            {
                Push();
                return Result(true, "ok", new
                {
                    currentVersion = version,
                    isBeta = PackageStamp.IsBeta(version),
                    latest = !BundledUpdateAvailable(),
                    localVersions,
                });
            }
            try
            {
                var offer = await updates.Check(true);
                string baseline = installedVersion ?? version;
                bool newerThanApp = PackageStamp.CompareVersions(offer.version, version) > 0;
                bool newerThanInstalled = PackageStamp.CompareVersions(offer.version, baseline) > 0;
                Push();
                return Result(true, "ok", new
                {
                    currentVersion = version,
                    installedVersion,
                    isBeta = PackageStamp.IsBeta(version),
                    latest = !newerThanApp && !newerThanInstalled && !BundledUpdateAvailable(),
                    newerThanApp,
                    offer = new
                    {
                        offer.version, offer.date, offer.size, offer.packageKind, offer.notes,
                    },
                    localVersions,
                });
            }
            catch (Exception error)
            {
                diagnostic = error.Message;
                Push();
                return Result(false, "update_failed", new { localVersions });
            }
        }

        async Task<RuntimeResult> ApplyVersionAsync(string targetVersion, UpdateOffer precheckedOffer = null)
        {
            if (installBusy || configBusy) return Result(false, "busy");
            if (String.IsNullOrWhiteSpace(targetVersion)) return Result(false, "invalid_request");
            try { targetVersion = PackageStamp.NormalizeVersion(targetVersion.Trim()); }
            catch (InvalidDataException) { return Result(false, "invalid_request"); }
            if (game != null && (game.Processes(true).Count != 0 || (bridge != null && bridge.State.connected)))
                return Result(false, "game_running");

            var targetGame = game != null && game.LoaderRoot != null ? game : null;
            installBusy = true;
            diagnostic = null;
            bool unmappedHost = false;
            bool restarting = false;
            string stagingRoot = Path.Combine(dataFolder, "updates", "staging-" + Guid.NewGuid().ToString("N"));
            try
            {
                ReleaseBridge();
                Push();
                var local = await Task.Run(() => VersionArchive.FindLocal(appFolder, dataFolder, targetVersion));
                UpdateOffer remoteOffer = precheckedOffer != null && precheckedOffer.version == targetVersion ? precheckedOffer : null;
                byte[] downloadedBytes = null;
                if (local == null)
                {
                    if (!updates.Configured) return Result(false, "update_unconfigured");
                    if (remoteOffer == null) remoteOffer = await updates.FindVersionOffer(targetVersion);
                    downloadedBytes = await updates.Fetch(remoteOffer);
                }
                if (closing || IsDisposed) return Result(false, "cancelled");
                if (game != null && game.Processes(true).Count != 0) return Result(false, "game_running");

                if (local == null && remoteOffer != null && remoteOffer.packageKind != "app")
                {
                    if (targetGame == null) return Result(false, game == null ? "game_missing" : "ue4ss_missing");
                    await Task.Run(() => Installer.InstallDownload(targetGame, downloadedBytes, targetVersion, true));
                    MarkAppVersionSynced();
                    return Result(true, "updated", new { version = targetVersion, restarted = false });
                }

                string currentRoot = Path.GetFullPath(appFolder.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
                bool swapInPlace = local == null || !local.IsSibling;
                if (swapInPlace && pageCore != null)
                {
                    try
                    {
                        pageCore.ClearVirtualHostNameToFolderMapping(Host);
                        unmappedHost = true;
                    }
                    catch (Exception) { }
                }

                string launchFolder = null;
                await Task.Run(() =>
                {
                    VersionArchive.ArchiveCurrent(appFolder, dataFolder);
                    string bundleRoot = local != null
                        ? local.Root
                        : VersionArchive.UnpackFullArchive(downloadedBytes, stagingRoot, targetVersion);

                    string modPayload = Path.Combine(bundleRoot, "mod", Game.ModName);
                    if (targetGame != null && Directory.Exists(modPayload))
                        Installer.InstallBundled(targetGame, modPayload, targetVersion, true);

                    if (local != null && local.IsSibling)
                    {
                        launchFolder = local.Root;
                    }
                    else
                    {
                        AppSwap.Apply(bundleRoot, currentRoot);
                        launchFolder = currentRoot;
                    }
                });

                MarkAppVersionSynced();
                if (local != null && local.IsSibling)
                    VersionArchive.TryUpdateDesktopShortcut(Application.ExecutablePath, local.Root);

                if (!closing && !IsDisposed && launchFolder != null && (!String.Equals(targetVersion, version, StringComparison.Ordinal) ||
                    !String.Equals(launchFolder, currentRoot, StringComparison.OrdinalIgnoreCase)))
                {
                    restarting = true;
                    MainProgram.ScheduleRelaunch(launchFolder);
                    BeginInvoke((Action)Close);
                    return Result(true, "restarting", new { version = targetVersion, restarted = true });
                }
                return Result(true, "updated", new { version = targetVersion, restarted = false });
            }
            catch (Exception error)
            {
                diagnostic = error.Message;
                return Result(false, "update_failed");
            }
            finally
            {
                if (unmappedHost && !restarting && !closing && !IsDisposed && pageCore != null)
                {
                    try { pageCore.SetVirtualHostNameToFolderMapping(Host, Path.Combine(appFolder, "ui"), CoreWebView2HostResourceAccessKind.Deny); }
                    catch (Exception) { }
                }
                if (Directory.Exists(stagingRoot))
                    try { Directory.Delete(stagingRoot, true); } catch (Exception) { }
                string detail = diagnostic;
                installBusy = false;
                if (!restarting && !closing && !IsDisposed)
                {
                    RefreshInstallState(true);
                    if (detail != null) { diagnostic = detail; Push(); }
                }
            }
        }

        async Task<RuntimeResult> ChangeInstallation(string operation)
        {
            if (installBusy || configBusy) return Result(false, "busy");
            if (game == null) return Result(false, "game_missing");
            if (game.LoaderRoot == null) return Result(false, "ue4ss_missing");
            if (game.Processes(true).Count != 0 || (bridge != null && bridge.State.connected)) return Result(false, "game_running");
            if (operation == "rollback" && rollbackVersion == null) return Result(false, "rollback_unavailable");
            if (operation == "install" && !Directory.Exists(payload)) return Result(false, "package_missing");
            if (operation == "update" && !updates.Configured && !BundledUpdateAvailable()) return Result(false, "update_unconfigured");
            UpdateOffer precheckedModOffer = null;
            bool onlineCheckFailed = false;
            if (operation == "update" && updates.Configured)
            {
                UpdateOffer fullOffer = null;
                try { fullOffer = await updates.Check(true); }
                catch (System.Net.Http.HttpRequestException) { onlineCheckFailed = true; if (!BundledUpdateAvailable()) return Result(false, "update_failed"); }
                catch (TaskCanceledException) { onlineCheckFailed = true; if (!BundledUpdateAvailable()) return Result(false, "update_failed"); }
                catch (Exception error)
                {
                    onlineCheckFailed = true;
                    if (!BundledUpdateAvailable()) { diagnostic = error.Message; Push(); return Result(false, "update_failed"); }
                }
                if (fullOffer != null && fullOffer.packageKind == "app" &&
                    PackageStamp.CompareVersions(fullOffer.version, version) > 0)
                {
                    return await ApplyVersionAsync(fullOffer.version, fullOffer);
                }
                if (fullOffer != null && fullOffer.packageKind == "mod") precheckedModOffer = fullOffer;
            }
            var target = game;
            installBusy = true;
            diagnostic = null;
            try
            {
                // The finally block's RefreshInstallState recreates the bridge.
                ReleaseBridge();
                Push();
                if (operation == "update")
                {
                    if (updates.Configured)
                    {
                        UpdateOffer offer = precheckedModOffer;
                        if (offer == null && !onlineCheckFailed)
                        {
                            try { offer = await updates.Check(false); }
                            catch (System.Net.Http.HttpRequestException) { if (!BundledUpdateAvailable()) throw; }
                            catch (TaskCanceledException) { if (!BundledUpdateAvailable()) throw; }
                        }
                        if (offer != null && installedVersion != null && PackageStamp.CompareVersions(offer.version, installedVersion) <= 0
                            && !BundledUpdateAvailable()) return Result(true, "up_to_date");
                        if (offer != null && (!BundledUpdateAvailable() || PackageStamp.CompareVersions(offer.version, version) >= 0))
                        {
                            var bytes = await updates.Fetch(offer);
                            await Task.Run(() => Installer.InstallDownload(target, bytes, offer.version));
                            MarkAppVersionSynced();
                            return Result(true, "updated");
                        }
                    }
                    await Task.Run(() => Installer.InstallBundled(target, payload, version));
                    MarkAppVersionSynced();
                    return Result(true, "updated");
                }
                if (operation == "rollback")
                {
                    await Task.Run(() => Installer.Rollback(target));
                    MarkAppVersionSynced();
                    return Result(true, "rolled_back");
                }
                if (operation == "uninstall")
                {
                    await Task.Run(() => Installer.Uninstall(target));
                    return Result(true, "uninstalled");
                }
                await Task.Run(() => Installer.InstallBundled(target, payload, version));
                MarkAppVersionSynced();
                return Result(true, "installed");
            }
            catch (Exception error)
            {
                diagnostic = error.Message;
                return Result(false, operation + "_failed");
            }
            finally
            {
                string detail = diagnostic;
                installBusy = false;
                RefreshInstallState(true);
                if (detail != null) { diagnostic = detail; Push(); }
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs args)
        {
            if (installBusy && args.CloseReason == CloseReason.UserClosing) args.Cancel = true;
            base.OnFormClosing(args);
            if (args.Cancel) return;
            closing = true;
            installPoll.Stop();
            notices.Clear();
            TrackNormalBounds();
            if (!lastNormal.IsEmpty)
            {
                preferences.window = new WindowPlacement
                {
                    x = lastNormal.X, y = lastNormal.Y,
                    width = (int)Math.Round(lastNormal.Width * 96.0 / lastNormalDpi),
                    height = (int)Math.Round(lastNormal.Height * 96.0 / lastNormalDpi),
                    maximized = WindowState == FormWindowState.Maximized,
                };
                try { SavePreferences(); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                if (browserEnvironment != null) browserEnvironment.BrowserProcessExited -= BrowserExited;
                installPoll.Dispose();
                if (notices != null) notices.Dispose();
                if (bridge != null) bridge.Dispose();
                updates.Dispose();
            }
            base.Dispose(disposing);
            if (disposing && productIcon != null) productIcon.Dispose();
        }
    }

    static class MainProgram
    {
        static string pendingRelaunchFolder;

        internal static void ScheduleRelaunch(string targetFolder)
        {
            pendingRelaunchFolder = targetFolder;
        }

        [STAThread]
        static void Main(string[] args)
        {
            System.Net.ServicePointManager.SecurityProtocol |= System.Net.SecurityProtocolType.Tls12;
            int oldPid;
            if (args != null && args.Length >= 2 && args[0] == "--wait-for" && Int32.TryParse(args[1], out oldPid))
            {
                try { using (var old = Process.GetProcessById(oldPid)) old.WaitForExit(30000); }
                catch (Exception) { }
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            var dataFolder = Environment.GetEnvironmentVariable("STELLAR_COMPANIONS_DATA_DIR");
            if (String.IsNullOrWhiteSpace(dataFolder))
                dataFolder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "StellarBladeCompanions");
            try
            {
                bool created;
                using (var instance = new Mutex(true, @"Local\StellarBladeCompanions", out created))
                {
                    if (!created)
                    {
                        WindowChrome.ActivateExistingInstance();
                        return;
                    }
                    AppSwap.Cleanup(AppDomain.CurrentDomain.BaseDirectory);
                    Application.Run(new Window(dataFolder));
                }
                if (!String.IsNullOrEmpty(pendingRelaunchFolder))
                {
                    VersionArchive.LaunchReplacement(pendingRelaunchFolder, Process.GetCurrentProcess().Id);
                }
            }
            catch (Exception)
            {
                MessageBox.Show("无法打开桌面助手。请检查安装包。\nCould not open the assistant. Check the package.", "Stellar Companions");
            }
        }
    }
}
