using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using Microsoft.Web.WebView2.Core;
using Rondel.Core;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage;
using Windows.Storage.Streams;

namespace Rondel.App.Platform;

/// Windows replacements for Apple's frameworks, layered on top of the cross-platform defaults.
internal static class WindowsPlatform
{
    public static PlatformServices Create()
    {
        var s = Core.Platform.CreateDefault();
        s.Clipboard = new WpfClipboard();
        if (OcrEngine.TryCreateFromUserProfileLanguages() != null) s.Ocr = new WindowsOcr();
        if (HeifEncoderAvailable()) s.Heic = new WicHeicEncoder();
        if (WebView2Available()) s.HtmlToPdf = new WebViewPdf();
        var office = new MicrosoftOffice();
        if (office.CanOpenDoc || office.CanExportSlides) s.Office = office;
        return s;
    }

    static bool WebView2Available()
    {
        try { return CoreWebView2Environment.GetAvailableBrowserVersionString() != null; } catch { return false; }
    }

    static bool HeifEncoderAvailable()
    {
        try { return BitmapEncoder.GetEncoderInformationEnumerator().Any(e => e.CodecId == BitmapEncoder.HeifEncoderId); } catch { return false; }
    }

    internal static T Run<T>(Func<Task<T>> body) => Task.Run(body).GetAwaiter().GetResult();
}

/// WPF clipboard needs the STA UI thread.
internal sealed class WpfClipboard : IClipboard
{
    public void SetText(string text) =>
        Application.Current.Dispatcher.Invoke(() => { try { Clipboard.SetText(text); } catch (Exception e) { Log.Write($"clipboard: {e.Message}"); } });
}

/// Windows.Media.Ocr — the built-in, offline text recognizer.
internal sealed class WindowsOcr : IOcr
{
    static async Task<OcrResult> RecognizeAsync(string path)
    {
        var file = await StorageFile.GetFileFromPathAsync(Path.GetFullPath(path));
        using IRandomAccessStream stream = await file.OpenAsync(FileAccessMode.Read);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
        var engine = OcrEngine.TryCreateFromUserProfileLanguages() ?? throw new WorkException("Text recognition isn't available");
        return await engine.RecognizeAsync(bitmap);
    }

    public string Recognize(string imagePath) =>
        string.Join("\n", WindowsPlatform.Run(() => RecognizeAsync(imagePath)).Lines.Select(l => l.Text));

    public List<(string Text, double X, double Y, double W, double H)> Lines(string imagePath)
    {
        var result = WindowsPlatform.Run(() => RecognizeAsync(imagePath));
        var lines = new List<(string, double, double, double, double)>();
        foreach (var line in result.Lines)
        {
            if (line.Words.Count == 0) continue;
            // Split a line into cells where the gap between words is wide (columns in tables).
            var cell = new List<OcrWord> { line.Words[0] };
            void Flush()
            {
                var x0 = cell.Min(w => w.BoundingRect.X); var y0 = cell.Min(w => w.BoundingRect.Y);
                var x1 = cell.Max(w => w.BoundingRect.X + w.BoundingRect.Width); var y1 = cell.Max(w => w.BoundingRect.Y + w.BoundingRect.Height);
                lines.Add((string.Join(" ", cell.Select(w => w.Text)), x0, y0, x1 - x0, y1 - y0));
            }
            for (var i = 1; i < line.Words.Count; i++)
            {
                var prev = line.Words[i - 1].BoundingRect; var cur = line.Words[i].BoundingRect;
                if (cur.X - (prev.X + prev.Width) > prev.Height * 1.2) { Flush(); cell = new(); }
                cell.Add(line.Words[i]);
            }
            Flush();
        }
        return lines;
    }
}

/// HEIC via the Windows Imaging Component (needs Microsoft's "HEIF Image Extensions").
internal sealed class WicHeicEncoder : IHeicEncoder
{
    public void Encode(string inputPng, string outputHeic, int quality) => WindowsPlatform.Run(async () =>
    {
        var input = await StorageFile.GetFileFromPathAsync(Path.GetFullPath(inputPng));
        using var inStream = await input.OpenAsync(FileAccessMode.Read);
        var decoder = await BitmapDecoder.CreateAsync(inStream);
        using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied);
        var folder = await StorageFolder.GetFolderFromPathAsync(Path.GetDirectoryName(Path.GetFullPath(outputHeic))!);
        var output = await folder.CreateFileAsync(Path.GetFileName(outputHeic), CreationCollisionOption.ReplaceExisting);
        using var outStream = await output.OpenAsync(FileAccessMode.ReadWrite);
        var options = new BitmapPropertySet { ["ImageQuality"] = new BitmapTypedValue(quality / 100.0, Windows.Foundation.PropertyType.Single) };
        var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.HeifEncoderId, outStream, options);
        encoder.SetSoftwareBitmap(bitmap);
        await encoder.FlushAsync();
        return true;
    });
}

