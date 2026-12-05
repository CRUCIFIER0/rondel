using System.Collections.ObjectModel;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using Rondel.App.Native;
using Rondel.App.Platform;
using Rondel.App.Ring;
using Rondel.Core;
using Menu = Rondel.Core.Menu;
using MenuItem = Rondel.Core.MenuItem;
using Trigger = Rondel.Core.Trigger;
using PdfSharp.Pdf;
using PdfSharp.Pdf.IO;

namespace Rondel.App.Ui;

/// Tiny UI kit for the code-built windows (Windows 11 look via the Fluent theme + Mica).
internal static class Kit
{
    public static Window Window(string title, double w, double h)
    {
        var win = new System.Windows.Window { Title = title, Width = w, Height = h, MinWidth = w * 0.8, MinHeight = h * 0.7,
                                              WindowStartupLocation = WindowStartupLocation.CenterScreen, Icon = AppIcon };
        win.SourceInitialized += (_, _) => { var hwnd = new WindowInteropHelper(win).Handle; Win32.Mica(hwnd); Win32.RoundCorners(hwnd); };
        return win;
    }
    public static ImageSource AppIcon => new BitmapImage(new Uri("pack://application:,,,/Assets/Rondel.ico"));
    public static TextBlock H1(string t) => new() { Text = t, FontSize = 24, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 0, 0, 14) };
    public static TextBlock H2(string t) => new() { Text = t, FontSize = 14, FontWeight = FontWeights.SemiBold, Margin = new Thickness(0, 18, 0, 8) };
    public static TextBlock Note(string t) => new() { Text = t, FontSize = 12, Opacity = 0.65, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 6, 0, 0) };

    /// A grouped card of rows, like System Settings.
    public static Border Card(params UIElement[] rows)
    {
        var stack = new StackPanel();
        for (var i = 0; i < rows.Length; i++)
        {
            if (i > 0) stack.Children.Add(new Separator { Margin = new Thickness(0, 2, 0, 2), Opacity = 0.4 });
            stack.Children.Add(rows[i]);
        }
        return new Border { Child = stack, Padding = new Thickness(16, 10, 16, 10), CornerRadius = new CornerRadius(8), Margin = new Thickness(0, 0, 0, 6),
                            Background = new SolidColorBrush(Theme.Dark ? Color.FromArgb(28, 255, 255, 255) : Color.FromArgb(170, 255, 255, 255)),
                            BorderBrush = new SolidColorBrush(Color.FromArgb(30, 128, 128, 128)), BorderThickness = new Thickness(1) };
    }

    public static Grid Row(string title, string? subtitle, UIElement? trailing)
    {
        var g = new Grid { Margin = new Thickness(0, 6, 0, 6) };
        g.ColumnDefinitions.Add(new ColumnDefinition()); g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var left = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        left.Children.Add(new TextBlock { Text = title, FontSize = 14 });
        if (subtitle != null) left.Children.Add(new TextBlock { Text = subtitle, FontSize = 12, Opacity = 0.6, TextWrapping = TextWrapping.Wrap });
        g.Children.Add(left);
        if (trailing != null) { Grid.SetColumn(trailing, 1); if (trailing is FrameworkElement fe) { fe.VerticalAlignment = VerticalAlignment.Center; fe.Margin = new Thickness(16, 0, 0, 0); } g.Children.Add(trailing); }
        return g;
    }

    public static ToggleButton Toggle(bool on, Action<bool> changed)
    {
        var t = new CheckBox { IsChecked = on, Style = (Style?)Application.Current.TryFindResource("ToggleSwitchStyle") };
        t.Checked += (_, _) => changed(true); t.Unchecked += (_, _) => changed(false);
        return t;
    }

    public static ComboBox Picker<T>(IEnumerable<(string Label, T Value)> items, T selected, Action<T> changed)
    {
        var list = items.ToList();
        var c = new ComboBox { MinWidth = 220, ItemsSource = list.Select(i => i.Label).ToList(), SelectedIndex = Math.Max(0, list.FindIndex(i => Equals(i.Value, selected))) };
        c.SelectionChanged += (_, _) => { if (c.SelectedIndex >= 0) changed(list[c.SelectedIndex].Value); };
        return c;
    }

    public static Button Button(string text, Action click, bool accent = false)
    {
        var b = new System.Windows.Controls.Button { Content = text, Padding = new Thickness(14, 5, 14, 5) };
        if (accent) b.Style = (Style?)Application.Current.TryFindResource("AccentButtonStyle");
        b.Click += (_, _) => click();
        return b;
    }

    public static void Open(string path) { try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); } catch { } }
}

// MARK: - Settings

internal static class SettingsWindow
{
    static System.Windows.Window? current;
    static readonly string[] Panes = { "General", "Output", "Quality", "Sounds", "Engines & Tools", "History", "About Rondel" };
    static readonly string[] Glyphs = { "", "", "", "", "", "", "" };

