using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;
using Rondel.App.Native;
using Rondel.Core;
using Menu = Rondel.Core.Menu;
using MenuItem = Rondel.Core.MenuItem;
using Trigger = Rondel.Core.Trigger;
using Point = System.Windows.Point;

namespace Rondel.App.Ring;

/// Ring geometry, identical to the Mac app's RadialGeometry.
internal static class G
{
    public const double Panel = 360, Inner = 66, Outer = 150, HotGrowth = 8, Gap = 5, Corner = 14, Hub = 56;
    public const double HoverInner = 50, HoverOuter = 190, Margin = 30; // margin leaves room for the shadow
    public static double Angle(int i, int n) => -Math.PI / 2 + i * 2 * Math.PI / n;

    /// Rounded annular sector with parallel-sided gaps (port of SliceShape).
    public static Geometry Slice(Point c, double centerAngle, double span, double inner, double outer)
    {
        var r = Math.Min(Corner, Math.Max(0, (outer - inner) / 2 - 0.5));
        double ri = inner + r, ro = outer - r;
        var d = Gap / 2 + r;
        (Point P, double A) CornerPoint(double radius, double edge, double sign)
        {
            var dd = Math.Min(d, radius * 0.95);
            var t = Math.Sqrt(Math.Max(0, radius * radius - dd * dd));
            var u = new Vector(Math.Cos(edge), Math.Sin(edge));
            var n = new Vector(-u.Y * sign, u.X * sign);
            var p = c + u * t + n * dd;
            return (p, Math.Atan2(p.Y - c.Y, p.X - c.X));
        }
        double a0 = centerAngle - span / 2, a1 = centerAngle + span / 2;
        var (is0, _) = CornerPoint(ri, a0, 1);
        var (os0, ao0) = CornerPoint(ro, a0, 1);
        var (oe1, ao1) = CornerPoint(ro, a1, -1);
        var (ie1, _) = CornerPoint(ri, a1, -1);
        double sweepOuter = ao1 - ao0; while (sweepOuter <= 0) sweepOuter += 2 * Math.PI;

        var g = new StreamGeometry();
        using (var ctx = g.Open())
        {
            ctx.BeginFigure(is0, true, true);
            ctx.LineTo(os0, true, true);
            ctx.ArcTo(oe1, new Size(ro, ro), 0, sweepOuter > Math.PI, SweepDirection.Clockwise, true, true);
            ctx.LineTo(ie1, true, true);
            ctx.ArcTo(is0, new Size(ri, ri), 0, sweepOuter > Math.PI, SweepDirection.Counterclockwise, true, true);
        }
        g.Freeze();
        if (r <= 0) return g;
        // Shrink by the corner radius, grow back with a round-joined stroke → evenly rounded corners.
        var rim = g.GetWidenedPathGeometry(new Pen(Brushes.Black, r * 2) { LineJoin = PenLineJoin.Round, StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round });
        var union = Geometry.Combine(g, rim, GeometryCombineMode.Union, null);
        union.Freeze();
        return union;
    }
}

internal static class Theme
{
    public static bool Dark
    {
        get
        {
            try { return (int?)Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1) == 0; }
            catch { return false; }
        }
    }
    public static Color Hex(string hex) => (Color)ColorConverter.ConvertFromString(hex);
    public static readonly FontFamily Icons = new("Segoe Fluent Icons, Segoe MDL2 Assets");
    public static Brush Glass => new LinearGradientBrush(
        Dark ? Color.FromArgb(215, 58, 58, 64) : Color.FromArgb(225, 255, 255, 255),
        Dark ? Color.FromArgb(200, 34, 34, 38) : Color.FromArgb(205, 238, 238, 242), 90);
    public static Brush GlassEdge => new LinearGradientBrush(Color.FromArgb(Dark ? (byte)90 : (byte)230, 255, 255, 255), Color.FromArgb(40, 255, 255, 255), 90);
    public static Brush Text => new SolidColorBrush(Dark ? Colors.White : Color.FromRgb(28, 28, 30));
    public static Brush Muted => new SolidColorBrush(Dark ? Color.FromArgb(110, 255, 255, 255) : Color.FromArgb(110, 0, 0, 0));
}

/// The ring (port of RadialMenu.swift): show at the cursor, hover by angle, click or release to run.
internal sealed class RingWindow : Window
{
    public static RingWindow? Current { get; private set; }
    public static event Action<Command, IReadOnlyList<string>, Point>? CommandChosen;

