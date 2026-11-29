// Native frame, window placement, and system backdrop for the WebView2 host.
using System;
using System.Diagnostics;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace StellarBladeCompanions
{
    sealed class WindowPlacement
    {
        public const int DefaultWidth = 1180, DefaultHeight = 760;
        public const int MinimumWidth = 980, MinimumHeight = 640;
        public int x { get; set; }
        public int y { get; set; }
        public int width { get; set; }
        public int height { get; set; }
        public bool maximized { get; set; }

        public static int Scale(int logical, int dpi)
        {
            return (int)Math.Round(logical * dpi / 96.0);
        }

        public Rectangle Fit(Rectangle work, int dpi, bool center)
        {
            int w = Math.Min(work.Width, Scale(Math.Max(MinimumWidth, Math.Min(width, 16000)), dpi));
            int h = Math.Min(work.Height, Scale(Math.Max(MinimumHeight, Math.Min(height, 16000)), dpi));
            int left = center ? work.Left + (work.Width - w) / 2 : Math.Max(work.Left, Math.Min(x, work.Right - w));
            int top = center ? work.Top + (work.Height - h) / 2 : Math.Max(work.Top, Math.Min(y, work.Bottom - h));
            return new Rectangle(left, top, w, h);
        }
    }

    static class WindowChrome
    {
        public static void ActivateExistingInstance()
        {
            using (var current = Process.GetCurrentProcess())
            {
                Process[] processes = null;
                try { processes = Process.GetProcessesByName(current.ProcessName); }
                catch (InvalidOperationException) { return; }
                catch (System.ComponentModel.Win32Exception) { return; }
                foreach (var other in processes)
                using (other)
                {
                    try
                    {
                        if (other.Id == current.Id || other.SessionId != current.SessionId
                            || other.MainWindowTitle != "Stellar Companions") continue;
                        var handle = other.MainWindowHandle;
                        if (handle == IntPtr.Zero) continue;
                        if (IsIconic(handle)) ShowWindowAsync(handle, 9); // SW_RESTORE
                        SetForegroundWindow(handle);
                    }
                    catch (InvalidOperationException) { } // The prior instance can exit during an update.
                    catch (System.ComponentModel.Win32Exception) { }
                }
            }
        }

        [DllImport("user32.dll")]
        static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")]
        static extern bool ShowWindowAsync(IntPtr hwnd, int command);
        [DllImport("user32.dll")]
        static extern bool SetForegroundWindow(IntPtr hwnd);

        const int SystemBackdropType = 38;
        const int TransientWindow = 3;
        const int NoBackdrop = 1;
        const int Nccalcsize = 0x0083;
        const int Nclbuttondown = 0x00A1;
        const int HitCaption = 2;
        const uint MonitorDefaultToNearest = 2;
        public static readonly Color Fallback = Color.FromArgb(243, 246, 249);

        public static bool TryBackdrop(int build, bool highContrast, Func<int> enable)
        {
            if (build < 22621 || highContrast) return false;
            try { return enable() == 0; }
            catch (DllNotFoundException) { return false; }
            catch (EntryPointNotFoundException) { return false; }
        }

        public static bool TryBackdrop(IntPtr window)
        {
            return TryBackdrop(Environment.OSVersion.Version.Build, SystemInformation.HighContrast, () =>
            {
                int material = TransientWindow;
                int result = DwmSetWindowAttribute(window, SystemBackdropType, ref material, sizeof(int));
                if (result != 0) return result;
                var margins = new Margins { left = -1, right = -1, top = -1, bottom = -1 };
                result = DwmExtendFrameIntoClientArea(window, ref margins);
                if (result != 0) ResetBackdrop(window);
                return result;
            });
        }

        public static void ResetBackdrop(IntPtr window)
        {
            int material = NoBackdrop;
            DwmSetWindowAttribute(window, SystemBackdropType, ref material, sizeof(int));
            var margins = new Margins();
            DwmExtendFrameIntoClientArea(window, ref margins);
        }

        public static int Dpi(Screen screen)
        {
            try
            {
                uint x, y;
                var bounds = screen.Bounds;
                var point = new NativePoint { x = bounds.Left + bounds.Width / 2, y = bounds.Top + bounds.Height / 2 };
                var monitor = MonitorFromPoint(point, MonitorDefaultToNearest);
                if (GetDpiForMonitor(monitor, 0, out x, out y) == 0 && x >= 96 && x <= 768) return (int)x;
            }
            catch (DllNotFoundException) { }
            catch (EntryPointNotFoundException) { }
            return 96;
        }

        public static void Drag(IntPtr window)
        {
            if ((Control.MouseButtons & MouseButtons.Left) == 0) return;
            ReleaseCapture();
            var cursor = Cursor.Position;
            var packed = unchecked((int)(((uint)cursor.Y & 0xffff) << 16 | ((uint)cursor.X & 0xffff)));
            PostMessage(window, Nclbuttondown, new IntPtr(HitCaption), new IntPtr(packed));
        }

        public static bool HasCustomFrame(Message message)
        {
            return message.Msg == Nccalcsize && message.WParam != IntPtr.Zero;
        }

        public static Rectangle ProposedFrame(Message message)
        {
            var r = (NativeRect)Marshal.PtrToStructure(message.LParam, typeof(NativeRect));
            return Rectangle.FromLTRB(r.left, r.top, r.right, r.bottom);
        }

        public static void RemoveCaption(ref Message message, Rectangle proposed)
        {
            // Keep the native resize border of a sizable window. The top inset
            // matches the left inset once the standard caption has been removed.
            var r = (NativeRect)Marshal.PtrToStructure(message.LParam, typeof(NativeRect));
            if (IsZoomed(message.HWnd))
            {
                var work = Screen.FromRectangle(proposed).WorkingArea;
                r = new NativeRect { left = work.Left, top = work.Top, right = work.Right, bottom = work.Bottom };
            }
            else
            {
                r.top = proposed.Top + Math.Max(0, r.left - proposed.Left);
            }
            Marshal.StructureToPtr(r, message.LParam, false);
            message.Result = IntPtr.Zero;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct NativeRect { public int left, top, right, bottom; }
        [StructLayout(LayoutKind.Sequential)]
        struct Margins { public int left, right, top, bottom; }
        [StructLayout(LayoutKind.Sequential)]
        struct NativePoint { public int x, y; }

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int length);
        [DllImport("dwmapi.dll")]
        static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref Margins margins);
        [DllImport("user32.dll")]
        static extern bool IsZoomed(IntPtr hwnd);
        [DllImport("user32.dll")]
        static extern bool ReleaseCapture();
        [DllImport("user32.dll")]
        static extern bool PostMessage(IntPtr hwnd, int message, IntPtr wparam, IntPtr lparam);
        [DllImport("user32.dll")]
        static extern IntPtr MonitorFromPoint(NativePoint point, uint flags);
        [DllImport("shcore.dll")]
        static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint dpiX, out uint dpiY);
    }
}