    public static void ShowWindow(int pane = 0)
    {
        if (current is { IsLoaded: true }) { current.Activate(); return; }
        var win = Kit.Window("Rondel Settings", 860, 620);
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(230) });
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        var nav = new ListBox { Margin = new Thickness(12), BorderThickness = new Thickness(0), Background = Brushes.Transparent };
        for (var i = 0; i < Panes.Length; i++)
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(4, 6, 4, 6) };
            row.Children.Add(new TextBlock { Text = Glyphs[i], FontFamily = Theme.Icons, FontSize = 16, Width = 28, VerticalAlignment = VerticalAlignment.Center });
            row.Children.Add(new TextBlock { Text = Panes[i], FontSize = 14 });
            nav.Items.Add(row);
        }
        var content = new ScrollViewer { Padding = new Thickness(28, 24, 28, 24), VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Grid.SetColumn(content, 1);
        nav.SelectionChanged += (_, _) => content.Content = Build(nav.SelectedIndex);
        grid.Children.Add(nav); grid.Children.Add(content);
        win.Content = grid;
        nav.SelectedIndex = pane;
        win.Closed += (_, _) => current = null;
        current = win;
        win.Show(); win.Activate();
    }

    static void Save() => Prefs.Save();

    static UIElement Build(int pane)
    {
        var p = Prefs.Current;
        var s = new StackPanel { MaxWidth = 640, HorizontalAlignment = HorizontalAlignment.Left };
        s.Children.Add(Kit.H1(Panes[Math.Max(pane, 0)]));
        switch (pane)
        {
            case 0: // General
                s.Children.Add(Kit.H2("Open the ring with"));
                s.Children.Add(Kit.Card(
                    Kit.Row("Shift + right-click", "Convert to another format", Kit.Toggle(p.TriggerShift, v => { p.TriggerShift = v; Save(); })),
                    Kit.Row("Ctrl + right-click", "Tools for that file type", Kit.Toggle(p.TriggerCtrl, v => { p.TriggerCtrl = v; Save(); })),
                    Kit.Row("Alt + right-click", "Any file or folder: summarize, zip, rename…", Kit.Toggle(p.TriggerAlt, v => { p.TriggerAlt = v; Save(); }))));
                s.Children.Add(Kit.Note("Turned-off shortcuts go back to File Explorer's normal behaviour. A plain right-click always shows Explorer's menu."));
                s.Children.Add(Kit.H2("Startup"));
                s.Children.Add(Kit.Card(Kit.Row("Start Rondel with Windows", "Keeps the rings available after you restart.", Kit.Toggle(Startup.Enabled, v => { Startup.Enabled = v; p.StartWithWindows = v; Save(); }))));
                s.Children.Add(Kit.H2("Help"));
                s.Children.Add(Kit.Card(Kit.Row("Welcome Guide", null, Kit.Button("Show Guide", WelcomeWindow.ShowWindow)),
                                        Kit.Row("History of actions", null, Kit.Button("Open History", () => HistoryWindow.ShowWindow()))));
                break;

            case 1: // Output
                var folderText = new TextBlock { Text = p.OutputFolder ?? "No folder chosen", Opacity = 0.7, TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = 360 };
                var beside = new RadioButton { Content = "Next to the original file", IsChecked = !p.OutputUseFolder, Margin = new Thickness(0, 4, 0, 4) };
                var inFolder = new RadioButton { Content = "In one folder", IsChecked = p.OutputUseFolder, Margin = new Thickness(0, 4, 0, 4) };
                beside.Checked += (_, _) => { p.OutputUseFolder = false; Save(); };
                inFolder.Checked += (_, _) =>
                {
                    if (string.IsNullOrEmpty(p.OutputFolder) && !ChooseFolder()) { beside.IsChecked = true; return; }
                    p.OutputUseFolder = true; Save(); folderText.Text = p.OutputFolder;
                };
                var radios = new StackPanel(); radios.Children.Add(beside); radios.Children.Add(inFolder);
                var folderButtons = new StackPanel { Orientation = Orientation.Horizontal };
                folderButtons.Children.Add(Kit.Button("Change…", () => { if (ChooseFolder()) { folderText.Text = p.OutputFolder; inFolder.IsChecked = true; } }));
                folderButtons.Children.Add(new Border { Width = 8 });
                folderButtons.Children.Add(Kit.Button("Show in Explorer", () => { if (p.OutputFolder != null) { Directory.CreateDirectory(p.OutputFolder); Kit.Open(p.OutputFolder); } }));
                var folderRow = new StackPanel(); folderRow.Children.Add(folderText); folderRow.Children.Add(new Border { Height = 8 }); folderRow.Children.Add(folderButtons);
                s.Children.Add(Kit.H2("Where new files go"));
                s.Children.Add(Kit.Card(radios, folderRow));
                s.Children.Add(Kit.Note("Originals are never changed. If a name is taken, a number is added — nothing is overwritten."));
                s.Children.Add(Kit.H2("When an action finishes"));
                s.Children.Add(Kit.Card(Kit.Row("Show the result in File Explorer", "Selects the new file so you can use it straight away.", Kit.Toggle(p.RevealWhenDone, v => { p.RevealWhenDone = v; Save(); })),
                                        Kit.Row("Play a sound", "A soft pop on success, a gentle alert if something failed.", Kit.Toggle(p.PlayDoneSound, v => { p.PlayDoneSound = v; Save(); }))));
                break;

            case 2: // Quality
                var strengths = new[] { ("Light", Strength.Light), ("Balanced (recommended)", Strength.Balanced), ("Strong", Strength.Strong) };
                var quality = new Slider { Minimum = 40, Maximum = 100, TickFrequency = 5, IsSnapToTickEnabled = true, Value = p.ImageQuality, Width = 220 };
                var qLabel = new TextBlock { Text = $"{p.ImageQuality}%", Width = 44, TextAlignment = TextAlignment.Right };
                quality.ValueChanged += (_, e) => { p.ImageQuality = (int)e.NewValue; qLabel.Text = $"{p.ImageQuality}%"; Save(); };
                var qRow = new StackPanel { Orientation = Orientation.Horizontal }; qRow.Children.Add(quality); qRow.Children.Add(qLabel);
                s.Children.Add(Kit.H2("Images"));
                s.Children.Add(Kit.Card(Kit.Row("Conversion quality", "For JPG, HEIC, AVIF and WEBP", qRow),
                                        Kit.Row("Compress", "Light keeps detail; Strong makes the smallest files", Kit.Picker(strengths, p.ImageCompression, v => { p.ImageCompression = v; Save(); }))));
                s.Children.Add(Kit.H2("Video"));
                s.Children.Add(Kit.Card(Kit.Row("Compress", null, Kit.Picker(strengths, p.VideoCompression, v => { p.VideoCompression = v; Save(); })),
                                        Kit.Row("Shrink large videos to", null, Kit.Picker(new[] { ("Keep original size", 0), ("4K (3840 px)", 3840), ("1080p (1920 px)", 1920), ("720p (1280 px)", 1280) }, p.VideoMaxEdge, v => { p.VideoMaxEdge = v; Save(); }))));
                s.Children.Add(Kit.H2("Audio"));
                s.Children.Add(Kit.Card(Kit.Row("Compress to", null, Kit.Picker(new[] { ("64 kbps · voice", 64), ("96 kbps · podcasts (recommended)", 96), ("128 kbps · music", 128), ("160 kbps · high quality", 160) }, p.AudioBitrate, v => { p.AudioBitrate = v; Save(); }))));
                s.Children.Add(Kit.H2("PDF"));
                s.Children.Add(Kit.Card(Kit.Row("Compress", "Text always stays sharp — only pictures are re-compressed.", Kit.Picker(strengths, p.PdfCompression, v => { p.PdfCompression = v; Save(); }))));
                break;

            case 3: // Sounds
                s.Children.Add(Kit.Card(Kit.Row("Play a sound when pointing at a slice", "A tiny tactile click as you move around the ring.", Kit.Toggle(p.HoverSoundsEnabled, v => { p.HoverSoundsEnabled = v; Save(); if (v) HoverSound.Shared.Preview(); }))));
                s.Children.Add(Kit.H2("Sound"));
                var cards = new WrapPanel();
                var styleGlyphs = new Dictionary<string, string> { ["tick"] = "", ["soft"] = "", ["glass"] = "", ["wood"] = "", ["bubble"] = "" };
                var blurbs = new Dictionary<string, string> { ["tick"] = "crisp, high", ["soft"] = "gentle, muted", ["glass"] = "bright chime", ["wood"] = "low knock", ["bubble"] = "rising pop" };
                void RefreshCards()
                {
                    cards.Children.Clear();
                    foreach (var style in HoverSound.Styles)
                    {
                        var picked = p.HoverSoundStyle == style;
                        var st = new StackPanel { Width = 104 };
                        st.Children.Add(new TextBlock { Text = styleGlyphs[style], FontFamily = Theme.Icons, FontSize = 20, HorizontalAlignment = HorizontalAlignment.Center, Foreground = picked ? Brushes.White : new SolidColorBrush(Theme.Hex(Command.Accent)) });
                        st.Children.Add(new TextBlock { Text = char.ToUpper(style[0]) + style[1..], FontWeight = FontWeights.SemiBold, HorizontalAlignment = HorizontalAlignment.Center, Foreground = picked ? Brushes.White : Theme.Text, Margin = new Thickness(0, 6, 0, 0) });
                        st.Children.Add(new TextBlock { Text = blurbs[style], FontSize = 11, HorizontalAlignment = HorizontalAlignment.Center, Foreground = picked ? Brushes.White : Theme.Muted });
                        var card = new Border { Child = st, Padding = new Thickness(6, 12, 6, 12), Margin = new Thickness(0, 0, 10, 10), CornerRadius = new CornerRadius(10), Cursor = Cursors.Hand,
                                                Background = picked ? new SolidColorBrush(Theme.Hex(Command.Accent)) : new SolidColorBrush(Color.FromArgb(28, 128, 128, 128)) };
                        card.MouseLeftButtonUp += (_, _) => { p.HoverSoundStyle = style; Save(); HoverSound.Shared.Preview(); RefreshCards(); };
                        cards.Children.Add(card);
                    }
                }
                RefreshCards();
                s.Children.Add(cards);
                s.Children.Add(Kit.Card(Kit.Row("Volume", null, Kit.Picker(HoverSound.Volumes.Select(v => (char.ToUpper(v[0]) + v[1..], v)), p.HoverSoundVolume, v => { p.HoverSoundVolume = v; Save(); HoverSound.Shared.Preview(); }))));
                s.Children.Add(Kit.Note("Click a sound to hear it. Greyed-out slices play a softer, lower version."));
                break;

            case 4: // Engines & tools
                var plat = Core.Platform.Current;
                UIElement Status(bool ok, string? optionalNote = null) => new TextBlock { Text = ok ? "  Ready" : optionalNote ?? "  Missing", FontFamily = new FontFamily("Segoe Fluent Icons, Segoe UI"), Foreground = ok ? Brushes.SeaGreen : optionalNote != null ? Theme.Muted : Brushes.DarkOrange };
                string Where(ExternalTool t) => t.Path_ == null ? "not found" : t.IsBundled ? "built in" : "installed on this PC";
                s.Children.Add(Kit.H2("Built-in engines"));
                s.Children.Add(Kit.Card(
                    Kit.Row("ffmpeg", $"Video & audio · {Where(ExternalTool.Ffmpeg)}", Status(ExternalTool.Ffmpeg.IsAvailable)),
                    Kit.Row("pandoc", $"Documents, Markdown, EPUB · {Where(ExternalTool.Pandoc)}", Status(ExternalTool.Pandoc.IsAvailable)),
                    Kit.Row("Text recognition (OCR)", "Windows' built-in recognizer", Status(plat.Ocr != null, "Add an OCR language in Windows Settings")),
                    Kit.Row("Edge WebView2", "High-quality document PDFs", Status(plat.HtmlToPdf != null, "Optional"))));
                s.Children.Add(Kit.H2("On-device AI models"));
                s.Children.Add(Kit.Card(
                    Kit.Row("Background removal", "U²-Net model", Status(plat.Background != null, "Optional")),
                    Kit.Row("Face detection", "For Blur Faces and Redact", Status(plat.Faces != null, "Optional")),
                    Kit.Row("Speech recognition", "Whisper model — Bleep and recording summaries", Status(plat.Speech != null, "Optional"))));
                s.Children.Add(Kit.H2("Optional apps"));
                s.Children.Add(Kit.Card(
                    Kit.Row("Microsoft Office or LibreOffice", "Presentations, legacy .doc/.xls, best document PDFs", Status(plat.Office != null, "Optional")),
                    Kit.Row("HEIF Image Extensions", "Save HEIC photos (free in the Microsoft Store)", plat.Heic != null ? Status(true) : Kit.Button("Get it", () => Kit.Open("ms-windows-store://pdp/?ProductId=9PMMSR1CGPWG")))));
                s.Children.Add(Kit.Note("Everything runs on your PC. Rondel never uploads your files."));
                break;

            case 5: // History
                s.Children.Add(Kit.Card(
                    Kit.Row("Remember the last", null, Kit.Picker(new[] { ("100 actions", 100), ("500 actions", 500), ("1,000 actions", 1000), ("2,000 actions", 2000) }, p.HistoryLimit, v => { p.HistoryLimit = v; Save(); })),
                    Kit.Row("Saved now", null, new TextBlock { Text = $"{History.Shared.Entries.Count} actions" })));
                var actions = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 10, 0, 0) };
                actions.Children.Add(Kit.Button("Open History", () => HistoryWindow.ShowWindow()));
                actions.Children.Add(new Border { Width = 8 });
                actions.Children.Add(Kit.Button("Clear History…", () =>
                {
                    if (MessageBox.Show("This removes the list of past actions. Your files aren't touched.", "Clear all history?", MessageBoxButton.OKCancel, MessageBoxImage.Warning) == MessageBoxResult.OK)
                        History.Shared.Clear();
                }));
                s.Children.Add(actions);
                s.Children.Add(Kit.Note("History lists what ran, on which files, how long it took and how much space it saved. It stays on this PC."));
                break;

            default: // About
                var about = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 30, 0, 0) };
                about.Children.Add(new Image { Source = new BitmapImage(new Uri("pack://application:,,,/Assets/logo.png")), Width = 128, Height = 128 });
                about.Children.Add(new TextBlock { Text = "Rondel", FontSize = 30, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 12, 0, 0) });
                about.Children.Add(new TextBlock { Text = $"Version {typeof(SettingsWindow).Assembly.GetName().Version?.ToString(3)} for Windows", Opacity = 0.6, HorizontalAlignment = HorizontalAlignment.Center });
                about.Children.Add(new TextBlock { Text = "Hold Shift, Ctrl or Alt and right-click any file in File Explorer.", Opacity = 0.6, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 10, 0, 16) });
                var btns = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
                btns.Children.Add(Kit.Button("Welcome Guide", WelcomeWindow.ShowWindow)); btns.Children.Add(new Border { Width = 8 });
                btns.Children.Add(Kit.Button("Open Log", () => Kit.Open(Log.PathName)));
                about.Children.Add(btns);
                about.Children.Add(Kit.Note("Video and audio by FFmpeg · documents by pandoc (both GPL, bundled unmodified) · PDF rendering by PDFium · images by ImageMagick."));
                s.Children.Remove(s.Children[0]);
                s.Children.Add(about);
                break;
        }
        return s;
    }

    public static bool ChooseFolder()
    {
        var dlg = new OpenFolderDialog { Title = "Choose where Rondel saves results" };
        if (dlg.ShowDialog() != true) return false;
        Prefs.Current.OutputFolder = dlg.FolderName; Prefs.Current.OutputUseFolder = true; Prefs.Save();
        return true;
    }
}

