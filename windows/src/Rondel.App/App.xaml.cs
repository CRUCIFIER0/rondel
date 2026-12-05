using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using Rondel.App.Native;
using Rondel.App.Platform;
using Rondel.App.Ring;
using Rondel.App.Ui;
using Rondel.Core;
using Menu = Rondel.Core.Menu;
using MenuItem = Rondel.Core.MenuItem;
using Trigger = Rondel.Core.Trigger;
using Forms = System.Windows.Forms;
using Point = System.Windows.Point;

namespace Rondel.App;

/// Tray app: hook → selection → ring → action → toast (port of main.swift's AppDelegate).
public partial class App : Application
{
    MouseHook? hook;
    Forms.NotifyIcon? tray;
    Mutex? single;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        Core.Platform.Current = WindowsPlatform.Create();

        // Headless mode, same as the Mac app: Rondel.exe --cli <command> [options] file…
        if (e.Args.Length > 1 && e.Args[0] == "--cli")
        {
            Win32.AttachConsole(-1);
            Shutdown(Cli.Run(e.Args));
            return;
        }

        single = new Mutex(true, "Rondel.SingleInstance", out var first);
        if (!first) { Shutdown(); return; }

        Summarizer.Show = (s, file) => SummaryWindow.ShowWindow(s, file);
        RingWindow.CommandChosen += (cmd, files, at) => Perform(cmd, files, at);
        SetupTray();

        hook = new MouseHook(Dispatcher);
        hook.Triggered += OnTrigger;
        hook.TriggerReleased += () => RingWindow.Current?.TriggerReleased();
        hook.OtherClick += () => RingWindow.Current?.ClickedElsewhere();
        hook.Start();
        Log.Write($"launch: {Environment.ProcessPath}");

        if (!Prefs.Current.OnboardingComplete) WelcomeWindow.ShowWindow();
    }

    // MARK: Trigger flow

    void OnTrigger(Win32.POINT pt, Trigger trigger)
    {
        Log.Write($"trigger {trigger} at {pt.X},{pt.Y}");
        // 1. If the item under the pointer is already selected, keep a multi-selection intact.
        if (ExplorerBridge.PointerOnSelection(pt) && Menus.For(ExplorerBridge.SelectedPaths(pt), trigger) is { } menu)
        {
            RingWindow.Show(menu, pt);
            return;
        }
        // 2. Otherwise select what's under the pointer, like a normal right-click would, then read the selection.
        Win32.LeftClick();
        var timer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(160) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            var paths = ExplorerBridge.SelectedPaths(pt);
            Log.Write($"  selection: {string.Join(", ", paths.Select(Path.GetFileName))}");
            if (Menus.For(paths, trigger) is { } m) RingWindow.Show(m, pt);
            else Win32.RightClick(); // nothing selected: hand the click back to Explorer
        };
        timer.Start();
    }

    // MARK: Actions

    void Perform(Command command, IReadOnlyList<string> files, Point at)
    {
        if (Interactive(command, files, at)) return;
        if (Dialogs.OptionsFor(command, files) is not { } options) return; // cancelled
        var job = new Job(command, files);
        Toast.Working(Workers.Progress(command, files), at, job);
        Task.Run(() =>
        {
            var outcome = JobRunner.Execute(job, options);
            Log.Write($"{command.CliName} → {(outcome.Result.IsError ? "ERROR " : "")}{outcome.Result.Message}");
            Dispatcher.BeginInvoke(() =>
            {
                var id = History.Shared.Record(job, outcome);
                if (!outcome.Cancelled && Prefs.Current.PlayDoneSound)
                    (outcome.Result.IsError ? System.Media.SystemSounds.Exclamation : System.Media.SystemSounds.Asterisk).Play();
                if (Prefs.Current.RevealWhenDone && !outcome.Result.IsError && outcome.Result.Outputs.Count > 0) Toast.Reveal(outcome.Result.Outputs);
                Toast.Finish(outcome.Result, command.Tint, id, outcome.Failures.Count);
            });
        });
    }

    /// Instant actions and ones that open a window instead of running a job.
    bool Interactive(Command command, IReadOnlyList<string> files, Point at)
    {
        switch (command)
        {
            case Command.Pdf { A: PdfAction.Organize }:
                try { OrganizeWindow.ShowWindow(files); }
                catch (Exception e) { Toast.Flash(e.Message, "", System.Windows.Media.Colors.Orange, at); }
                return true;
            case Command.File { T: FileTool.CopyPath } or Command.Folder { T: FolderTool.CopyPath }:
                Toast.Flash(FileTools.CopyPath(files), "", Theme.Hex(Command.Accent), at);
                return true;
            case Command.File { T: FileTool.Share }:
                Share.Show(files);
                return true;
            case Command.File { T: FileTool.Preview }:
                foreach (var f in files.Take(5)) Kit.Open(f);
                return true;
            case Command.File { T: FileTool.Reveal }:
                Toast.Reveal(files);
                return true;
            case Command.Folder { T: FolderTool.LargestFiles }:
                LargestFilesWindow.ShowWindow(files, at);
                return true;
        }
        return false;
    }

    // MARK: Tray

    void SetupTray()
    {
        using var iconStream = GetResourceStream(new Uri("pack://application:,,,/Assets/Rondel.ico"))!.Stream;
        tray = new Forms.NotifyIcon { Icon = new System.Drawing.Icon(iconStream), Text = "Rondel", Visible = true };
        var menu = new Forms.ContextMenuStrip();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            void Hint(string text) => menu.Items.Add(new Forms.ToolStripMenuItem(text) { Enabled = false });
            if (Prefs.Current.TriggerShift) Hint("Shift + right-click  ·  convert");
            if (Prefs.Current.TriggerCtrl) Hint("Ctrl + right-click  ·  tools for that file type");
            if (Prefs.Current.TriggerAlt) Hint("Alt + right-click  ·  any file or folder");
            menu.Items.Add(new Forms.ToolStripSeparator());
            menu.Items.Add(hook?.IsRunning == true ? new Forms.ToolStripMenuItem("Active") { Enabled = false } : new Forms.ToolStripMenuItem("Not active — restart Rondel"));
            menu.Items.Add(new Forms.ToolStripSeparator());
            menu.Items.Add("History…", null, (_, _) => HistoryWindow.ShowWindow());
            menu.Items.Add("Settings…", null, (_, _) => SettingsWindow.ShowWindow());
            menu.Items.Add("Welcome Guide…", null, (_, _) => WelcomeWindow.ShowWindow());
            menu.Items.Add(new Forms.ToolStripSeparator());
            menu.Items.Add("Quit Rondel", null, (_, _) => { tray!.Visible = false; hook?.Dispose(); Shutdown(); });
        };
        menu.Items.Add("…"); // populated on Opening
        tray.ContextMenuStrip = menu;
        tray.DoubleClick += (_, _) => SettingsWindow.ShowWindow();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        hook?.Dispose();
        if (tray != null) tray.Visible = false;
        HoverSound.Shared.Dispose();
        base.OnExit(e);
    }
}

