using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using Rondel.App.Ring;
using Rondel.Core;
using Menu = Rondel.Core.Menu;
using MenuItem = Rondel.Core.MenuItem;
using Trigger = Rondel.Core.Trigger;
using Point = System.Windows.Point;

namespace Rondel.App.Ui;

/// Glass pill shown where the ring was (port of Toast.swift): progress ring + percentage while working
/// (click to cancel); when done, click to show the result or open History for failures.
internal sealed class Toast : Window
{
    static Toast? current;
    readonly TextBlock title = new() { FontSize = 13, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = 380 };
    readonly TextBlock detail = new() { FontSize = 10.5, Opacity = 0.65, TextTrimming = TextTrimming.CharacterEllipsis, MaxWidth = 380 };
    readonly Grid leading = new() { Width = 22, Height = 22, Margin = new Thickness(0, 0, 11, 0) };
    readonly Path arc = new() { StrokeThickness = 2.6, StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round };
    readonly System.Windows.Threading.DispatcherTimer hideTimer = new();
    Job? job;
    List<string> reveal = new();
    Guid? historyId;

    Toast()
    {
        WindowStyle = WindowStyle.None; AllowsTransparency = true; Background = Brushes.Transparent; Topmost = true;
        ShowInTaskbar = false; ShowActivated = false; SizeToContent = SizeToContent.WidthAndHeight; ResizeMode = ResizeMode.NoResize;
        title.Foreground = detail.Foreground = Theme.Text;
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(title); text.Children.Add(detail);
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(leading); row.Children.Add(text);
        Content = new Border
        {
            Child = row, Padding = new Thickness(18, 11, 20, 11), CornerRadius = new CornerRadius(24), Margin = new Thickness(20),
            Background = Theme.Glass, BorderBrush = Theme.GlassEdge, BorderThickness = new Thickness(1),
            Effect = new DropShadowEffect { BlurRadius = 22, ShadowDepth = 5, Direction = 270, Opacity = 0.25 },
        };
        MouseLeftButtonDown += (_, _) => Clicked();
        hideTimer.Tick += (_, _) => { hideTimer.Stop(); FadeOut(); };
        Opacity = 0;
    }

    static Toast Get(Point at)
    {
        if (current == null || !current.IsLoaded) { current = new Toast(); current.Show(); }
        current.UpdateLayout();
        var src = PresentationSource.FromVisual(current);
        var dip = src?.CompositionTarget?.TransformFromDevice.Transform(at) ?? at;
        current.Left = dip.X - current.ActualWidth / 2; current.Top = dip.Y - current.ActualHeight / 2;
        current.BeginAnimation(OpacityProperty, new DoubleAnimation(1, TimeSpan.FromSeconds(0.2)));
        current.hideTimer.Stop();
        return current;
    }

    public static void Working(string text, Point at, Job? job)
    {
        var t = Get(at);
        t.job = job; t.reveal = new(); t.historyId = null;
        t.title.Text = text;
        t.detail.Text = job == null ? "" : "Click to cancel";
        t.ShowSpinner();
        if (job != null) job.OnProgress = p => t.Dispatcher.BeginInvoke(() => t.Progress(p));
    }

    void Progress(double p)
    {
        if (job == null || p <= 0.001 || p >= 0.999) return;
        var pct = (int)(p * 100);
        detail.Text = job.Files.Count > 1 ? $"{pct}% · {job.Files.Count} files · click to cancel" : $"{pct}% · click to cancel";
        DrawArc(p);
    }

    public static void Finish(WorkResult result, string tint, Guid? historyId, int failures)
    {
        if (current == null) return;
        var t = current;
        t.job = null;
        var cancelled = result.IsError && result.Message.StartsWith("Cancelled");
        var glyph = result.IsError ? (cancelled ? "" : "") : failures > 0 ? "" : "";
        var color = result.IsError || failures > 0 ? Colors.Orange : Theme.Hex(tint);
        t.ShowGlyph(glyph, color);
        t.title.Text = result.Message;
        t.detail.Text = failures > 0 ? "Click for details" : result.Outputs.Count > 0 ? "Click to show in Explorer" : "";
        t.reveal = result.Outputs;
        t.historyId = failures > 0 ? historyId : null;
        t.HideAfter(result.IsError || failures > 0 ? 4.5 : 3.0);
    }

    public static void Flash(string text, string glyph, Color color, Point at, string detailText = "")
    {
        var t = Get(at);
        t.job = null; t.reveal = new(); t.historyId = null;
        t.ShowGlyph(glyph, color);
        t.title.Text = text; t.detail.Text = detailText;
        t.HideAfter(3.5);
    }

    void ShowSpinner()
    {
        leading.Children.Clear();
        leading.Children.Add(new Ellipse { Stroke = new SolidColorBrush(Color.FromArgb(60, 128, 128, 128)), StrokeThickness = 2.6 });
        arc.Stroke = new SolidColorBrush(Theme.Hex(Command.Accent));
        arc.Data = null;
        leading.Children.Add(arc);
        leading.Children.Add(new TextBlock { Text = "", FontFamily = Theme.Icons, FontSize = 8, Foreground = Theme.Muted, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
        // Indeterminate: a spinning quarter arc until real progress arrives.
        DrawArc(0.25);
        var spin = new RotateTransform(0, 11, 11);
        arc.RenderTransform = spin;
        spin.BeginAnimation(RotateTransform.AngleProperty, new DoubleAnimation(0, 360, TimeSpan.FromSeconds(1)) { RepeatBehavior = RepeatBehavior.Forever });
    }

    void DrawArc(double p)
    {
        if (p != 0.25) { (arc.RenderTransform as RotateTransform)?.BeginAnimation(RotateTransform.AngleProperty, null); arc.RenderTransform = null; }
        var angle = Math.Min(p, 0.999) * 2 * Math.PI;
        var start = new Point(11, 1.3);
        var end = new Point(11 + 9.7 * Math.Sin(angle), 11 - 9.7 * Math.Cos(angle));
        var g = new StreamGeometry();
        using (var c = g.Open()) { c.BeginFigure(start, false, false); c.ArcTo(end, new Size(9.7, 9.7), 0, angle > Math.PI, SweepDirection.Clockwise, true, true); }
        arc.Data = g;
    }

    void ShowGlyph(string glyph, Color color)
    {
        leading.Children.Clear();
        leading.Children.Add(new TextBlock { Text = glyph, FontFamily = Theme.Icons, FontSize = 18, Foreground = new SolidColorBrush(color), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center });
    }

    void Clicked()
    {
        if (job != null) { job.Cancel(); title.Text = "Cancelling…"; detail.Text = ""; job = null; return; }
        if (historyId is { } id) HistoryWindow.ShowWindow(id);
        else if (reveal.Count > 0) Reveal(reveal);
        FadeOut();
    }

    public static void Reveal(IReadOnlyList<string> paths)
    {
        try { Process.Start("explorer.exe", $"/select,\"{paths[0]}\""); } catch { }
    }

    void HideAfter(double seconds) { hideTimer.Interval = TimeSpan.FromSeconds(seconds); hideTimer.Start(); }

    void FadeOut()
    {
        var a = new DoubleAnimation(0, TimeSpan.FromSeconds(0.25));
        a.Completed += (_, _) => { if (Opacity == 0 && job == null) { Hide(); } };
        BeginAnimation(OpacityProperty, a);
    }
}