/// "Start with Windows" via the per-user Run key.
internal static class Startup
{
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Run";
    public static bool Enabled
    {
        get { using var k = Registry.CurrentUser.OpenSubKey(Key); return k?.GetValue("Rondel") != null; }
        set
        {
            using var k = Registry.CurrentUser.CreateSubKey(Key);
            if (value) k.SetValue("Rondel", $"\"{Environment.ProcessPath}\""); else k.DeleteValue("Rondel", false);
        }
    }
}

// MARK: - History

internal static class HistoryWindow
{
    static System.Windows.Window? current;

    public static void ShowWindow(Guid? select = null)
    {
        current?.Close();
        var win = Kit.Window("Rondel History", 900, 580);
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(320) });
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        var list = new ListBox { Margin = new Thickness(12), BorderThickness = new Thickness(0), Background = Brushes.Transparent };
        var detail = new ScrollViewer { Padding = new Thickness(24) };
        Grid.SetColumn(detail, 1);
        var entries = History.Shared.Entries.ToList();
        foreach (var e in entries)
        {
            var row = new Grid { Margin = new Thickness(2, 4, 2, 4) };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(26) }); row.ColumnDefinitions.Add(new ColumnDefinition());
            row.Children.Add(StatusGlyph(e.Status, 15));
            var text = new StackPanel();
            text.Children.Add(new TextBlock { Text = e.Title, FontWeight = FontWeights.SemiBold });
            text.Children.Add(new TextBlock { Text = $"{(e.Files.Count == 1 ? Path.GetFileName(e.Files[0]) : $"{e.Files.Count} files")} · {e.Date:g}", FontSize = 11, Opacity = 0.6, TextTrimming = TextTrimming.CharacterEllipsis });
            Grid.SetColumn(text, 1); row.Children.Add(text);
            list.Items.Add(row);
        }
        if (entries.Count == 0) detail.Content = new TextBlock { Text = "No history yet — actions you run from the ring show up here.", Opacity = 0.6, Margin = new Thickness(0, 40, 0, 0), HorizontalAlignment = HorizontalAlignment.Center };
        list.SelectionChanged += (_, _) => { if (list.SelectedIndex >= 0) detail.Content = Detail(entries[list.SelectedIndex]); };
        grid.Children.Add(list); grid.Children.Add(detail);
        win.Content = grid;
        var index = select is { } id ? entries.FindIndex(e => e.Id == id) : 0;
        if (entries.Count > 0) list.SelectedIndex = Math.Max(index, 0);
        win.Closed += (_, _) => current = null;
        current = win;
        win.Show(); win.Activate();
    }

    static TextBlock StatusGlyph(string status, double size) => new()
    {
        FontFamily = Theme.Icons, FontSize = size,
        Text = status switch { "ok" => "", "partial" => "", "failed" => "", _ => "" },
        Foreground = status switch { "ok" => Brushes.SeaGreen, "partial" => Brushes.DarkOrange, "failed" => Brushes.IndianRed, _ => Brushes.Gray },
    };

    static UIElement Detail(HistoryEntry e)
    {
        var s = new StackPanel();
        var head = new StackPanel { Orientation = Orientation.Horizontal };
        head.Children.Add(StatusGlyph(e.Status, 24));
        var t = new StackPanel { Margin = new Thickness(12, 0, 0, 0) };
        t.Children.Add(new TextBlock { Text = e.Title, FontSize = 20, FontWeight = FontWeights.SemiBold });
        t.Children.Add(new TextBlock { Text = e.Message, Opacity = 0.7, TextWrapping = TextWrapping.Wrap });
        head.Children.Add(t);
        s.Children.Add(head);
        var stats = new WrapPanel { Margin = new Thickness(0, 16, 0, 0) };
        void Stat(string label, string value)
        {
            var b = new StackPanel(); b.Children.Add(new TextBlock { Text = label.ToUpperInvariant(), FontSize = 10, FontWeight = FontWeights.Bold, Opacity = 0.55 });
            b.Children.Add(new TextBlock { Text = value, FontSize = 15, FontWeight = FontWeights.SemiBold });
            stats.Children.Add(Kit.Card(b));
            ((Border)stats.Children[^1]).Margin = new Thickness(0, 0, 8, 8);
        }
        Stat("When", e.Date.ToString("g")); Stat("Took", $"{e.Duration:0.0} s"); Stat("Files", e.Files.Count.ToString());
        if (e.Saved is { } saved) Stat("Saved", FileOps.Bytes(saved)); else if (e.BytesOut > 0) Stat("Output", FileOps.Bytes(e.BytesOut));
        s.Children.Add(stats);
        if (e.Failures.Count > 0)
        {
            s.Children.Add(Kit.H2($"Failed ({e.Failures.Count})"));
            foreach (var f in e.Failures)
            {
                s.Children.Add(new TextBlock { Text = Path.GetFileName(f.File), FontWeight = FontWeights.SemiBold });
                s.Children.Add(new TextBlock { Text = f.Reason, Foreground = Brushes.DarkOrange, Margin = new Thickness(0, 0, 0, 6), TextWrapping = TextWrapping.Wrap });
            }
        }
        void Files(string title, List<string> paths)
        {
            if (paths.Count == 0) return;
            s.Children.Add(Kit.H2($"{title} ({paths.Count})"));
            foreach (var path in paths.Take(200))
            {
                var exists = File.Exists(path) || Directory.Exists(path);
                var row = Kit.Row(Path.GetFileName(path.TrimEnd('\\')), exists ? null : "moved or deleted", exists ? Kit.Button("Show", () => Toast.Reveal(new[] { path })) : null);
                s.Children.Add(row);
            }
        }
        Files("Created", e.Outputs); Files("Input", e.Files);
        return s;
    }
}

