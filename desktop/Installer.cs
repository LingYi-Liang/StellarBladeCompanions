using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

namespace StellarBladeCompanions
{
    sealed class PackageStamp
    {
        static readonly Regex VersionPattern = new Regex(@"\A([0-9]+\.[0-9]+\.[0-9]+)(?:-beta-([1-9][0-9]*))?\z");
        public string version { get; set; }
        public string product { get; set; }

        public static string Read(string folder)
        {
            var path = Path.Combine(folder, "version.json");
            if (!File.Exists(path)) return null;
            var stamp = new JavaScriptSerializer().Deserialize<PackageStamp>(Disk.Read(path, 4096));
            if (stamp == null || stamp.product != Game.ModName) return null;
            return NormalizeVersion(stamp.version);
        }

        // Old local deployments predate the product field. Verify their stamp and script identity.
        public static string ReadInstalled(string folder)
        {
            var version = Read(folder);
            if (version != null) return version;
            string path = Path.Combine(folder, "version.json");
            if (!File.Exists(path)) return null;
            var fields = new JavaScriptSerializer().Deserialize<Dictionary<string, string>>(Disk.Read(path, 4096));
            string build, revision, date;
            DateTimeOffset when;
            if (fields == null || fields.ContainsKey("product") || !fields.TryGetValue("version", out version)
                || !fields.TryGetValue("build", out build) || (build != "dev" && build != "release")
                || !fields.TryGetValue("git", out revision) || !Regex.IsMatch(revision ?? "", @"\A[0-9a-f]{7,64}\z")
                || !fields.TryGetValue("deployedAt", out date) || !DateTimeOffset.TryParse(date, CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out when)) return null;
            string scripts = Path.Combine(folder, "Scripts");
            if (!File.Exists(Path.Combine(scripts, "sc_companions.lua")) || !File.Exists(Path.Combine(scripts, "sc_bridge.lua"))
                || !File.Exists(Path.Combine(scripts, "main.lua"))) return null;
            string entry = Disk.Read(Path.Combine(scripts, "main.lua"), 65536);
            if (!entry.Contains("local BUILD_FLAVOR = \"" + build + "\"")
                || !entry.Contains("local BUILD_VERSION = \"" + version + "\"")
                || !entry.Contains("require(\"sc_companions\")")) return null;
            if (build == "dev" && version.EndsWith("-dev", StringComparison.Ordinal))
                version = version.Substring(0, version.Length - 4);
            return NormalizeVersion(version);
        }

        public static Version ParseBaseVersion(string value, out int beta)
        {
            beta = 0;
            Version parsed;
            var match = value == null ? null : VersionPattern.Match(value);
            if (match == null || !match.Success || !Version.TryParse(match.Groups[1].Value, out parsed))
                throw new InvalidDataException("The package version must be x.y.z or x.y.z-beta-N.");
            if (match.Groups[2].Success && !Int32.TryParse(match.Groups[2].Value, NumberStyles.None, CultureInfo.InvariantCulture, out beta))
                throw new InvalidDataException("The beta revision is invalid.");
            return parsed;
        }

        public static string NormalizeVersion(string value)
        {
            int beta;
            var parsed = ParseBaseVersion(value, out beta);
            return beta > 0 ? parsed.ToString() + "-beta-" + beta.ToString(CultureInfo.InvariantCulture) : parsed.ToString();
        }

        public static bool IsBeta(string value)
        {
            int beta;
            ParseBaseVersion(value, out beta);
            return beta > 0;
        }

        public static int CompareVersions(string left, string right)
        {
            int leftBeta, rightBeta;
            var leftBase = ParseBaseVersion(left, out leftBeta);
            var rightBase = ParseBaseVersion(right, out rightBeta);
            int cmp = leftBase.CompareTo(rightBase);
            if (cmp != 0) return cmp;
            if (leftBeta == rightBeta) return 0;
            if (leftBeta == 0) return 1;
            if (rightBeta == 0) return -1;
            return leftBeta.CompareTo(rightBeta);
        }

        public static Version ParseVersion(string value)
        {
            int beta;
            return ParseBaseVersion(value, out beta);
        }
    }