    readonly Menu menu;
    readonly Grid root = new() { Width = G.Panel + 2 * G.Margin, Height = G.Panel + 2 * G.Margin };
    readonly Point center = new(G.Panel / 2 + G.Margin, G.Panel / 2 + G.Margin);
    readonly List<(Path Shape, Path Fill, FrameworkElement Label, ScaleTransform Push)> slices = new();
    readonly TextBlock hubTitle = new();
    readonly TextBlock hubIcon = new();
    readonly ScaleTransform scale = new(0.72, 0.72);
    readonly RotateTransform rotate = new(-12);
    readonly BlurEffect blur = new() { Radius = 7 };
    readonly DispatcherTimer hoverTimer = new(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(8) };
    readonly DateTime shownAt = DateTime.Now;
    int? hovered;
    bool closing;
    Point screenCenter; // physical pixels

    RingWindow(Menu menu)
    {
        this.menu = menu;
        WindowStyle = WindowStyle.None; AllowsTransparency = true; Background = Brushes.Transparent;
        ResizeMode = ResizeMode.NoResize; ShowInTaskbar = false; Topmost = true; SizeToContent = SizeToContent.WidthAndHeight;
        Content = root;
        root.RenderTransformOrigin = new Point(0.5, 0.5);
        root.RenderTransform = new TransformGroup { Children = { scale, rotate } };
        root.Opacity = 0;
        root.Effect = blur;
        Build();
        hoverTimer.Tick += (_, _) => UpdateHover();
        MouseLeftButtonDown += (_, _) => Commit();
        MouseRightButtonDown += (_, _) => Commit();
        KeyDown += OnKey;
        Deactivated += (_, _) => { if (!closing && (DateTime.Now - shownAt).TotalMilliseconds > 300) Dismiss(); };
    }

