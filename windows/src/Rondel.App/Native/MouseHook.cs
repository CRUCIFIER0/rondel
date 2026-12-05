using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Threading;
using Rondel.Core;

namespace Rondel.App.Native;

/// Global low-level mouse hook (port of EventTap.swift): catches Shift/Ctrl/Alt + right-click over
/// File Explorer or the desktop and swallows it so Explorer's own context menu never opens.
internal sealed class MouseHook : IDisposable
{
    public event Action<Win32.POINT, Trigger>? Triggered;
    public event Action? TriggerReleased;
    /// Any other click while the ring is open (dismisses it).
    public event Action? OtherClick;

    readonly Win32.LowLevelMouseProc proc;
    readonly Dispatcher dispatcher;
    IntPtr hook;
    bool swallowNextRightUp;

    public MouseHook(Dispatcher dispatcher)
    {
        this.dispatcher = dispatcher;
        proc = Callback; // keep the delegate alive for the life of the hook
    }

    public bool IsRunning => hook != IntPtr.Zero;

    public bool Start()
    {
        if (hook != IntPtr.Zero) return true;
        hook = Win32.SetWindowsHookExW(Win32.WH_MOUSE_LL, proc, Win32.GetModuleHandleW(null), 0);
        Log.Write(hook == IntPtr.Zero ? $"hook failed: {Marshal.GetLastWin32Error()}" : "mouse hook started");
        return hook != IntPtr.Zero;
    }

    IntPtr Callback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0)
        {
            var info = Marshal.PtrToStructure<Win32.MSLLHOOKSTRUCT>(lParam);
            var msg = (int)wParam;
            var ours = info.dwExtraInfo == Win32.RondelMarker;

            if (msg == Win32.WM_RBUTTONDOWN && !ours && Classify() is { } trigger && Prefs.Current.Trigger(trigger) && IsExplorer(info.pt))
            {
                swallowNextRightUp = true;
                var pt = info.pt;
                dispatcher.BeginInvoke(() => Triggered?.Invoke(pt, trigger));
                return 1; // swallow: Explorer never sees this right-click
            }
            if (msg == Win32.WM_RBUTTONUP && swallowNextRightUp)
            {
                swallowNextRightUp = false;
                dispatcher.BeginInvoke(() => TriggerReleased?.Invoke());
                return 1;
            }
            if (!ours && msg is Win32.WM_LBUTTONDOWN or Win32.WM_RBUTTONDOWN or Win32.WM_MBUTTONDOWN or Win32.WM_MOUSEWHEEL)
                dispatcher.BeginInvoke(() => OtherClick?.Invoke());
        }
        return Win32.CallNextHookEx(hook, nCode, wParam, lParam);
    }

    /// Exactly one of Shift / Ctrl / Alt (and no Win key).
    static Trigger? Classify()
    {
        bool shift = Win32.KeyDown(Win32.VK_SHIFT), ctrl = Win32.KeyDown(Win32.VK_CONTROL), alt = Win32.KeyDown(Win32.VK_MENU);
        if (Win32.KeyDown(Win32.VK_LWIN) || Win32.KeyDown(Win32.VK_RWIN)) return null;
        var count = (shift ? 1 : 0) + (ctrl ? 1 : 0) + (alt ? 1 : 0);
        if (count != 1) return null;
        return shift ? Trigger.Shift : ctrl ? Trigger.Ctrl : Trigger.Alt;
    }

    static readonly HashSet<string> ExplorerRoots = new() { "CabinetWClass", "ExploreWClass", "Progman", "WorkerW" };

    /// True when the window under the point is a File Explorer window or the desktop.
    public static bool IsExplorer(Win32.POINT pt)
    {
        var hwnd = Win32.WindowFromPoint(pt);
        if (hwnd == IntPtr.Zero) return false;
        var root = Win32.GetAncestor(hwnd, Win32.GA_ROOT);
        if (!ExplorerRoots.Contains(Win32.ClassName(root))) return false;
        Win32.GetWindowThreadProcessId(root, out var pid);
        try { return Process.GetProcessById((int)pid).ProcessName.Equals("explorer", StringComparison.OrdinalIgnoreCase); }
        catch { return false; }
    }

    public void Dispose()
    {
        if (hook != IntPtr.Zero) Win32.UnhookWindowsHookEx(hook);
        hook = IntPtr.Zero;
    }
}
