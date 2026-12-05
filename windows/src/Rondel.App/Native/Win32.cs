using System.Runtime.InteropServices;
using System.Text;

namespace Rondel.App.Native;

/// Win32 interop used by the hook, Explorer bridge and glass windows.
internal static partial class Win32
{
    public const int WH_MOUSE_LL = 14;
    public const int WM_LBUTTONDOWN = 0x0201, WM_RBUTTONDOWN = 0x0204, WM_RBUTTONUP = 0x0205, WM_MBUTTONDOWN = 0x0207, WM_MOUSEWHEEL = 0x020A;
    public const int VK_SHIFT = 0x10, VK_CONTROL = 0x11, VK_MENU = 0x12, VK_LWIN = 0x5B, VK_RWIN = 0x5C;
    public const uint GA_ROOT = 2;
    public const uint LLMHF_INJECTED = 0x01;
    /// Marks clicks we synthesize so the hook ignores them.
    public static readonly IntPtr RondelMarker = new(0x0B17F00D);

    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct MSLLHOOKSTRUCT { public POINT pt; public uint mouseData, flags, time; public IntPtr dwExtraInfo; }

    public delegate IntPtr LowLevelMouseProc(int nCode, IntPtr wParam, IntPtr lParam);

    [LibraryImport("user32.dll", SetLastError = true)] public static partial IntPtr SetWindowsHookExW(int idHook, LowLevelMouseProc lpfn, IntPtr hMod, uint dwThreadId);
    [LibraryImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] public static partial bool UnhookWindowsHookEx(IntPtr hhk);
    [LibraryImport("user32.dll")] public static partial IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);
    [LibraryImport("kernel32.dll", StringMarshalling = StringMarshalling.Utf16)] public static partial IntPtr GetModuleHandleW(string? name);
    [LibraryImport("user32.dll")] public static partial short GetAsyncKeyState(int vKey);
    [LibraryImport("user32.dll")] public static partial IntPtr WindowFromPoint(POINT p);
    [LibraryImport("user32.dll")] public static partial IntPtr GetAncestor(IntPtr hwnd, uint flags);
    [LibraryImport("user32.dll")] public static partial uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [LibraryImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] public static partial bool GetCursorPos(out POINT p);
    [LibraryImport("user32.dll", StringMarshalling = StringMarshalling.Utf16)] public static partial IntPtr FindWindowExW(IntPtr parent, IntPtr after, string? cls, string? title);
    [LibraryImport("user32.dll")][return: MarshalAs(UnmanagedType.Bool)] public static partial bool IsWindowVisible(IntPtr hwnd);
    [LibraryImport("user32.dll")] public static partial int SetWindowRgn(IntPtr hwnd, IntPtr hrgn, [MarshalAs(UnmanagedType.Bool)] bool redraw);
    [LibraryImport("gdi32.dll")] public static partial IntPtr CreateEllipticRgn(int x1, int y1, int x2, int y2);
    [LibraryImport("gdi32.dll")] public static partial IntPtr CreateRoundRectRgn(int x1, int y1, int x2, int y2, int w, int h);
    [LibraryImport("user32.dll")] public static partial int GetSystemMetrics(int index);
    [LibraryImport("kernel32.dll")][return: MarshalAs(UnmanagedType.Bool)] public static partial bool AttachConsole(int pid);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);

    public static string ClassName(IntPtr hwnd)
    {
        var sb = new StringBuilder(256);
        GetClassName(hwnd, sb, sb.Capacity);
        return sb.ToString();
    }

    public static bool KeyDown(int vk) => (GetAsyncKeyState(vk) & 0x8000) != 0;

    // MARK: SendInput (select the item under the pointer, replay a plain right-click)

    [StructLayout(LayoutKind.Sequential)]
    struct MOUSEINPUT { public int dx, dy; public uint mouseData, dwFlags, time; public IntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Sequential)]
    struct INPUT { public uint type; public MOUSEINPUT mi; public long pad; }
    [DllImport("user32.dll")] static extern uint SendInput(uint n, INPUT[] inputs, int size);

    const uint MOUSEEVENTF_LEFTDOWN = 0x02, MOUSEEVENTF_LEFTUP = 0x04, MOUSEEVENTF_RIGHTDOWN = 0x08, MOUSEEVENTF_RIGHTUP = 0x10;

    static void Click(uint down, uint up)
    {
        var inputs = new[]
        {
            new INPUT { type = 0, mi = new MOUSEINPUT { dwFlags = down, dwExtraInfo = RondelMarker } },
            new INPUT { type = 0, mi = new MOUSEINPUT { dwFlags = up, dwExtraInfo = RondelMarker } },
        };
        SendInput(2, inputs, Marshal.SizeOf<INPUT>());
    }
    public static void LeftClick() => Click(MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP);
    public static void RightClick() => Click(MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP);

    // MARK: Acrylic glass behind a window (Windows 10 1803+ / 11)

    enum AccentState { ACCENT_ENABLE_BLURBEHIND = 3, ACCENT_ENABLE_ACRYLICBLURBEHIND = 4 }
    [StructLayout(LayoutKind.Sequential)] struct AccentPolicy { public AccentState AccentState; public int AccentFlags; public uint GradientColor; public int AnimationId; }
    [StructLayout(LayoutKind.Sequential)] struct WindowCompositionAttributeData { public int Attribute; public IntPtr Data; public int SizeOfData; }
    [DllImport("user32.dll")] static extern int SetWindowCompositionAttribute(IntPtr hwnd, ref WindowCompositionAttributeData data);

    /// Frosted acrylic behind the window; `tint` is AABBGGRR.
    public static void EnableAcrylic(IntPtr hwnd, uint tint)
    {
        var accent = new AccentPolicy { AccentState = AccentState.ACCENT_ENABLE_ACRYLICBLURBEHIND, GradientColor = tint, AccentFlags = 2 };
        var size = Marshal.SizeOf(accent);
        var ptr = Marshal.AllocHGlobal(size);
        try
        {
            Marshal.StructureToPtr(accent, ptr, false);
            var data = new WindowCompositionAttributeData { Attribute = 19, Data = ptr, SizeOfData = size }; // WCA_ACCENT_POLICY
            SetWindowCompositionAttribute(hwnd, ref data);
        }
        finally { Marshal.FreeHGlobal(ptr); }
    }

    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
    /// Windows 11 rounded corners for normal windows.
    public static void RoundCorners(IntPtr hwnd) { var v = 2; DwmSetWindowAttribute(hwnd, 33, ref v, sizeof(int)); }
    /// Windows 11 Mica backdrop for normal windows.
    public static void Mica(IntPtr hwnd) { var v = 2; DwmSetWindowAttribute(hwnd, 38, ref v, sizeof(int)); }
}