    sealed class UpdateOffer
    {
        public string version { get; set; }
        public string url { get; set; }
        public string sha256 { get; set; }
        public string date { get; set; }
        public long size { get; set; }
        public string packageKind { get; set; }
        public List<string> urls { get; set; }
        public Dictionary<string, object> notes { get; set; }

        public void Validate()
        {
            version = PackageStamp.NormalizeVersion(version);
            UpdateClient.Https(url);
            if (urls != null)
                foreach (var candidate in urls) UpdateClient.Https(candidate);
            if (sha256 == null || !Regex.IsMatch(sha256, @"\A[0-9a-fA-F]{64}\z"))
                throw new InvalidDataException("The update manifest is missing a valid SHA-256 checksum.");
        }
    }

    sealed class UpdateClient : IDisposable
    {
        const int MaxManifest = 512 * 1024;
        const int MaxArchive = 64 * 1024 * 1024;
        readonly HttpClient http = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false });
        readonly string manifestUrl;

        public const string OfficialFeed = "https://api.github.com/repos/LingYi-Liang/StellarBladeCompanions/releases/latest";
        public const string OfficialReleases = "https://api.github.com/repos/LingYi-Liang/StellarBladeCompanions/releases";
        static readonly string[] ManifestMirrors = new[]
        {
            "https://cdn.jsdelivr.net/gh/LingYi-Liang/StellarBladeCompanions@main/release/latest.json",
            "https://fastly.jsdelivr.net/gh/LingYi-Liang/StellarBladeCompanions@main/release/latest.json",
            "https://raw.githubusercontent.com/LingYi-Liang/StellarBladeCompanions/main/release/latest.json",
        };
        sealed class ReleaseAsset
        {
            public string name { get; set; }
            public string browser_download_url { get; set; }
            public string digest { get; set; }
            public long size { get; set; }
        }
        sealed class Release
        {
            public string tag_name { get; set; }
            public string published_at { get; set; }
            public ReleaseAsset[] assets { get; set; }
        }
        public bool Configured { get { return !String.IsNullOrWhiteSpace(manifestUrl); } }
        public bool IsOfficialFeed { get { return String.Equals(manifestUrl, OfficialFeed, StringComparison.Ordinal); } }

        public UpdateClient(string manifestUrl)
        {
            this.manifestUrl = manifestUrl;
            http.Timeout = TimeSpan.FromSeconds(20);
            http.DefaultRequestHeaders.UserAgent.ParseAdd("StellarBladeCompanions/1.0");
        }

        public static Uri Https(string value)
        {
            Uri result;
            if (!Uri.TryCreate(value, UriKind.Absolute, out result) ||
                result.Scheme != "https" || result.UserInfo.Length != 0)
                throw new InvalidDataException("An update URL must use HTTPS.");
            return result;
        }

        static string FreshUrl(string url)
        {
            var builder = new UriBuilder(Https(url));
            var query = builder.Query;
            if (!String.IsNullOrEmpty(query) && query.StartsWith("?", StringComparison.Ordinal))
                query = query.Substring(1);
            builder.Query = (String.IsNullOrEmpty(query) ? "" : query + "&") + "sc_t=" + Guid.NewGuid().ToString("N");
            return builder.Uri.AbsoluteUri;
        }

        static List<string> ExpandMirrors(string githubUrl)
        {
            var list = new List<string>();
            if (!String.IsNullOrEmpty(githubUrl) && githubUrl.StartsWith("https://github.com/", StringComparison.Ordinal))
            {
                list.Add("https://ghfast.top/" + githubUrl);
                list.Add("https://gh-proxy.com/" + githubUrl);
            }
            if (!String.IsNullOrEmpty(githubUrl)) list.Add(githubUrl);
            return list;
        }

        async Task<byte[]> Download(string url, int maxSize, int timeoutSeconds = 45)
        {
            var uri = Https(url);
            using (var timeout = new System.Threading.CancellationTokenSource(TimeSpan.FromSeconds(timeoutSeconds)))
            {
                for (int hop = 0; hop < 5; hop++)
                {
                    using (var response = await http.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead, timeout.Token).ConfigureAwait(false))
                    {
                        var code = (int)response.StatusCode;
                        if (code >= 300 && code < 400 && response.Headers.Location != null)
                        {
                            uri = Https(new Uri(uri, response.Headers.Location).AbsoluteUri);
                            continue;
                        }
                        response.EnsureSuccessStatusCode();
                        long? length = response.Content.Headers.ContentLength;
                        if (length.HasValue && length.Value > maxSize)
                            throw new InvalidDataException("The update download is larger than expected.");

                        // .NET Framework 4.8 ConnectStream ignores CancellationToken during ReadAsync unless the socket is closed.
                        using (timeout.Token.Register(() => { try { response.Dispose(); } catch (Exception) { } }))
                        {
                            try
                            {
                                using (var input = await response.Content.ReadAsStreamAsync().ConfigureAwait(false))
                                using (var output = new MemoryStream())
                                {
                                    var block = new byte[16 * 1024];
                                    int count;
                                    while ((count = await input.ReadAsync(block, 0, block.Length, timeout.Token).ConfigureAwait(false)) != 0)
                                    {
                                        if (output.Length + count > maxSize)
                                            throw new InvalidDataException("The update download is larger than expected.");
                                        output.Write(block, 0, count);
                                    }
                                    return output.ToArray();
                                }
                            }
                            catch (Exception error)
                            {
                                if (timeout.IsCancellationRequested)
                                    throw new TaskCanceledException("The update download timed out.", error);
                                throw;
                            }
                        }
                    }
                }
            }
            throw new InvalidDataException("The update server redirected too many times.");
        }

        internal static UpdateOffer ParseManifestObject(Dictionary<string, object> map)
        {
            if (map == null) return null;
            object verObj, shaObj, urlObj, dateObj, sizeObj, notesObj, dlObj, kindObj;
            string ver = map.TryGetValue("version", out verObj) ? verObj as string : null;
            string sha = map.TryGetValue("sha256", out shaObj) ? shaObj as string : null;
            string primaryUrl = map.TryGetValue("url", out urlObj) ? urlObj as string : null;
            var urls = new List<string>();
            if (map.TryGetValue("downloads", out dlObj))
            {
                var arr = dlObj as object[] ?? (dlObj is System.Collections.ArrayList
                    ? ((System.Collections.ArrayList)dlObj).ToArray() : null);
                if (arr != null)
                {
                    foreach (var item in arr)
                    {
                        var entry = item as Dictionary<string, object>;
                        object u;
                        if (entry != null && entry.TryGetValue("url", out u) && u is string && !String.IsNullOrEmpty((string)u))
                            urls.Add((string)u);
                    }
                }
            }
            if (String.IsNullOrEmpty(primaryUrl) && urls.Count > 0) primaryUrl = urls[urls.Count - 1];
            if (!String.IsNullOrEmpty(primaryUrl) && !urls.Contains(primaryUrl)) urls.Add(primaryUrl);
            long parsedSize = 0;
            if (map.TryGetValue("size", out sizeObj) && sizeObj != null)
                Int64.TryParse(Convert.ToString(sizeObj, CultureInfo.InvariantCulture), NumberStyles.None, CultureInfo.InvariantCulture, out parsedSize);
            string kind = map.TryGetValue("packageKind", out kindObj) ? kindObj as string : null;
            if (String.IsNullOrEmpty(kind))
                kind = primaryUrl != null && primaryUrl.EndsWith("-win64.zip", StringComparison.OrdinalIgnoreCase) ? "app" : "mod";
            var offer = new UpdateOffer
            {
                version = ver,
                url = primaryUrl,
                urls = urls,
                sha256 = sha,
                date = map.TryGetValue("date", out dateObj) ? dateObj as string ?? "" : "",
                size = parsedSize,
                packageKind = kind,
                notes = map.TryGetValue("notes", out notesObj) ? notesObj as Dictionary<string, object> : null,
            };
            offer.Validate();
            return offer;
        }

        internal static UpdateOffer ParseOffer(string content, bool official, bool preferFullApp = false)
        {
            var json = new JavaScriptSerializer { MaxJsonLength = MaxManifest, RecursionLimit = 16 };
            if (!official)
            {
                var rawMap = json.DeserializeObject(content) as Dictionary<string, object>;
                if (rawMap == null) throw new InvalidDataException("The update manifest is empty.");
                return ParseManifestObject(rawMap);
            }
            var release = json.Deserialize<Release>(content);
            if (release == null || release.tag_name == null || !release.tag_name.StartsWith("v", StringComparison.Ordinal))
                throw new InvalidDataException("The release has no version tag.");
            string version = PackageStamp.NormalizeVersion(release.tag_name.Substring(1));
            var assets = release.assets ?? new ReleaseAsset[0];
            string appName = Game.ModName + "-" + version + "-win64.zip";
            string modName = Game.ModName + "-" + version + "-mod.zip";
            ReleaseAsset asset = null;
            string kind = "mod";
            if (preferFullApp)
            {
                asset = assets.SingleOrDefault(item => item.name == appName);
                if (asset != null) kind = "app";
            }
            if (asset == null)
            {
                asset = assets.SingleOrDefault(item => item.name == modName);
                kind = "mod";
            }
            if (asset == null && !preferFullApp)
            {
                asset = assets.SingleOrDefault(item => item.name == appName);
                if (asset != null) kind = "app";
            }
            if (asset == null || asset.digest == null || !asset.digest.StartsWith("sha256:", StringComparison.Ordinal))
                throw new InvalidDataException("The official release has no verified mod package.");
            var offer = new UpdateOffer
            {
                version = version,
                url = asset.browser_download_url,
                urls = ExpandMirrors(asset.browser_download_url),
                sha256 = asset.digest.Substring(7),
                date = release.published_at ?? "",
                size = asset.size,
                packageKind = kind,
            };
            offer.Validate();
            return offer;
        }

        public async Task<UpdateOffer> Check()
        {
            return await Check(false).ConfigureAwait(false);
        }

        public async Task<UpdateOffer> Check(bool preferFullApp)
        {
            if (!IsOfficialFeed)
            {
                var customBytes = await Download(manifestUrl, MaxManifest, 15).ConfigureAwait(false);
                var customOffer = ParseOffer(Encoding.UTF8.GetString(customBytes), false, preferFullApp);
                if (customOffer == null) throw new InvalidDataException("The update manifest is empty.");
                customOffer.Validate();
                return customOffer;
            }
            UpdateOffer best = null;
            if (preferFullApp)
            {
                foreach (var mirror in ManifestMirrors)
                {
                    try
                    {
                        var mirrorBytes = await Download(FreshUrl(mirror), MaxManifest, 8).ConfigureAwait(false);
                        var candidate = ParseOffer(Encoding.UTF8.GetString(mirrorBytes), false, true);
                        if (candidate != null && (best == null || PackageStamp.CompareVersions(candidate.version, best.version) > 0))
                            best = candidate;
                        if (best != null) break;
                    }
                    catch (Exception) { }
                }
            }
            try
            {
                var bytes = await Download(FreshUrl(manifestUrl), MaxManifest, 15).ConfigureAwait(false);
                var official = ParseOffer(Encoding.UTF8.GetString(bytes), true, preferFullApp);
                if (official != null)
                {
                    if (best == null || PackageStamp.CompareVersions(official.version, best.version) > 0)
                        best = official;
                    else if (best.version == official.version && !String.Equals(best.sha256, official.sha256, StringComparison.OrdinalIgnoreCase))
                    {
                        official.notes = best.notes;
                        best = official;
                    }
                }
            }
            catch (Exception)
            {
                if (best == null) throw;
            }
            if (best == null) throw new InvalidDataException("The update manifest is empty.");
            best.Validate();
            return best;
        }

        public async Task<UpdateOffer> FindVersionOffer(string targetVersion)
        {
            targetVersion = PackageStamp.NormalizeVersion(targetVersion);
            var json = new JavaScriptSerializer { MaxJsonLength = MaxManifest, RecursionLimit = 16 };
            if (IsOfficialFeed)
            {
                foreach (var mirror in ManifestMirrors)
                {
                    try
                    {
                        var url = FreshUrl(mirror.Replace("latest.json", "versions.json"));
                        var bytes = await Download(url, MaxManifest, 8).ConfigureAwait(false);
                        var root = json.DeserializeObject(Encoding.UTF8.GetString(bytes)) as Dictionary<string, object>;
                        object listObj;
                        if (root == null || !root.TryGetValue("versions", out listObj)) continue;
                        var arr = listObj as object[] ?? (listObj is System.Collections.ArrayList
                            ? ((System.Collections.ArrayList)listObj).ToArray() : null);
                        if (arr == null) continue;
                        foreach (var item in arr)
                        {
                            var entry = item as Dictionary<string, object>;
                            object v;
                            if (entry != null && entry.TryGetValue("version", out v) &&
                                String.Equals(v as string, targetVersion, StringComparison.Ordinal))
                                return ParseManifestObject(entry);
                        }
                    }
                    catch (Exception) { }
                }
                var tagBytes = await Download(FreshUrl(OfficialReleases + "/tags/v" + targetVersion), MaxManifest, 15).ConfigureAwait(false);
                return ParseOffer(Encoding.UTF8.GetString(tagBytes), true, true);
            }
            var single = await Check(true).ConfigureAwait(false);
            if (single != null && single.version == targetVersion) return single;
            throw new InvalidDataException("Requested version was not found in the configured feed.");
        }

        public async Task<byte[]> Fetch(UpdateOffer offer)
        {
            var candidates = offer.urls != null && offer.urls.Count > 0 ? offer.urls : new List<string> { offer.url };
            Exception lastError = null;
            foreach (var candidate in candidates)
            {
                try
                {
                    var bytes = await Download(candidate, MaxArchive).ConfigureAwait(false);
                    using (var sha = SHA256.Create())
                    {
                        var hash = BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "");
                        if (!String.Equals(hash, offer.sha256, StringComparison.OrdinalIgnoreCase))
                            throw new InvalidDataException("The downloaded archive did not match its SHA-256 checksum.");
                    }
                    return bytes;
                }
                catch (Exception error)
                {
                    lastError = error;
                }
            }
            throw lastError ?? new InvalidDataException("Download failed.");
        }

        public void Dispose() { http.Dispose(); }
    }

    static class Installer
    {
        const int MaxFiles = 128;
        const int MaxBytes = 16 * 1024 * 1024;
        const int MoveAttempts = 8;
        const int MoveRetryMs = 150;
        static readonly Regex Registration = new Regex(
            @"^[ \t]*StellarCompanions[ \t]*:[ \t]*[01][ \t]*(?=\r?$)",
            RegexOptions.Multiline | RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        static void PlainPath(string path)
        {
            try
            {
                if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidDataException("The mod destination contains a link or junction.");
            }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
        }

        static IEnumerable<string> Files(string folder)
        {
            PlainPath(folder);
            foreach (var file in Directory.EnumerateFiles(folder))
            {
                PlainPath(file);
                yield return file;
            }
            foreach (var child in Directory.EnumerateDirectories(folder))
                foreach (var file in Files(child))
                    yield return file;
        }

        static bool Allowed(string name)
        {
            if (name == "version.json" || name == "enabled.txt") return true;
            return Regex.IsMatch(name, @"\AScripts/(?:[A-Za-z0-9_-]+/)*[A-Za-z0-9_-]+\.lua\z");
        }

        public static void InstallBundled(Game game, string payload, string version, bool allowDowngrade = false)
        {
            Install(game, version, allowDowngrade, stage =>
            {
                foreach (var file in Files(payload))
                {
                    var relative = file.Substring(payload.Length + 1).Replace('\\', '/');
                    if (!Allowed(relative)) throw new InvalidDataException("Unexpected bundled mod file: " + relative);
                    var target = Path.Combine(stage, relative.Replace('/', Path.DirectorySeparatorChar));
                    Directory.CreateDirectory(Path.GetDirectoryName(target));
                    File.Copy(file, target);
                }
            });
        }

        public static void InstallDownload(Game game, byte[] archive, string version, bool allowDowngrade = false)
        {
            Install(game, version, allowDowngrade, stage =>
            {
                using (var zip = new ZipArchive(new MemoryStream(archive), ZipArchiveMode.Read))
                {
                    if (zip.Entries.Count > MaxFiles) throw new InvalidDataException("The update contains too many files.");
                    long total = 0;
                    var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    foreach (var item in zip.Entries)
                    {
                        var name = item.FullName;
                        if (!Allowed(name) || !names.Add(name))
                            throw new InvalidDataException("Unexpected file in the update: " + name);
                        total += item.Length;
                        if (total > MaxBytes) throw new InvalidDataException("The expanded update is too large.");
                        var path = Path.Combine(stage, name.Replace('/', Path.DirectorySeparatorChar));
                        Directory.CreateDirectory(Path.GetDirectoryName(path));
                        using (var input = item.Open())
                        using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write))
                        {
                            long remaining = item.Length;
                            var block = new byte[16 * 1024];
                            int count;
                            while ((count = input.Read(block, 0, block.Length)) != 0)
                            {
                                remaining -= count;
                                if (remaining < 0) throw new InvalidDataException("An update file exceeded its declared size.");
                                output.Write(block, 0, count);
                            }
                            if (remaining != 0) throw new InvalidDataException("An update file was incomplete.");
                        }
                    }
                }
            });
        }

        static void VerifyStopped(Game game)
        {
            if (game.Processes(true).Count != 0)
                throw new InvalidOperationException("Close Stellar Blade before installing the companion mod.");
        }

        static void DeleteTree(string path)
        {
            if (!Directory.Exists(path)) return;
            foreach (var file in Files(path)) { }
            Directory.Delete(path, true);
        }

        // Windows refuses to move a folder while any process holds a handle inside it.
        // A file manager or a scanner holds one only briefly, so retry for about a second.
        static void MoveDirectory(string source, string destination)
        {
            for (int attempt = 1; ; attempt++)
            {
                try
                {
                    Directory.Move(source, destination);
                    return;
                }
                catch (IOException)
                {
                    if (!Retryable(attempt, source, destination)) throw;
                }
                catch (UnauthorizedAccessException)
                {
                    if (!Retryable(attempt, source, destination)) throw;
                }
                System.Threading.Thread.Sleep(MoveRetryMs);
            }
        }

        static bool Retryable(int attempt, string source, string destination)
        {
            return attempt < MoveAttempts && Directory.Exists(source) && !Directory.Exists(destination);
        }

        static string VerifiedVersion(string folder, bool installed = true)
        {
            PlainPath(folder);
            PlainPath(Path.Combine(folder, "version.json"));
            PlainPath(Path.Combine(folder, "Scripts"));
            PlainPath(Path.Combine(folder, "Scripts", "main.lua"));
            var version = installed ? PackageStamp.ReadInstalled(folder) : PackageStamp.Read(folder);
            if (version == null || !File.Exists(Path.Combine(folder, "Scripts", "main.lua")))
                throw new InvalidDataException("The existing folder could not be identified as a Stellar Companions installation.");
            foreach (var file in Files(folder)) { }
            return version;
        }

        static string InstallRoot(string loader) { return Path.Combine(loader, "." + Game.ModName + "-install"); }

        public static string RollbackVersion(Game game)
        {
            if (game == null) return null;
            var loader = game.LoaderRoot;
            if (loader == null) return null;
            var work = InstallRoot(loader);
            try
            {
                PlainPath(work);
                var previous = Path.Combine(work, "previous");
                var displaced = Path.Combine(work, "displaced");
                var retired = RetiredPath(previous);
                // A set-aside backup is restored by the next locked operation.
                var candidate = Directory.Exists(displaced) && game.ModInstalled ? displaced
                    : !Directory.Exists(previous) && Directory.Exists(retired) ? retired : previous;
                return Directory.Exists(candidate) ? VerifiedVersion(candidate) : null;
            }
            catch (IOException) { return null; }
            catch (InvalidDataException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
            catch (ArgumentException) { return null; }
            catch (InvalidOperationException) { return null; }
        }

        public static void VerifyRuntimeTarget(Game game)
        {
            var loader = game.LoaderRoot;
            if (loader == null) throw new InvalidOperationException("The UE4SS loader was not found.");
            PlainPath(loader);
            PlainPath(Path.Combine(loader, "Mods"));
            PlainPath(game.ModRoot);
            PlainPath(game.RuntimeRoot);
            foreach (var name in new[] { "config.json", "status.json", "heartbeat.txt",
                "inbox.json", "inbox.processing.json", "ack.json" })
                PlainPath(Path.Combine(game.RuntimeRoot, name));
        }

        public static void Uninstall(Game game)
        {
            WithInstallLock(game, (target, work, previous) =>
            {
                if (!Directory.Exists(target)) return;
                VerifiedVersion(target);
                // Preserve the prior registration if the backup rotation fails.
                string mods = Path.GetDirectoryName(target);
                string registration = Path.Combine(mods, "mods.txt");
                PlainPath(registration);
                string original = File.Exists(registration) ? new UTF8Encoding(false, true).GetString(File.ReadAllBytes(registration)) : null;
                WriteRegistration(mods, false);
                try { ReplaceBackup(target, previous); }
                catch
                {
                    if (original != null) Disk.WriteAtomic(registration, original);
                    throw;
                }
            });
        }

        public static void Rollback(Game game)
        {
            WithInstallLock(game, (target, work, previous) =>
            {
                if (!Directory.Exists(previous)) throw new InvalidOperationException("No previous installation is available.");
                VerifiedVersion(previous);
                SwapIntoMods(previous, target, Path.Combine(work, "displaced"), previous);
            });
        }

        static void Install(Game game, string version, bool allowDowngrade, Action<string> fill)
        {
            WithInstallLock(game, (target, work, previous) =>
            {
                if (!allowDowngrade && Directory.Exists(target) && PackageStamp.CompareVersions(VerifiedVersion(target), version) > 0)
                    throw new InvalidOperationException("This package is older than the installed mod.");
                var stage = Path.Combine(work, "stage");
                DeleteTree(stage);
                Directory.CreateDirectory(stage);
                try
                {
                    fill(stage);
                    if (VerifiedVersion(stage, false) != PackageStamp.NormalizeVersion(version))
                        throw new InvalidDataException("The package has a mismatched version.");
                    File.WriteAllText(Path.Combine(stage, "enabled.txt"), "");
                    Directory.CreateDirectory(Path.Combine(stage, "Runtime"));
                    VerifyStopped(game);
                    SwapIntoMods(stage, target, Path.Combine(work, "displaced"), previous);
                }
                finally
                {
                    DeleteTree(stage);
                }
            });
        }

        // Preserve user configuration and the last squad across updates and rollbacks.
        static void PreserveRuntimeSettings(string existing, string incoming)
        {
            var source = Path.Combine(existing, "Runtime");
            if (!Directory.Exists(source)) return;
            PlainPath(source);
            var dest = Path.Combine(incoming, "Runtime");
            PlainPath(dest);
            Directory.CreateDirectory(dest);
            foreach (var name in new[] { "config.json", "squad.json" })
            {
                var path = Path.Combine(source, name);
                if (!File.Exists(path)) continue;
                PlainPath(path);
                var file = Path.Combine(dest, name);
                PlainPath(file);
                Disk.WriteAtomic(file, Disk.Read(path, 64 * 1024));
            }
        }

        static void WriteRegistration(string mods, bool enabled)
        {
            var path = Path.Combine(mods, "mods.txt");
            PlainPath(path);
            var encoding = new UTF8Encoding(false, true);
            var input = File.Exists(path) ? encoding.GetString(File.ReadAllBytes(path)) : "";
            bool hasBom = input.StartsWith("\uFEFF", StringComparison.Ordinal);
            var body = hasBom ? input.Substring(1) : input;
            const string entry = "StellarCompanions : 1";
            string updated;
            if (!enabled)
                updated = Regex.Replace(body, Registration.ToString() + @"(?:\r?\n|$)", "", Registration.Options);
            else if (Registration.IsMatch(body))
                updated = Registration.Replace(body, entry);
            else
            {
                string newline = body.Contains("\r\n") || body.Length == 0 ? "\r\n" : "\n";
                updated = body + (body.Length != 0 && !body.EndsWith("\n") ? newline : "") + entry + newline;
            }
            if (updated != body) Disk.WriteAtomic(path, (hasBom ? "\uFEFF" : "") + updated);
        }

        static void SwapIntoMods(string incoming, string target, string displaced, string previous)
        {
            var hadPrevious = Directory.Exists(target);
            if (hadPrevious)
            {
                VerifiedVersion(target);
                PreserveRuntimeSettings(target, incoming);
                MoveDirectory(target, displaced);
            }
            else if (!String.Equals(incoming, previous, StringComparison.OrdinalIgnoreCase) && Directory.Exists(previous))
            {
                VerifiedVersion(previous);
                PreserveRuntimeSettings(previous, incoming);
            }
            bool moved = false;
            try
            {
                MoveDirectory(incoming, target);
                moved = true;
                WriteRegistration(Path.GetDirectoryName(target), true);
            }
            catch
            {
                if (moved) MoveDirectory(target, incoming);
                if (hadPrevious) MoveDirectory(displaced, target);
                throw;
            }
            if (hadPrevious)
            {
                // The new version is in place. Keep an interrupted rotation
                // discoverable by the next locked operation instead of failing it.
                try { ReplaceBackup(displaced, previous); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                catch (InvalidDataException) { }
            }
        }

        static string RetiredPath(string previous)
        {
            return Path.Combine(Path.GetDirectoryName(previous), "retired");
        }

        // A backup set aside by an interrupted replacement is restored when it is
        // the only copy, and deleted once a newer backup has taken its place.
        static void RecoverRetired(string previous)
        {
            var retired = RetiredPath(previous);
            PlainPath(retired);
            if (!Directory.Exists(retired)) return;
            if (Directory.Exists(previous)) DeleteTree(retired);
            else MoveDirectory(retired, previous);
        }

        // Replace the backup without a moment in which neither copy exists: set the
        // old backup aside, move the new one in, and only then delete the old one.
        static void ReplaceBackup(string verified, string previous)
        {
            RecoverRetired(previous);
            var retired = RetiredPath(previous);
            bool setAside = false;
            if (Directory.Exists(previous))
            {
                VerifiedVersion(previous);
                MoveDirectory(previous, retired);
                setAside = true;
            }
            try
            {
                MoveDirectory(verified, previous);
            }
            catch
            {
                if (setAside)
                {
                    // On failure the next locked operation restores the set-aside copy.
                    try { MoveDirectory(retired, previous); }
                    catch (IOException) { }
                    catch (UnauthorizedAccessException) { }
                }
                throw;
            }
            if (setAside)
            {
                try { DeleteTree(retired); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }

        static void WithInstallLock(Game game, Action<string, string, string> operation)
        {
            if (game == null) throw new InvalidOperationException("Choose the Stellar Blade game folder first.");
            var loader = game.LoaderRoot;
            if (loader == null) throw new InvalidOperationException("Install a Stellar Blade-compatible UE4SS loader first.");
            VerifyStopped(game);
            var mods = Path.Combine(loader, "Mods");
            var target = Path.Combine(mods, Game.ModName);
            var work = InstallRoot(loader);
            PlainPath(loader);
            PlainPath(mods);
            PlainPath(work);
            Directory.CreateDirectory(work);
            var lockPath = Path.Combine(work, "install.lock");
            PlainPath(lockPath);
            using (var installLock = new FileStream(lockPath, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None))
            {
                PlainPath(target);
                Directory.CreateDirectory(mods);
                var previous = Path.Combine(work, "previous");
                var displaced = Path.Combine(work, "displaced");
                PlainPath(previous);
                PlainPath(displaced);
                RecoverRetired(previous);
                if (Directory.Exists(displaced))
                {
                    VerifiedVersion(displaced);
                    if (Directory.Exists(target)) ReplaceBackup(displaced, previous);
                    else MoveDirectory(displaced, target);
                }
                VerifyStopped(game);
                operation(target, work, previous);
            }
        }
    }
}