// MARK: - Welcome guide

internal static class WelcomeWindow
{
    public static void ShowWindow()
    {
        var win = Kit.Window("Welcome to Rondel", 640, 560);
        win.ResizeMode = ResizeMode.NoResize;
        var step = 0;
        var body = new ContentControl();
        var dots = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        var back = Kit.Button("Back", () => { });
        var next = Kit.Button("Continue", () => { }, accent: true);
        var footer = new DockPanel { Margin = new Thickness(24, 0, 24, 20), LastChildFill = false };
        DockPanel.SetDock(dots, Dock.Left); footer.Children.Add(dots);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal }; buttons.Children.Add(back); buttons.Children.Add(new Border { Width = 8 }); buttons.Children.Add(next);
        DockPanel.SetDock(buttons, Dock.Right); footer.Children.Add(buttons);
        var root = new DockPanel(); DockPanel.SetDock(footer, Dock.Bottom); root.Children.Add(footer); root.Children.Add(body);
        win.Content = root;

        UIElement Page(int i)
        {
            var s = new StackPanel { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(40, 20, 40, 0) };
            switch (i)
            {
                case 0:
                    s.Children.Add(new Image { Source = new BitmapImage(new Uri("pack://application:,,,/Assets/logo.png")), Width = 170, Height = 170 });
                    s.Children.Add(new TextBlock { Text = "Welcome to Rondel", FontSize = 30, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 16, 0, 8) });
                    s.Children.Add(new TextBlock { Text = "Hold a key and right-click any file in File Explorer.\nA glass ring opens around your cursor — pick what to do.", TextAlignment = TextAlignment.Center, Opacity = 0.7, FontSize = 14 });
                    break;
                case 1:
                    s.Children.Add(new TextBlock { Text = "Three rings", FontSize = 28, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 18) });
                    foreach (var (key, title, detail) in new[] { ("Shift", "Shift + right-click", "Convert — PNG, MP4, DOCX, PDF and more"), ("Ctrl", "Ctrl + right-click", "Tools for that file type — compress, trim, organize…"), ("Alt", "Alt + right-click", "Any file or folder — summarize, zip, rename, share, hash") })
                    {
                        var row = new StackPanel { Orientation = Orientation.Horizontal };
                        row.Children.Add(new Border { Width = 64, Height = 40, CornerRadius = new CornerRadius(8), Background = new SolidColorBrush(Color.FromArgb(40, 255, 77, 41)),
                                                      Child = new TextBlock { Text = key, FontWeight = FontWeights.SemiBold, Foreground = new SolidColorBrush(Theme.Hex(Command.Accent)), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center } });
                        var t = new StackPanel { Margin = new Thickness(14, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
                        t.Children.Add(new TextBlock { Text = title, FontWeight = FontWeights.SemiBold, FontSize = 14 }); t.Children.Add(new TextBlock { Text = detail, Opacity = 0.65 });
                        row.Children.Add(t);
                        s.Children.Add(Kit.Card(row));
                    }
                    break;
                default:
                    s.Children.Add(new TextBlock { Text = "You're all set", FontSize = 28, FontWeight = FontWeights.Bold, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 14) });
                    s.Children.Add(new TextBlock { Text = "Point at a slice and click, or hold the right button, drag to a slice and let go.\n\nRondel lives in the system tray (bottom-right). Settings and History are there.\nEverything runs on your PC — your files are never uploaded.", TextAlignment = TextAlignment.Center, Opacity = 0.75, FontSize = 14, TextWrapping = TextWrapping.Wrap });
                    break;
            }
            return s;
        }

        void Render()
        {
            body.Content = Page(step);
            dots.Children.Clear();
            for (var i = 0; i < 3; i++)
                dots.Children.Add(new Border { Width = i == step ? 20 : 7, Height = 7, CornerRadius = new CornerRadius(4), Margin = new Thickness(0, 0, 7, 0),
                                               Background = i == step ? new SolidColorBrush(Theme.Hex(Command.Accent)) : new SolidColorBrush(Color.FromArgb(70, 128, 128, 128)) });
            back.Visibility = step > 0 ? Visibility.Visible : Visibility.Collapsed;
            next.Content = step == 2 ? "Start Using Rondel" : "Continue";
        }
        back.Click += (_, _) => { step--; Render(); };
        next.Click += (_, _) => { if (step == 2) { Prefs.Current.OnboardingComplete = true; Prefs.Save(); win.Close(); } else { step++; Render(); } };
        Render();
        win.Show(); win.Activate();
    }
}

