using System.Text;
using System.Text.RegularExpressions;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;

namespace Rondel.Core;

/// Documents and EPUB (port of DocWorker.swift). pandoc reads/writes; PDF via Office → WebView2 → built-in renderer.
public static class DocWorker
{
    static readonly HashSet<string> OfficeFirst = new() { "doc", "docx", "odt", "rtf" };

    public static WorkResult Convert(IReadOnlyList<string> files, DocFormat format)
    {
        var outputs = new List<string>();
        foreach (var f in files) if (DocFormats.Of(f) != format) outputs.Add(ConvertOne(f, format));
        if (outputs.Count == 0) return new WorkResult($"Already {format.ToString().ToUpperInvariant()}");
        var what = outputs.Count == 1 ? $"“{Path.GetFileName(outputs[0])}”" : $"{outputs.Count} files";
        return new WorkResult($"Saved {what}", outputs);
    }

    public static string ConvertOne(string path, DocFormat format)
    {
        var title = Path.GetFileNameWithoutExtension(path);
        var tmp = FileOps.TempDir();
        try
        {
            var src = Readable(path, tmp);
            switch (format)
            {
                case DocFormat.Txt: { var o = FileOps.Sibling(path, "txt"); Pandoc(src, "plain", o, new[] { "--wrap=none" }); return o; }
                case DocFormat.Html: { var o = FileOps.Sibling(path, "html"); Pandoc(src, "html5", o, new[] { "-s", "--embed-resources", "--metadata", $"pagetitle={title}" }); return o; }
                case DocFormat.Docx: { var o = FileOps.Sibling(path, "docx"); Pandoc(src, "docx", o); return o; }
                case DocFormat.Md: { var o = FileOps.Sibling(path, "md"); Pandoc(src, "gfm", o, new[] { "--wrap=none" }); return o; }
                case DocFormat.Epub: { var o = FileOps.Sibling(path, "epub"); Pandoc(src, "epub3", o, new[] { "--metadata", $"title={title}" }); return o; }
                case DocFormat.Pdf: { var o = FileOps.Sibling(path, "pdf"); MakePdf(path, src, o, tmp); return o; }
                default:
                {
                    var pdf = Path.Combine(tmp, "doc.pdf");
                    MakePdf(path, src, pdf, tmp);
                    var folder = FileOps.SiblingFolder(path, "Pages");
                    PdfWorker.RenderPages(pdf, title, folder, format == DocFormat.Jpg);
                    return folder;
                }
            }
        }
        finally { FileOps.TryDelete(tmp); }
    }

    /// pandoc can't read legacy .doc; Word or LibreOffice turns it into .docx first.
    static string Readable(string path, string tmp)
    {
        if (FileKinds.Ext(path) != "doc") return path;
        var office = Platform.Current.Office;
        if (office?.CanOpenDoc != true) throw new WorkException("Old .doc files need Word or LibreOffice");
        var docx = Path.Combine(tmp, Path.GetFileNameWithoutExtension(path) + ".docx");
        office.Convert(path, "docx", docx);
        return docx;
    }

    /// Best available renderer: Office for office formats, WebView2 for everything via HTML, else built-in.
    public static void MakePdf(string original, string src, string output, string tmp)
    {
        if (OfficeFirst.Contains(FileKinds.Ext(original)) && Platform.Current.Office?.CanOpenDoc == true)
        {
            try { Platform.Current.Office.Convert(original, "pdf", output); return; }
            catch (Exception e) { Log.Write($"office pdf failed: {e.Message}"); }
        }
        if (Platform.Current.HtmlToPdf != null)
        {
            var html = Path.Combine(tmp, "doc.html");
            Pandoc(src, "html5", html, new[] { "-s", "--embed-resources", "--metadata", $"pagetitle={Path.GetFileNameWithoutExtension(original)}" });
            Platform.Current.HtmlToPdf.Convert(html, output, landscape: false);
            return;
        }
        var md = Path.Combine(tmp, "doc.md");
        Pandoc(src, "gfm", md, new[] { "--wrap=none" });
        SimplePdf.FromMarkdown(File.ReadAllText(md), output);
    }