/// Windows Share sheet (replaces AirDrop) via IDataTransferManagerInterop.
internal static class Share
{
    [ComImport, Guid("3A3DCD6C-3EAB-43DC-BCDE-45671CE800C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDataTransferManagerInterop
    {
        IntPtr GetForWindow(IntPtr appWindow, ref Guid riid);
        void ShowShareUIForWindow(IntPtr appWindow);
    }

    static Window? anchor;

    public static void Show(IReadOnlyList<string> files)
    {
        try
        {
            anchor ??= new Window { Width = 1, Height = 1, WindowStyle = WindowStyle.None, ShowInTaskbar = false, Left = -10000, Top = -10000 };
            anchor.Show();
            var hwnd = new System.Windows.Interop.WindowInteropHelper(anchor).Handle;
            var interop = Windows.ApplicationModel.DataTransfer.DataTransferManager.As<IDataTransferManagerInterop>();
            var iid = new Guid("A5CAEE9B-8708-49D1-8D36-67D25A8DA00C");
            var manager = WinRT.MarshalInterface<Windows.ApplicationModel.DataTransfer.DataTransferManager>.FromAbi(interop.GetForWindow(hwnd, ref iid));
            manager.DataRequested += async (_, args) =>
            {
                var deferral = args.Request.GetDeferral();
                args.Request.Data.Properties.Title = files.Count == 1 ? Path.GetFileName(files[0]) : $"{files.Count} files";
                var items = new List<Windows.Storage.IStorageItem>();
                foreach (var f in files) items.Add(await Windows.Storage.StorageFile.GetFileFromPathAsync(f));
                args.Request.Data.SetStorageItems(items);
                deferral.Complete();
            };
            interop.ShowShareUIForWindow(hwnd);
        }
        catch (Exception e)
        {
            Log.Write($"share failed: {e.Message}");
            Toast.Reveal(files);
        }
    }
}
