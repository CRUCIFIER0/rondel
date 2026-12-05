using System.Windows;
using System.Windows.Controls;
using Rondel.Core;
using Menu = Rondel.Core.Menu;
using MenuItem = Rondel.Core.MenuItem;
using Trigger = Rondel.Core.Trigger;

namespace Rondel.App.Ui;

/// Small modal prompts (port of Prompt.swift): choices, time ranges, passwords, rename.
internal static class Dialogs
{
    /// `validate` returns an error message to show (and keep the dialog open), or null to accept.
    static Window Frame(string title, string message, UIElement input, string okText, out Func<bool> run, Func<string?>? validate = null)
    {
        var w = new Window
        {
            Title = "Rondel", Width = 420, SizeToContent = SizeToContent.Height, ResizeMode = ResizeMode.NoResize,
            WindowStartupLocation = WindowStartupLocation.CenterScreen, Topmost = true, ShowInTaskbar = false,
        };
        var stack = new StackPanel { Margin = new Thickness(22) };
        stack.Children.Add(new TextBlock { Text = title, FontSize = 16, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap });
        var info = new TextBlock { Text = message, Opacity = 0.7, Margin = new Thickness(0, 6, 0, 14), TextWrapping = TextWrapping.Wrap };
        stack.Children.Add(info);
        stack.Children.Add(input);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 18, 0, 0) };
        var cancel = new Button { Content = "Cancel", MinWidth = 84, Margin = new Thickness(0, 0, 8, 0), IsCancel = true };
        var ok = new Button { Content = okText, MinWidth = 84, IsDefault = true };
        ok.Click += (_, _) =>
        {
            if (validate?.Invoke() is { } error) { info.Text = error; info.Opacity = 1; info.Foreground = System.Windows.Media.Brushes.OrangeRed; return; }
            w.DialogResult = true;
        };
        buttons.Children.Add(cancel); buttons.Children.Add(ok);
        stack.Children.Add(buttons);
        w.Content = stack;
        run = () => w.ShowDialog() == true;
        return w;
    }

    public static int? Choose(string title, string message, string[] options, int selected = 0)
    {
        var box = new ComboBox { ItemsSource = options, SelectedIndex = selected };
        Frame(title, message, box, "OK", out var run);
        return run() ? box.SelectedIndex : null;
    }

    public static (double, double)? TimeRange(string title, double duration)
    {
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(60) });
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        grid.RowDefinitions.Add(new RowDefinition()); grid.RowDefinitions.Add(new RowDefinition());
        var start = new TextBox { Text = "0:00", Margin = new Thickness(0, 0, 0, 8) };
        var end = new TextBox { Text = Format(duration) };
        void Add(UIElement e, int r, int c) { Grid.SetRow(e, r); Grid.SetColumn(e, c); grid.Children.Add(e); }
        Add(new TextBlock { Text = "Start", VerticalAlignment = VerticalAlignment.Center }, 0, 0); Add(start, 0, 1);
        Add(new TextBlock { Text = "End", VerticalAlignment = VerticalAlignment.Center }, 1, 0); Add(end, 1, 1);
        (double, double)? result = null;
        Frame(title, $"Length: {Format(duration)}. Use m:ss or seconds.", grid, "Trim", out var run, () =>
        {
            if (Parse(start.Text) is { } s && Parse(end.Text) is { } e && s >= 0 && e > s && s < duration) { result = (s, Math.Min(e, duration)); return null; }
            return $"End must be after start, within {Format(duration)}.";
        });
        start.Loaded += (_, _) => start.Focus();
        return run() ? result : null;
    }

    public static string Format(double seconds)
    {
        var t = TimeSpan.FromSeconds(Math.Max(0, seconds));
        return t.Hours > 0 ? $"{t.Hours}:{t.Minutes:00}:{t.Seconds:00}" : $"{t.Minutes}:{t.Seconds:00}";
    }

    static double? Parse(string text)
    {
        double total = 0;
        foreach (var part in text.Trim().Split(':'))
        {
            if (!double.TryParse(part, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v)) return null;
            total = total * 60 + v;
        }
        return total;
    }

    public static string? Password(string title, string info, bool confirm)
    {
        var stack = new StackPanel();
        var p1 = new PasswordBox();
        var p2 = new PasswordBox { Margin = new Thickness(0, 8, 0, 0) };
        stack.Children.Add(p1);
        if (confirm) stack.Children.Add(p2);
        Frame(title, info, stack, "OK", out var run, () =>
            p1.Password.Length == 0 ? "Enter a password." : confirm && p1.Password != p2.Password ? "Passwords didn't match — try again." : null);
        p1.Loaded += (_, _) => p1.Focus();
        return run() ? p1.Password : null;
    }

    public static string? Rename(IReadOnlyList<string> files)
    {
        var single = files.Count == 1;
        var first = files[0].TrimEnd('\\', '/');
        var box = new TextBox { Text = single ? System.IO.Path.GetFileNameWithoutExtension(first) : $"{System.IO.Path.GetFileName(System.IO.Path.GetDirectoryName(first))} ###" };
        Frame(single ? $"Rename “{System.IO.Path.GetFileName(first)}”" : $"Rename {files.Count} items",
              single ? "The extension is kept if you leave it off." : "Use ### where the number goes (e.g. “Trip ###” → Trip 001, Trip 002…).",
              box, "Rename", out var run);
        box.Loaded += (_, _) => { box.Focus(); box.SelectAll(); };
        if (!run()) return null;
        var name = box.Text.Trim();
        return name.Length == 0 ? null : name;
    }

    public static void Inform(string title, string message) => MessageBox.Show(message, title, MessageBoxButton.OK, MessageBoxImage.Information);

    /// Options a command needs before it runs (port of Workers.options). Null = cancelled.
    public static ActionOptions? OptionsFor(Command command, IReadOnlyList<string> files) => command switch
    {
        Command.Pdf { A: PdfAction.Protect } => Password("Protect with password", "Anyone opening the PDF will need this password.", true) is { } p ? new ActionOptions.Password(p) : null,
        Command.Pdf { A: PdfAction.Unlock } => !files.Any(PdfWorker.IsLocked) ? new ActionOptions.Password("")
            : Password("Unlock PDF", "Enter the PDF's current password.", false) is { } u ? new ActionOptions.Password(u) : null,
        Command.Video { T: VideoTool.Trim } or Command.Audio { T: AudioTool.Trim } => Duration(files[0]) is var d && d > 0
            ? TimeRange($"Trim “{System.IO.Path.GetFileName(files[0])}”", d) is { } r ? new ActionOptions.Range(r.Item1, r.Item2) : null
            : ActionOptions.Empty,
        Command.Video { T: VideoTool.Crop } => Choose("Crop video", "Choose a shape. Crops are centred.", Workers.CropChoices) is { } c ? new ActionOptions.Choice(c) : null,
        Command.Video { T: VideoTool.Speed } => Choose("Change speed", "Audio pitch is preserved.", Workers.SpeedChoices, 3) is { } c ? new ActionOptions.Choice(c) : null,
        Command.Video { T: VideoTool.Snapshot } => Choose("Snapshot", "Save still frames as images.", Workers.SnapshotChoices) is { } c ? new ActionOptions.Choice(c) : null,
        Command.Video { T: VideoTool.Split } => Choose("Split video", "Each part is re-encoded so the cuts land exactly.", Workers.SplitChoices) is { } c ? new ActionOptions.Choice(c) : null,
        Command.Audio { T: AudioTool.Channels } => Choose("Channels", "Choose how to remix the channels.", Workers.ChannelChoices) is { } c ? new ActionOptions.Choice(c) : null,
        Command.File { T: FileTool.Rename } or Command.Folder { T: FolderTool.Rename } => Rename(files) is { } n ? new ActionOptions.Text(n) : null,
        Command.Folder { T: FolderTool.BatchConvert } => BatchPlan(files),
        _ => ActionOptions.Empty,
    };

    static double Duration(string file) { try { return MediaWorker.ProbeFile(file).Duration; } catch { return 0; } }

    static ActionOptions? BatchPlan(IReadOnlyList<string> folders)
    {
        var plans = FolderWorker.Plans(folders);
        if (plans.Count == 0) { Inform("Nothing to convert", "These folders have no images, videos, audio, documents, PDFs or spreadsheets."); return null; }
        return Choose("Convert everything inside", "Results go into a new folder next to this one, keeping sub-folders. Originals stay untouched.",
                      plans.Select(p => p.Label).ToArray()) is { } i ? new ActionOptions.Text(plans[i].Key) : null;
    }
}
