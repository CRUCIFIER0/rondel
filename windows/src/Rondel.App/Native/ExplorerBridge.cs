using System.Runtime.InteropServices;
using System.Windows.Automation;
using Rondel.Core;

namespace Rondel.App.Native;

/// Asks File Explorer which files are selected (port of FinderBridge.swift).
/// Works for Explorer windows (including Windows 11 tabs) and the desktop.
internal static class ExplorerBridge
{
    // --- COM interfaces we need (minimal declarations) ---

    [ComImport, Guid("6D5140C1-7436-11CE-8034-00AA006009FA"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IServiceProvider { [PreserveSig] int QueryService(ref Guid service, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out object obj); }

    [ComImport, Guid("000214E2-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellBrowser { [PreserveSig] int GetWindow(out IntPtr hwnd); }

    [ComImport, Guid("85CB6900-4D95-11CF-960C-0080C7F4EE85"), InterfaceType(ComInterfaceType.InterfaceIsIDispatch)]
    interface IShellWindows
    {
        int Count { get; }
        [return: MarshalAs(UnmanagedType.IDispatch)] object Item(object index);
        object _NewEnum();
        void Register(object disp, int hwnd, int cls, out int cookie);
        void RegisterPending(int tid, object loc, object locRoot, int cls, out int cookie);
        void Revoke(int cookie);
        void OnNavigate(int cookie, object loc);
        void OnActivated(int cookie, bool active);
        [return: MarshalAs(UnmanagedType.IDispatch)] object FindWindowSW(object loc, object locRoot, int cls, out int hwnd, int options);
    }

    static readonly Guid SID_STopLevelBrowser = new("4C96BE40-915C-11CF-99D3-00AA004AE837");
    static readonly Guid IID_IShellBrowser = new("000214E2-0000-0000-C000-000000000046");
    const int SWC_DESKTOP = 8, SWFO_NEEDDISPATCH = 1;

    public enum Failure { None, NotExplorer, Failed }

    /// Selected paths in the Explorer window (or desktop) under `pt`.
    public static List<string> SelectedPaths(Win32.POINT pt)
    {
        var root = Win32.GetAncestor(Win32.WindowFromPoint(pt), Win32.GA_ROOT);
        var cls = Win32.ClassName(root);
        try
        {
            return cls is "Progman" or "WorkerW" ? DesktopSelection() : WindowSelection(root);
        }
        catch (Exception e) { Log.Write($"selection failed: {e.Message}"); return new(); }
    }

    static List<string> WindowSelection(IntPtr root)
    {
        // The visible tab of a (possibly tabbed) Explorer window.
        var activeTab = IntPtr.Zero;
        for (var tab = Win32.FindWindowExW(root, IntPtr.Zero, "ShellTabWindowClass", null); tab != IntPtr.Zero;
             tab = Win32.FindWindowExW(root, tab, "ShellTabWindowClass", null))
            if (Win32.IsWindowVisible(tab)) { activeTab = tab; break; }

        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application")!)!;
        dynamic windows = shell.Windows();
        dynamic? match = null;
        foreach (dynamic w in windows)
        {
            try
            {
                if ((IntPtr)(long)w.HWND != root) continue;
                if (activeTab != IntPtr.Zero && TabHandle(w) is IntPtr h && h != activeTab) continue;
                match = w;
                break;
            }
            catch { }
        }
        if (match == null) return new();
        var paths = new List<string>();
        foreach (dynamic item in match.Document.SelectedItems()) paths.Add((string)item.Path);
        return paths;
    }

    /// The tab window behind a ShellWindows entry (IServiceProvider → IShellBrowser → GetWindow).
    static IntPtr? TabHandle(object shellWindow)
    {
        try
        {
            if (shellWindow is not IServiceProvider sp) return null;
            var sid = SID_STopLevelBrowser; var iid = IID_IShellBrowser;
            if (sp.QueryService(ref sid, ref iid, out var browserObj) != 0) return null;
            return ((IShellBrowser)browserObj).GetWindow(out var hwnd) == 0 ? hwnd : null;
        }
        catch { return null; }
    }

    static List<string> DesktopSelection()
    {
        var windows = (IShellWindows)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("9BA05972-F6A8-11CF-A442-00A0C90A8F39"))!)!;
        object loc = 0x0000; // CSIDL_DESKTOP
        dynamic desktop = windows.FindWindowSW(loc, null!, SWC_DESKTOP, out _, SWFO_NEEDDISPATCH);
        var paths = new List<string>();
        foreach (dynamic item in desktop.Document.SelectedItems()) paths.Add((string)item.Path);
        return paths;
    }

    /// Whether the item under the pointer is already selected (keeps a multi-selection intact).
    public static bool PointerOnSelection(Win32.POINT pt)
    {
        try
        {
            var el = AutomationElement.FromPoint(new System.Windows.Point(pt.X, pt.Y));
            for (var i = 0; el != null && i < 4; i++, el = TreeWalker.ControlViewWalker.GetParent(el))
                if (el.TryGetCurrentPattern(SelectionItemPattern.Pattern, out var p)) return ((SelectionItemPattern)p).Current.IsSelected;
        }
        catch { }
        return false;
    }
}