// MARK: - Organize pages

internal static class OrganizeWindow
{
    sealed class PageItem
    {
        public required string Source; public required int Index; public int ExtraRotation; public BitmapSource? Thumb;
        public required string SourceName;
    }

    public static void ShowWindow(IReadOnlyList<string> pdfs)
    {
        var items = new ObservableCollection<PageItem>();
        foreach (var f in pdfs)
        {
            if (PdfWorker.IsLocked(f)) throw new WorkException($"“{Path.GetFileName(f)}” is locked — Unlock it first");
            var bytes = File.ReadAllBytes(f);
            var pageCount = PDFtoImage.Conversion.GetPageCount(bytes);
            for (var i = 0; i < pageCount; i++) items.Add(new PageItem { Source = f, Index = i, SourceName = Path.GetFileNameWithoutExtension(f) });
        }
        var win = Kit.Window($"Organize — {(pdfs.Count == 1 ? Path.GetFileName(pdfs[0]) : $"{pdfs.Count} PDFs")}", 900, 660);
        var list = new ListBox { SelectionMode = SelectionMode.Extended, AllowDrop = true, Background = Brushes.Transparent, BorderThickness = new Thickness(0), Margin = new Thickness(12) };
        ScrollViewer.SetHorizontalScrollBarVisibility(list, ScrollBarVisibility.Disabled);
        list.ItemsPanel = new ItemsPanelTemplate(new FrameworkElementFactory(typeof(WrapPanel)));
        var count = new TextBlock { VerticalAlignment = VerticalAlignment.Center, Opacity = 0.65 };

        void Refresh()
        {
            var selected = list.SelectedItems.Cast<FrameworkElement>().Select(x => x.Tag).ToHashSet();
            list.Items.Clear();
            var n = 0;
            foreach (var it in items)
            {
                n++;
                var img = new Image { Source = it.Thumb, Width = 140, Height = 170, Stretch = Stretch.Uniform, RenderTransformOrigin = new Point(0.5, 0.5), RenderTransform = new RotateTransform(it.ExtraRotation) };
                var cell = new StackPanel { Margin = new Thickness(8), Tag = it };
                cell.Children.Add(new Border { Child = img, Background = Brushes.White, Padding = new Thickness(2), Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 6, ShadowDepth = 1, Opacity = 0.2 } });
                cell.Children.Add(new TextBlock { Text = pdfs.Count > 1 ? $"{n} · {it.SourceName}" : n.ToString(), HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 6, 0, 0), Opacity = 0.7, MaxWidth = 140, TextTrimming = TextTrimming.CharacterEllipsis });
                cell.MouseMove += (_, e) => { if (e.LeftButton == MouseButtonState.Pressed) DragDrop.DoDragDrop(cell, it, DragDropEffects.Move); };
                cell.AllowDrop = true;
                cell.Drop += (_, e) =>
                {
                    if (e.Data.GetData(typeof(PageItem)) is PageItem dragged && dragged != it)
                    { var to = items.IndexOf(it); items.Remove(dragged); items.Insert(to, dragged); Refresh(); }
                };
                list.Items.Add(cell);
                if (selected.Contains(it)) list.SelectedItems.Add(cell);
            }
            count.Text = $"{items.Count} page{(items.Count == 1 ? "" : "s")} · drag to reorder · Ctrl-click to select several";
        }

        List<PageItem> Selected() => list.SelectedItems.Cast<FrameworkElement>().Select(x => (PageItem)x.Tag).ToList();
        var toolbar = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(16, 12, 16, 0) };
        void Tool(string glyph, string tip, Action act)
        {
            var b = new Button { Content = new TextBlock { Text = glyph, FontFamily = Theme.Icons, FontSize = 16 }, ToolTip = tip, Padding = new Thickness(10, 6, 10, 6), Margin = new Thickness(0, 0, 6, 0) };
            b.Click += (_, _) => { act(); Refresh(); };
            toolbar.Children.Add(b);
        }
        Tool("", "Rotate right", () => Selected().ForEach(p => p.ExtraRotation = (p.ExtraRotation + 90) % 360));
        Tool("", "Rotate left", () => Selected().ForEach(p => p.ExtraRotation = (p.ExtraRotation + 270) % 360));
        Tool("", "Duplicate", () => { foreach (var p in Selected()) items.Insert(items.IndexOf(p) + 1, new PageItem { Source = p.Source, Index = p.Index, ExtraRotation = p.ExtraRotation, Thumb = p.Thumb, SourceName = p.SourceName }); });
        Tool("", "Delete", () => Selected().ForEach(p => items.Remove(p)));
        Tool("", "Reverse order", () => { var r = items.Reverse().ToList(); items.Clear(); r.ForEach(items.Add); });
        list.KeyDown += (_, e) => { if (e.Key == Key.Delete) { Selected().ForEach(p => items.Remove(p)); Refresh(); } };

        var save = Kit.Button("Save as New PDF", () =>
        {
            if (items.Count == 0) return;
            using var output = new PdfDocument();
            var opened = new Dictionary<string, PdfDocument>();
            foreach (var it in items)
            {
                if (!opened.TryGetValue(it.Source, out var src)) opened[it.Source] = src = PdfReader.Open(it.Source, PdfDocumentOpenMode.Import);
                var page = output.AddPage(src.Pages[it.Index]);
                page.Rotate = (page.Rotate + it.ExtraRotation) % 360;
            }
            var name = pdfs.Count == 1 ? $"{Path.GetFileNameWithoutExtension(pdfs[0])} (organized).pdf" : "Organized.pdf";
            var path = FileOps.Unique(Path.Combine(OutputSettings.DirectoryFor(pdfs[0]), name));
            output.Save(path);
            foreach (var d in opened.Values) d.Dispose();
            System.Media.SystemSounds.Asterisk.Play();
            Toast.Reveal(new[] { path });
            win.Close();
        }, accent: true);
        var bottom = new DockPanel { Margin = new Thickness(16, 0, 16, 14) };
        DockPanel.SetDock(save, Dock.Right); bottom.Children.Add(save); bottom.Children.Add(count);
        var layout = new DockPanel();
        DockPanel.SetDock(toolbar, Dock.Top); DockPanel.SetDock(bottom, Dock.Bottom);
        layout.Children.Add(toolbar); layout.Children.Add(bottom); layout.Children.Add(list);
        win.Content = layout;
        Refresh();
        win.Show(); win.Activate();

        // Thumbnails in the background.
        Task.Run(() =>
        {
            foreach (var it in items.ToList())
            {
                var bytes = File.ReadAllBytes(it.Source);
                using var ms = new MemoryStream();
                PDFtoImage.Conversion.SavePng(ms, bytes, it.Index, null, new PDFtoImage.RenderOptions(Dpi: 40));
                var data = ms.ToArray();
                win.Dispatcher.BeginInvoke(() =>
                {
                    var bmp = new BitmapImage(); bmp.BeginInit(); bmp.StreamSource = new MemoryStream(data); bmp.CacheOption = BitmapCacheOption.OnLoad; bmp.EndInit(); bmp.Freeze();
                    it.Thumb = bmp; Refresh();
                });
            }
        });
    }
}