    public static void Pandoc(string input, string to, string output, IEnumerable<string>? extra = null)
    {
        var args = new List<string>();
        var ext = FileKinds.Ext(input);
        if (ext is "md" or "markdown" or "txt" or "text") args.AddRange(new[] { "-f", "gfm" });
        if (ext == "htm") args.AddRange(new[] { "-f", "html" });
        args.AddRange(new[] { "-t", to, "-o", output });
        if (extra != null) args.AddRange(extra);
        args.Add(input);
        Shell.Run(ExternalTool.Pandoc.Require(), args, cwd: Path.GetDirectoryName(Path.GetFullPath(input)));
    }
}

/// Presentations → PDF/JPG/PNG through PowerPoint (COM) or LibreOffice.
public static class SlideWorker
{
    public static WorkResult Convert(IReadOnlyList<string> files, SlideFormat format)
    {
        var office = Platform.Current.Office;
        if (office?.CanExportSlides != true) throw new WorkException("Needs PowerPoint or LibreOffice");
        var outputs = new List<string>();
        foreach (var f in files)
        {
            var tmp = FileOps.TempDir();
            try
            {
                var pdf = Path.Combine(tmp, "slides.pdf");
                office.Convert(f, "pdf", pdf);
                if (format == SlideFormat.Pdf) { var o = FileOps.Sibling(f, "pdf"); File.Move(pdf, o); outputs.Add(o); }
                else
                {
                    var folder = FileOps.SiblingFolder(f, "Slides");
                    PdfWorker.RenderPages(pdf, Path.GetFileNameWithoutExtension(f), folder, format == SlideFormat.Jpg);
                    outputs.Add(folder);
                }
            }
            finally { FileOps.TryDelete(tmp); }
        }
        var what = files.Count == 1 ? $"“{Path.GetFileNameWithoutExtension(files[0])}”" : $"{files.Count} presentations";
        return new WorkResult($"Exported {what}", outputs);
    }
}

/// Built-in PDF renderer (QuestPDF) used when neither Office nor WebView2 is available:
/// headings, paragraphs, bullet lists and simple tables from Markdown.
public static class SimplePdf
{
    public static void FromMarkdown(string md, string output)
    {
        QuestPDF.Settings.License = LicenseType.Community;
        var lines = md.Replace("\r", "").Split('\n');
        Document.Create(c => c.Page(page =>
        {
            page.Size(PageSizes.A4);
            page.Margin(54);
            page.DefaultTextStyle(t => t.FontSize(11).FontColor(Colors.Black));
            page.Content().Column(col =>
            {
                col.Spacing(6);
                var para = new StringBuilder();
                void Flush() { if (para.Length > 0) { var t = para.ToString().Trim(); col.Item().Text(Inline(t)); para.Clear(); } }
                foreach (var raw in lines)
                {
                    var line = raw.TrimEnd();
                    if (line.Length == 0) { Flush(); continue; }
                    var h = Regex.Match(line, @"^(#{1,6})\s+(.*)");
                    if (h.Success) { Flush(); var size = 22 - h.Groups[1].Length * 2; col.Item().PaddingTop(6).Text(Inline(h.Groups[2].Value)).FontSize(size).Bold(); continue; }
                    if (Regex.IsMatch(line, @"^\s*[-*+]\s+")) { Flush(); col.Item().PaddingLeft(14).Text("•  " + Inline(Regex.Replace(line, @"^\s*[-*+]\s+", ""))); continue; }
                    if (line.StartsWith('|'))
                    {
                        Flush();
                        if (Regex.IsMatch(line, @"^\|[\s\-:|]+\|$")) continue;
                        var cells = line.Trim('|').Split('|').Select(x => Inline(x.Trim())).ToArray();
                        col.Item().Row(r => { foreach (var cell in cells) r.RelativeItem().Border(0.5f).BorderColor(Colors.Grey.Lighten1).Padding(3).Text(cell); });
                        continue;
                    }
                    para.Append(line).Append(' ');
                }
                Flush();
            });
        })).GeneratePdf(output);
    }

    static string Inline(string s) => Regex.Replace(s, @"(\*\*|__|\*|_|`)", "");
}