    void Build()
    {
        var canvas = new Canvas { Width = root.Width, Height = root.Height };
        root.Children.Add(canvas);
        var n = menu.Items.Count; var span = 2 * Math.PI / n;
        var shadow = new DropShadowEffect { BlurRadius = 24, ShadowDepth = 6, Direction = 270, Opacity = Theme.Dark ? 0.5 : 0.22 };

        var ring = new Canvas { Effect = shadow };
        canvas.Children.Add(ring);
        foreach (var item in menu.Items)
        {
            var angle = G.Angle(item.Id, n);
            var geo = G.Slice(center, angle, span, G.Inner, G.Outer);
            var push = new ScaleTransform(1, 1, center.X, center.Y);
            var shape = new Path { Data = geo, Fill = Theme.Glass, Stroke = Theme.GlassEdge, StrokeThickness = 1, RenderTransform = push };
            var fill = new Path { Data = geo, Fill = new LinearGradientBrush(Theme.Hex(item.Tint), Darker(Theme.Hex(item.Tint)), 90), Opacity = 0, RenderTransform = push, IsHitTestVisible = false };
            ring.Children.Add(shape);
            ring.Children.Add(fill);

            var label = Label(item);
            var mid = (G.Inner + G.Outer) / 2;
            label.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            Canvas.SetLeft(label, center.X + Math.Cos(angle) * mid - label.DesiredSize.Width / 2);
            Canvas.SetTop(label, center.Y + Math.Sin(angle) * mid - label.DesiredSize.Height / 2);
            label.RenderTransform = push;
            label.Opacity = 0;
            canvas.Children.Add(label);
            slices.Add((shape, fill, label, push));
        }

        // Hub
        var hub = new Grid { Width = G.Hub * 2, Height = G.Hub * 2 };
        hub.Children.Add(new Ellipse { Fill = Theme.Glass, Stroke = Theme.GlassEdge, StrokeThickness = 1, Effect = new DropShadowEffect { BlurRadius = 16, ShadowDepth = 3, Direction = 270, Opacity = 0.18 } });
        var stack = new StackPanel { VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        hubIcon.Text = menu.HubGlyph; hubIcon.FontFamily = Theme.Icons; hubIcon.FontSize = 18; hubIcon.Foreground = Theme.Muted; hubIcon.HorizontalAlignment = HorizontalAlignment.Center;
        hubTitle.Text = menu.HubTitle; hubTitle.FontSize = 10.5; hubTitle.FontWeight = FontWeights.SemiBold; hubTitle.Foreground = Theme.Text;
        hubTitle.TextAlignment = TextAlignment.Center; hubTitle.TextWrapping = TextWrapping.Wrap; hubTitle.MaxWidth = G.Hub * 2 - 22; hubTitle.TextTrimming = TextTrimming.CharacterEllipsis; hubTitle.MaxHeight = 30;
        stack.Children.Add(hubIcon);
        stack.Children.Add(new Border { Child = hubTitle, Margin = new Thickness(0, 5, 0, 0), Padding = new Thickness(8, 3, 8, 3), CornerRadius = new CornerRadius(10),
                                        Background = new SolidColorBrush(Theme.Dark ? Color.FromArgb(70, 0, 0, 0) : Color.FromArgb(150, 255, 255, 255)) });
        hub.Children.Add(stack);
        Canvas.SetLeft(hub, center.X - G.Hub); Canvas.SetTop(hub, center.Y - G.Hub);
        canvas.Children.Add(hub);
    }

    static Color Darker(Color c) => Color.FromRgb((byte)(c.R * 0.82), (byte)(c.G * 0.82), (byte)(c.B * 0.82));

    FrameworkElement Label(MenuItem item)
    {
        var color = item.Enabled ? Theme.Text : Theme.Muted;
        if (item.Glyph == null)
            return new TextBlock { Text = item.Caption, FontSize = 15, FontWeight = FontWeights.Heavy, Foreground = color, IsHitTestVisible = false };
        var s = new StackPanel { Width = 74, IsHitTestVisible = false };
        s.Children.Add(new TextBlock { Text = item.Glyph, FontFamily = Theme.Icons, FontSize = 17, Foreground = color, HorizontalAlignment = HorizontalAlignment.Center });
        s.Children.Add(new TextBlock { Text = item.Caption, FontSize = 8.5, FontWeight = FontWeights.Bold, Foreground = color, Margin = new Thickness(0, 5, 0, 0),
                                       HorizontalAlignment = HorizontalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis });
        return s;
    }

    // MARK: Show / dismiss

    public static void Show(Menu menu, Win32.POINT cursor)
    {
        Current?.CloseNow();
        var w = new RingWindow(menu);
        Current = w;
        w.SourceInitialized += (_, _) => w.Place(cursor);
        w.Show();
        w.Activate();
        w.Open();
    }

    /// Centre the ring on the cursor (physical px → DIPs), nudged to stay on screen.
    void Place(Win32.POINT cursor)
    {
        var source = PresentationSource.FromVisual(this);
        var toDip = source?.CompositionTarget?.TransformFromDevice ?? Matrix.Identity;
        var dip = toDip.Transform(new Point(cursor.X, cursor.Y));
        var screen = System.Windows.Forms.Screen.FromPoint(new System.Drawing.Point(cursor.X, cursor.Y)).WorkingArea;
        var tl = toDip.Transform(new Point(screen.Left, screen.Top)); var br = toDip.Transform(new Point(screen.Right, screen.Bottom));
        var m = G.Outer + G.HotGrowth + 8;
        dip.X = Math.Clamp(dip.X, tl.X + m, br.X - m); dip.Y = Math.Clamp(dip.Y, tl.Y + m, br.Y - m);
        Left = dip.X - center.X; Top = dip.Y - center.Y;
        var toDevice = source?.CompositionTarget?.TransformToDevice ?? Matrix.Identity;
        screenCenter = toDevice.Transform(dip);
    }

    void Open()
    {
        Platform.HoverSound.Shared.GetType(); // warm up the audio engine
        var spring = new BackEase { Amplitude = 0.35, EasingMode = EasingMode.EaseOut };
        Animate(scale, ScaleTransform.ScaleXProperty, 1, 0.42, spring);
        Animate(scale, ScaleTransform.ScaleYProperty, 1, 0.42, spring);
        Animate(rotate, RotateTransform.AngleProperty, 0, 0.42, new CubicEase { EasingMode = EasingMode.EaseOut });
        Animate(blur, BlurEffect.RadiusProperty, 0, 0.3, new CubicEase { EasingMode = EasingMode.EaseOut });
        Animate(root, OpacityProperty, 1, 0.18, null);
        for (var i = 0; i < slices.Count; i++)
            Animate(slices[i].Label, OpacityProperty, 1, 0.24, new CubicEase { EasingMode = EasingMode.EaseOut }, 0.06 + i * 0.018);
        hoverTimer.Start();
    }

    public void Dismiss()
    {
        if (closing) return;
        closing = true;
        hoverTimer.Stop();
        var ease = new CubicEase { EasingMode = EasingMode.EaseIn };
        Animate(scale, ScaleTransform.ScaleXProperty, 0.72, 0.17, ease);
        Animate(scale, ScaleTransform.ScaleYProperty, 0.72, 0.17, ease);
        Animate(blur, BlurEffect.RadiusProperty, 7, 0.17, ease);
        var fade = new DoubleAnimation(0, TimeSpan.FromSeconds(0.17)) { EasingFunction = ease };
        fade.Completed += (_, _) => CloseNow();
        root.BeginAnimation(OpacityProperty, fade);
    }

    void CloseNow()
    {
        hoverTimer.Stop();
        if (Current == this) Current = null;
        try { Close(); } catch { }
    }

    static void Animate(IAnimatable target, DependencyProperty p, double to, double seconds, IEasingFunction? ease, double delay = 0) =>
        target.BeginAnimation(p, new DoubleAnimation(to, TimeSpan.FromSeconds(seconds)) { EasingFunction = ease, BeginTime = TimeSpan.FromSeconds(delay) });

    // MARK: Interaction

    void UpdateHover()
    {
        if (closing || !Win32.GetCursorPos(out var p)) return;
        var source = PresentationSource.FromVisual(this);
        var scaleX = source?.CompositionTarget?.TransformToDevice.M11 ?? 1;
        double dx = (p.X - screenCenter.X) / scaleX, dy = (p.Y - screenCenter.Y) / scaleX;
        var dist = Math.Sqrt(dx * dx + dy * dy);
        int? index = null;
        if (dist >= G.HoverInner && dist <= G.HoverOuter)
        {
            var n = menu.Items.Count; var step = 2 * Math.PI / n;
            var a = Math.Atan2(dy, dx) + Math.PI / 2;
            if (a < 0) a += 2 * Math.PI;
            index = (int)Math.Round(a / step) % n;
        }
        if (index == hovered) return;
        if (hovered is { } old) SetHot(old, false);
        hovered = index;
        if (index is { } i)
        {
            var item = menu.Items[i];
            SetHot(i, item.Enabled);
            Platform.HoverSound.Shared.Play(item.Enabled);
            hubTitle.Text = item.Enabled ? item.Title : item.DisabledHint;
            hubIcon.Foreground = item.Enabled ? new SolidColorBrush(Theme.Hex(item.Tint)) : Theme.Muted;
        }
        else { hubTitle.Text = menu.HubTitle; hubIcon.Foreground = Theme.Muted; }
    }

    void SetHot(int i, bool hot)
    {
        var (_, fill, label, push) = slices[i];
        var ease = new QuadraticEase { EasingMode = EasingMode.EaseOut };
        Animate(fill, OpacityProperty, hot ? 0.95 : 0, 0.18, ease);
        var s = hot ? 1 + G.HotGrowth / G.Outer : 1;
        Animate(push, ScaleTransform.ScaleXProperty, s, 0.18, ease);
        Animate(push, ScaleTransform.ScaleYProperty, s, 0.18, ease);
        SetLabelColor(label, hot ? Brushes.White : menu.Items[i].Enabled ? Theme.Text : Theme.Muted);
    }

    static void SetLabelColor(FrameworkElement label, Brush brush)
    {
        if (label is TextBlock t) t.Foreground = brush;
        else if (label is Panel p) foreach (var c in p.Children.OfType<TextBlock>()) c.Foreground = brush;
    }

    /// Right button released after the triggering press: "drag to a slice and let go".
    public void TriggerReleased()
    {
        if ((DateTime.Now - shownAt).TotalSeconds > 0.18 && hovered != null) Commit();
    }

    /// A click somewhere else on screen (from the global hook).
    public void ClickedElsewhere()
    {
        if (!Win32.GetCursorPos(out var p)) return;
        var source = PresentationSource.FromVisual(this);
        var s = source?.CompositionTarget?.TransformToDevice.M11 ?? 1;
        if (Math.Sqrt(Math.Pow((p.X - screenCenter.X) / s, 2) + Math.Pow((p.Y - screenCenter.Y) / s, 2)) > G.Panel / 2) Dismiss();
    }

    void Commit()
    {
        if (closing) return;
        if (hovered is not { } h) { Dismiss(); return; }
        var item = menu.Items[h];
        if (!item.Enabled) { System.Media.SystemSounds.Beep.Play(); return; }
        var at = screenCenter;
        Dismiss();
        CommandChosen?.Invoke(item.Command, menu.Files, at);
    }

    void OnKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape) { Dismiss(); return; }
        if (e.Key == Key.Enter) { Commit(); return; }
        var digit = e.Key is >= Key.D1 and <= Key.D9 ? e.Key - Key.D1 + 1 : e.Key is >= Key.NumPad1 and <= Key.NumPad9 ? e.Key - Key.NumPad1 + 1 : 0;
        if (digit > 0 && digit <= menu.Items.Count) { hovered = digit - 1; Commit(); }
    }
}