// MARK: - Largest files & summary

internal static class LargestFilesWindow
{
    public static void ShowWindow(IReadOnlyList<string> folders, Point at)
    {
        Toast.Working("Measuring folder…", at, null);
        Task.Run(() =>
        {
            var (items, total, count) = FolderWorker.Largest(folders);
            Application.Current.Dispatcher.BeginInvoke(() =>
            {
                Toast.Finish(new WorkResult($"{FileOps.Bytes(total)} in {count} files"), Command.Accent, null, 0);
                var win = Kit.Window("Largest Files", 700, 580);
                var s = new StackPanel { Margin = new Thickness(24) };
                s.Children.Add(Kit.H1(folders.Count == 1 ? Path.GetFileName(folders[0].TrimEnd('\\')) : $"{folders.Count} folders"));
                s.Children.Add(Kit.Note($"{FileOps.Bytes(total)} in {count} files · largest {items.Count} shown"));
                var max = items.FirstOrDefault()?.Size ?? 1;
                foreach (var it in items)
                {
                    var bar = new Border { Height = 5, CornerRadius = new CornerRadius(3), HorizontalAlignment = HorizontalAlignment.Left, Width = Math.Max(4, 360.0 * it.Size / max), Background = new SolidColorBrush(Theme.Hex(Command.Accent)), Margin = new Thickness(0, 3, 0, 3) };
                    var left = new StackPanel(); left.Children.Add(new TextBlock { Text = Path.GetFileName(it.Path), TextTrimming = TextTrimming.CharacterEllipsis }); left.Children.Add(bar);
                    var right = new StackPanel { Orientation = Orientation.Horizontal };
                    right.Children.Add(new TextBlock { Text = FileOps.Bytes(it.Size), Width = 80, TextAlignment = TextAlignment.Right, VerticalAlignment = VerticalAlignment.Center, FontWeight = FontWeights.SemiBold });
                    right.Children.Add(new Border { Width = 10 }); right.Children.Add(Kit.Button("Show", () => Toast.Reveal(new[] { it.Path })));
                    var row = new DockPanel { Margin = new Thickness(0, 6, 0, 6) }; DockPanel.SetDock(right, Dock.Right); row.Children.Add(right); row.Children.Add(left);
                    s.Children.Add(row);
                }
                win.Content = new ScrollViewer { Content = s };
                win.Show(); win.Activate();
            });
        });
    }
}

internal static class SummaryWindow
{
    public static void ShowWindow(Summarizer.Summary summary, string file) => Application.Current.Dispatcher.BeginInvoke(() =>
    {
        var win = Kit.Window(summary.Title, 520, 460);
        win.Topmost = true;
        var s = new StackPanel { Margin = new Thickness(22) };
        s.Children.Add(new TextBlock { Text = summary.Title, FontSize = 18, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis });
        s.Children.Add(Kit.Note($"{summary.WordCount:N0} words · quick summary"));
        var text = new TextBox { Text = summary.Text.Replace("- ", "•  "), IsReadOnly = true, TextWrapping = TextWrapping.Wrap, BorderThickness = new Thickness(0), Background = Brushes.Transparent, FontSize = 13, Margin = new Thickness(0, 14, 0, 14), MaxHeight = 280, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        s.Children.Add(text);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal };
        buttons.Children.Add(Kit.Button("Copy", () => Clipboard.SetText(summary.Text))); buttons.Children.Add(new Border { Width = 8 });
        buttons.Children.Add(Kit.Button("Open File", () => Kit.Open(file)));
        s.Children.Add(buttons);
        win.Content = s;
        win.Show();
    });
}