/// HTML → PDF with Edge WebView2 (best-quality rendering of documents and spreadsheets).
internal sealed class WebViewPdf : IHtmlToPdf
{
    public void Convert(string htmlFile, string pdfOut, bool landscape)
    {
        Application.Current.Dispatcher.Invoke(async () =>
        {
            var window = new Window { Width = 1, Height = 1, ShowInTaskbar = false, WindowStyle = WindowStyle.None, Left = -10000, Top = -10000, ShowActivated = false };
            var host = new System.Windows.Interop.WindowInteropHelper(window);
            window.Show();
            try
            {
                var dataDir = Path.Combine(Core.Prefs.Dir, "WebView2");
                var env = await CoreWebView2Environment.CreateAsync(null, dataDir);
                var controller = await env.CreateCoreWebView2ControllerAsync(host.Handle);
                var done = new TaskCompletionSource<bool>();
                controller.CoreWebView2.NavigationCompleted += (_, e) => done.TrySetResult(e.IsSuccess);
                controller.CoreWebView2.Navigate(new Uri(Path.GetFullPath(htmlFile)).AbsoluteUri);
                if (!await done.Task) throw new WorkException("Couldn't render the document");
                var settings = env.CreatePrintSettings();
                settings.Orientation = landscape ? CoreWebView2PrintOrientation.Landscape : CoreWebView2PrintOrientation.Portrait;
                settings.ShouldPrintBackgrounds = true;
                settings.MarginTop = settings.MarginBottom = settings.MarginLeft = settings.MarginRight = 0.75;
                if (!await controller.CoreWebView2.PrintToPdfAsync(pdfOut, settings)) throw new WorkException("Couldn't make PDF");
                controller.Close();
            }
            finally { window.Close(); }
        }).Wait();
        if (!File.Exists(pdfOut)) throw new WorkException("Couldn't make PDF");
    }
}

/// Word / PowerPoint / Excel through COM automation (only when Office is installed).
internal sealed class MicrosoftOffice : IOffice
{
    static bool Registered(string progId) => Type.GetTypeFromProgID(progId) != null;
    public bool CanExportSlides => Registered("PowerPoint.Application") || ExternalTool.Soffice.IsAvailable;
    public bool CanOpenDoc => Registered("Word.Application") || ExternalTool.Soffice.IsAvailable;

    public void Convert(string input, string targetExt, string output)
    {
        var ext = FileKinds.Ext(input);
        try
        {
            if (ext is "ppt" or "pptx" or "odp" && Registered("PowerPoint.Application")) { PowerPoint(input, output); return; }
            if (ext is "doc" or "docx" or "odt" or "rtf" && Registered("Word.Application")) { Word(input, targetExt, output); return; }
            if (ext is "xls" or "xlsx" or "ods" && Registered("Excel.Application")) { Excel(input, targetExt, output); return; }
        }
        catch (Exception e) when (e is not WorkException) { Log.Write($"office COM failed: {e.Message}"); }
        if (ExternalTool.Soffice.IsAvailable) { LibreOffice.Convert(input, targetExt, output); return; }
        throw new WorkException("Needs Microsoft Office or LibreOffice");
    }

    static void PowerPoint(string input, string output)
    {
        dynamic app = Activator.CreateInstance(Type.GetTypeFromProgID("PowerPoint.Application")!)!;
        try
        {
            dynamic deck = app.Presentations.Open(Path.GetFullPath(input), -1 /*ReadOnly*/, 0, 0 /*WithWindow false*/);
            deck.SaveAs(Path.GetFullPath(output), 32 /*ppSaveAsPDF*/);
            deck.Close();
        }
        finally { app.Quit(); Marshal.FinalReleaseComObject(app); }
    }

    static void Word(string input, string targetExt, string output)
    {
        dynamic app = Activator.CreateInstance(Type.GetTypeFromProgID("Word.Application")!)!;
        try
        {
            app.Visible = false;
            dynamic doc = app.Documents.Open(Path.GetFullPath(input), false, true /*ReadOnly*/);
            doc.SaveAs2(Path.GetFullPath(output), targetExt == "pdf" ? 17 /*wdFormatPDF*/ : 16 /*wdFormatDocumentDefault*/);
            doc.Close(false);
        }
        finally { app.Quit(false); Marshal.FinalReleaseComObject(app); }
    }

    static void Excel(string input, string targetExt, string output)
    {
        dynamic app = Activator.CreateInstance(Type.GetTypeFromProgID("Excel.Application")!)!;
        try
        {
            app.Visible = false; app.DisplayAlerts = false;
            dynamic book = app.Workbooks.Open(Path.GetFullPath(input), 0, true);
            if (targetExt == "pdf") book.ExportAsFixedFormat(0, Path.GetFullPath(output));
            else book.SaveAs(Path.GetFullPath(output), 51 /*xlOpenXMLWorkbook*/);
            book.Close(false);
        }
        finally { app.Quit(); Marshal.FinalReleaseComObject(app); }
    }
}
