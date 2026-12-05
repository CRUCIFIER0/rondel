using System.Text;
using ImageMagick;
using PdfSharp.Pdf;
using PdfSharp.Pdf.Advanced;
using PdfSharp.Pdf.IO;
using PdfSharp.Pdf.Security;
using PdfPig = UglyToad.PdfPig;

namespace Rondel.Core;

/// PDF tools (port of PDFWorker.swift). PDFsharp edits, PDFium renders, PdfPig reads text.
public static class PdfWorker
{
    public static WorkResult Run(PdfAction a, IReadOnlyList<string> files, string? password) => a switch
    {
        PdfAction.Compress => Compress(files),
        PdfAction.Merge => Merge(files),
        PdfAction.Split => PerFile(files, "Split", f => new[] { Split(f) }),
        PdfAction.Rotate => PerFile(files, "Rotated", f => new[] { Rotate(f) }),
        PdfAction.Images => PerFile(files, "Exported", f => new[] { ToImages(f) }),
        PdfAction.Text => ExtractText(files),
        PdfAction.Protect => PerFile(files, "Protected", f => new[] { Protect(f, password ?? "") }),
        PdfAction.Unlock => PerFile(files, "Unlocked", f => new[] { Unlock(f, password ?? "") }),
        PdfAction.Metadata => PerFile(files, "Removed metadata from", f => new[] { StripMetadata(f) }),
        _ => throw new WorkException("Organize opens a window"),
    };

    static WorkResult PerFile(IReadOnlyList<string> files, string verb, Func<string, IEnumerable<string>> body)
    {
        var outputs = files.SelectMany(body).ToList();
        var what = files.Count == 1 ? $"“{Path.GetFileNameWithoutExtension(files[0])}”" : $"{files.Count} PDFs";
        return new WorkResult($"{verb} {what}", outputs);
    }

    public static PdfDocument Open(string path, PdfDocumentOpenMode mode = PdfDocumentOpenMode.Modify)
    {
        try { return PdfReader.Open(path, mode); }
        catch (PdfReaderException e) when (e.Message.Contains("password", StringComparison.OrdinalIgnoreCase))
        { throw new WorkException($"“{Path.GetFileName(path)}” is locked — Unlock it first"); }
        catch (Exception e) when (e is not WorkException) { throw new WorkException($"Couldn't open “{Path.GetFileName(path)}”"); }
    }

    public static bool IsLocked(string path)
    {
        try { using var d = PdfReader.Open(path, PdfDocumentOpenMode.Import); return false; } catch { return true; }
    }

    static WorkResult Merge(IReadOnlyList<string> files)
    {
        var sorted = files.OrderBy(f => Path.GetFileName(f), StringComparer.CurrentCultureIgnoreCase).ToList();
        using var output = new PdfDocument();
        foreach (var f in sorted)
        {
            using var input = Open(f, PdfDocumentOpenMode.Import);
            foreach (var page in input.Pages) output.AddPage(page);
        }
        var outPath = FileOps.Unique(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(sorted[0]))!, "Merged.pdf"));
        var pages = output.PageCount; // read before saving: PDFsharp locks the document once saved
        output.Save(outPath);
        return new WorkResult($"Merged {sorted.Count} PDFs · {pages} pages", new[] { outPath });
    }

    static string Split(string path)
    {
        using var doc = Open(path, PdfDocumentOpenMode.Import);
        var stem = Path.GetFileNameWithoutExtension(path);
        var folder = FileOps.SiblingFolder(path, "Pages");
        var digits = doc.PageCount.ToString().Length;
        for (var i = 0; i < doc.PageCount; i++)
        {
            Job.CheckCancelled();
            using var single = new PdfDocument();
            single.AddPage(doc.Pages[i]);
            single.Save(Path.Combine(folder, $"{stem} – {(i + 1).ToString().PadLeft(digits, '0')}.pdf"));
        }
        return folder;
    }

    static string Rotate(string path)
    {
        using var doc = Open(path);
        foreach (var page in doc.Pages) page.Rotate = (page.Rotate + 90) % 360;
        var outPath = FileOps.Sibling(path, "rotated", "pdf");
        doc.Save(outPath);
        return outPath;
    }

    static string Protect(string path, string password)
    {
        using var doc = Open(path);
        doc.SecuritySettings.UserPassword = password;
        doc.SecuritySettings.OwnerPassword = password;
        var outPath = FileOps.Sibling(path, "protected", "pdf");
        doc.Save(outPath);
        return outPath;
    }

    static string Unlock(string path, string password)
    {
        if (!IsEncryptedFile(path)) throw new WorkException("That PDF isn't password-protected");
        PdfDocument doc;
        try { doc = PdfReader.Open(path, password, PdfDocumentOpenMode.Modify); }
        catch { throw new WorkException("Wrong password"); }
        using (doc)
        {
            doc.SecurityHandler.SetEncryptionToNoneAndResetPasswords();
            var outPath = FileOps.Sibling(path, "unlocked", "pdf");
            doc.Save(outPath);
            return outPath;
        }
    }

    static bool IsEncryptedFile(string path)
    {
        var tail = File.ReadAllBytes(path);
        return Encoding.Latin1.GetString(tail).Contains("/Encrypt");
    }

    static string StripMetadata(string path)
    {
        using var doc = Open(path);
        doc.Info.Elements.Clear();
        doc.Internals.Catalog.Elements.Remove("/Metadata");
        var outPath = FileOps.Sibling(path, "no metadata", "pdf");
        doc.Save(outPath);
        return outPath;
    }

    // MARK: Compress — re-encode embedded images as JPEG and downsample them (text stays vector).

    static WorkResult Compress(IReadOnlyList<string> files)
    {
        long before = 0, after = 0;
        var outputs = new List<string>();
        var strength = Prefs.Current.PdfCompression;
        foreach (var f in files)
        {
            using var doc = Open(f);
            var pageNo = 0;
            foreach (var page in doc.Pages)
            {
                Job.CheckCancelled();
                Job.Current?.Report((double)pageNo++ / Math.Max(doc.PageCount, 1));
                var maxPx = (int)(page.Width.Point / 72.0 * strength.PdfDpi());
                RecompressImages(page.Resources, maxPx, strength.PdfQuality(), new HashSet<PdfDictionary>());
            }
            doc.Options.CompressContentStreams = true;
            doc.Options.NoCompression = false;
            var outPath = FileOps.Sibling(f, "compressed", "pdf");
            doc.Save(outPath);
            long b = FileOps.Size(f), a = FileOps.Size(outPath);
            if (a >= b) { File.Delete(outPath); continue; }
            before += b; after += a; outputs.Add(outPath);
        }
        return new WorkResult(FileOps.SizeReport(before, after, outputs), outputs);
    }

    static void RecompressImages(PdfDictionary? resources, int maxPx, int quality, HashSet<PdfDictionary> seen)
    {
        var xobjects = resources?.Elements.GetDictionary("/XObject");
        if (xobjects == null) return;
        foreach (var key in xobjects.Elements.Keys.ToList())
        {
            if (xobjects.Elements.GetReference(key)?.Value is not PdfDictionary x || !seen.Add(x)) continue;
            var subtype = x.Elements.GetName("/Subtype");
            if (subtype == "/Form") { RecompressImages(x.Elements.GetDictionary("/Resources"), maxPx, quality, seen); continue; }
            if (subtype != "/Image" || x.Stream == null) continue;
            try { RecompressImage(x, maxPx, quality); } catch (Exception e) { Log.Write($"skip image: {e.Message}"); }
        }
    }

    static void RecompressImage(PdfDictionary x, int maxPx, int quality)
    {
        if (x.Elements.GetBoolean("/ImageMask") || x.Elements.ContainsKey("/Decode")) return;
        var filter = x.Elements["/Filter"]?.ToString() ?? "";
        var width = x.Elements.GetInteger("/Width"); var height = x.Elements.GetInteger("/Height");
        var bpc = x.Elements.GetInteger("/BitsPerComponent");
        var channels = Channels(x.Elements["/ColorSpace"]);
        MagickImage image;
        if (filter.Contains("/DCTDecode") && !filter.Contains('['))
        {
            image = new MagickImage(x.Stream.Value);
        }
        else if (filter.Contains("/FlateDecode") && bpc == 8 && channels is 1 or 3)
        {
            if (!x.Stream.TryUncompress()) return;
            var raw = x.Stream.Value;
            if (raw.Length < width * height * channels) return;
            var settings = new PixelReadSettings((uint)width, (uint)height, StorageType.Char, channels == 3 ? "RGB" : "R");
            image = new MagickImage();
            image.ReadPixels(raw, settings);
            if (channels == 1) image.ColorSpace = ColorSpace.Gray;
        }
        else return;

        using (image)
        {
            if (Math.Max(image.Width, image.Height) > maxPx && maxPx > 0)
                image.Resize(new MagickGeometry((uint)maxPx, (uint)maxPx) { Greater = true });
            image.Quality = (uint)quality;
            image.Format = MagickFormat.Jpeg;
            image.Strip();
            var jpeg = image.ToByteArray();
            if (jpeg.Length >= x.Stream.Length && filter.Contains("/DCTDecode")) return; // no gain
            x.Stream.Value = jpeg;
            x.Elements.SetName("/Filter", "/DCTDecode");
            x.Elements.Remove("/DecodeParms");
            x.Elements.SetInteger("/Width", (int)image.Width);
            x.Elements.SetInteger("/Height", (int)image.Height);
            x.Elements.SetInteger("/BitsPerComponent", 8);
            x.Elements.SetName("/ColorSpace", image.ColorSpace == ColorSpace.Gray ? "/DeviceGray" : "/DeviceRGB");
        }
    }

    /// Colour channels of an image's colour space: DeviceRGB/Gray, or ICC profiles (by their /N). 0 = unsupported.
    static int Channels(PdfItem? cs)
    {
        if (cs is PdfReference r) cs = r.Value;
        if (cs is PdfName name) return name.Value switch { "/DeviceRGB" => 3, "/DeviceGray" => 1, _ => 0 };
        if (cs is PdfArray arr && arr.Elements.Count >= 2 && arr.Elements.GetName(0) == "/ICCBased")
        {
            var profile = arr.Elements.GetDictionary(1);
            return profile?.Elements.GetInteger("/N") switch { 3 => 3, 1 => 1, _ => 0 };
        }
        return 0;
    }

    // MARK: Rendering and text

    /// Renders every page at 144 dpi as "<base> – 01.png" (or .jpg) into `folder`.
    public static void RenderPages(string pdfPath, string baseName, string folder, bool jpeg, string? password = null)
    {
        var bytes = File.ReadAllBytes(pdfPath);
        var count = PDFtoImage.Conversion.GetPageCount(bytes, password);
        var digits = count.ToString().Length;
        var options = new PDFtoImage.RenderOptions(Dpi: 144, WithAnnotations: true, BackgroundColor: SkiaSharp.SKColors.White);
        for (var i = 0; i < count; i++)
        {
            Job.CheckCancelled();
            Job.Current?.Report((double)i / count);
            var name = Path.Combine(folder, $"{baseName} – {(i + 1).ToString().PadLeft(digits, '0')}.{(jpeg ? "jpg" : "png")}");
            using var s = File.Create(name);
            if (jpeg) PDFtoImage.Conversion.SaveJpeg(s, bytes, i, password, options);
            else PDFtoImage.Conversion.SavePng(s, bytes, i, password, options);
        }
    }

    static string ToImages(string path)
    {
        if (IsLocked(path)) throw new WorkException($"“{Path.GetFileName(path)}” is locked — Unlock it first");
        var folder = FileOps.SiblingFolder(path, "Images");
        RenderPages(path, Path.GetFileNameWithoutExtension(path), folder, jpeg: false);
        return folder;
    }

    /// Plain text of each page; scanned pages go through OCR when the platform has it.
    public static (List<string> Pages, bool UsedOcr) PageTexts(string path)
    {
        if (IsLocked(path)) throw new WorkException($"“{Path.GetFileName(path)}” is locked — Unlock it first");
        var pages = new List<string>(); var ocr = false;
        using var doc = PdfPig.PdfDocument.Open(path);
        var index = 0;
        foreach (var page in doc.GetPages())
        {
            var text = PdfPig.DocumentLayoutAnalysis.TextExtractor.ContentOrderTextExtractor.GetText(page).Trim();
            if (text.Length == 0 && Platform.Current.Ocr != null)
            {
                var img = RenderOne(path, index);
                try { text = Platform.Current.Ocr.Recognize(img).Trim(); ocr |= text.Length > 0; } finally { FileOps.TryDelete(img); }
            }
            pages.Add(text);
            index++;
        }
        return (pages, ocr);
    }

    public static string RenderOne(string path, int pageIndex, int dpi = 200)
    {
        var tmp = Path.Combine(Path.GetTempPath(), $"rondel-page-{Guid.NewGuid():N}.png");
        using var s = File.Create(tmp);
        PDFtoImage.Conversion.SavePng(s, File.ReadAllBytes(path), pageIndex, null, new PDFtoImage.RenderOptions(Dpi: dpi, BackgroundColor: SkiaSharp.SKColors.White));
        return tmp;
    }

    static WorkResult ExtractText(IReadOnlyList<string> files)
    {
        var outputs = new List<string>(); var all = new StringBuilder();
        foreach (var f in files)
        {
            var (pages, _) = PageTexts(f);
            var text = string.Join("\n\n", pages);
            var outPath = FileOps.Unique(Path.ChangeExtension(f, "txt"));
            File.WriteAllText(outPath, text);
            outputs.Add(outPath); all.AppendLine(text);
        }
        var joined = all.ToString().Trim();
        Platform.Current.Clipboard.SetText(joined);
        if (joined.Length == 0) return new WorkResult("No text found — it may be a scan", outputs);
        var words = joined.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length;
        return new WorkResult($"{words} words saved & copied", outputs);
    }
}

/// PDF → DOCX/PPTX/XLSX/JPG/PNG/EPUB/TXT/MD (port of PDFConvert.swift).
public static class PdfConvert
{
    public static WorkResult Convert(IReadOnlyList<string> files, PdfConvertFormat format)
    {
        var outputs = new List<string>(); var notes = new HashSet<string>();
        foreach (var f in files)
        {
            if (PdfWorker.IsLocked(f)) throw new WorkException($"“{Path.GetFileName(f)}” is locked — Unlock it first");
            var (output, note) = ConvertOne(f, format);
            outputs.Add(output);
            if (note != null) notes.Add(note);
        }
        var what = outputs.Count == 1 ? $"“{Path.GetFileName(outputs[0])}”" : $"{outputs.Count} files";
        return new WorkResult(string.Join(" · ", new[] { $"Saved {what}" }.Concat(notes.OrderBy(n => n))), outputs);
    }

    static (string, string?) ConvertOne(string path, PdfConvertFormat format)
    {
        var title = Path.GetFileNameWithoutExtension(path);
        var tmp = FileOps.TempDir();
        try
        {
            switch (format)
            {
                case PdfConvertFormat.Png or PdfConvertFormat.Jpg:
                {
                    var folder = FileOps.SiblingFolder(path, "Pages");
                    PdfWorker.RenderPages(path, title, folder, format == PdfConvertFormat.Jpg);
                    return (folder, null);
                }
                case PdfConvertFormat.Txt:
                {
                    var (pages, ocr) = PdfWorker.PageTexts(path);
                    var outPath = FileOps.Sibling(path, "txt");
                    File.WriteAllText(outPath, string.Join("\n\n", pages));
                    return (outPath, ocr ? "read with OCR" : null);
                }
                case PdfConvertFormat.Md or PdfConvertFormat.Docx or PdfConvertFormat.Epub:
                {
                    var (md, ocr) = Markdown(path);
                    var src = Path.Combine(tmp, title + ".md");
                    File.WriteAllText(src, md);
                    var ext = format.ToString().ToLowerInvariant();
                    var outPath = FileOps.Sibling(path, ext);
                    if (format == PdfConvertFormat.Md) File.Copy(src, outPath);
                    else DocWorker.Pandoc(src, format == PdfConvertFormat.Epub ? "epub3" : "docx", outPath,
                                          format == PdfConvertFormat.Epub ? new[] { "--metadata", $"title={title}" } : null);
                    return (outPath, ocr ? "read with OCR" : null);
                }
                case PdfConvertFormat.Pptx:
                {
                    var images = Path.Combine(tmp, "img");
                    Directory.CreateDirectory(images);
                    PdfWorker.RenderPages(path, "p", images, jpeg: false);
                    var md = string.Join("\n\n---\n\n", Directory.GetFiles(images).OrderBy(x => x).Select(x => $"![](img/{Path.GetFileName(x)})"));
                    var src = Path.Combine(tmp, "slides.md");
                    File.WriteAllText(src, md);
                    var outPath = FileOps.Sibling(path, "pptx");
                    DocWorker.Pandoc(src, "pptx", outPath);
                    return (outPath, null);
                }
                default: // Xlsx
                {
                    var sheets = new List<SheetWorker.Sheet>(); var ocrUsed = false;
                    using var doc = PdfPig.PdfDocument.Open(path);
                    var i = 0;
                    foreach (var page in doc.GetPages())
                    {
                        var cells = TextCells(page);
                        if (cells.Count == 0 && Platform.Current.Ocr != null) { cells = OcrCells(path, i, page.Width, page.Height); ocrUsed |= cells.Count > 0; }
                        var rows = TableBuilder.Rows(cells);
                        if (rows.Count > 0) sheets.Add(new SheetWorker.Sheet($"Page {i + 1}", rows));
                        i++;
                    }
                    if (sheets.Count == 0) throw new WorkException("No text or tables found");
                    if (sheets.Count > 30) sheets = new() { new SheetWorker.Sheet("All pages", sheets.SelectMany(s => s.Rows.Append(new List<string>())).ToList()) };
                    var outPath = FileOps.Sibling(path, "xlsx");
                    XlsxWriter.Write(sheets, outPath);
                    return (outPath, ocrUsed ? "read with OCR" : null);
                }
            }
        }
        finally { FileOps.TryDelete(tmp); }
    }

    /// Text with structure: lines → paragraphs; bigger text → headings.
    static (string, bool) Markdown(string path)
    {
        var sb = new StringBuilder(); var ocr = false;
        using var doc = PdfPig.PdfDocument.Open(path);
        var index = 0;
        foreach (var page in doc.GetPages())
        {
            var words = page.GetWords().ToList();
            if (words.Count == 0)
            {
                if (Platform.Current.Ocr != null)
                {
                    var img = PdfWorker.RenderOne(path, index);
                    try { var t = Platform.Current.Ocr.Recognize(img); if (t.Trim().Length > 0) { ocr = true; sb.AppendLine(t).AppendLine(); } }
                    finally { FileOps.TryDelete(img); }
                }
                index++; continue;
            }
            var lines = words.GroupBy(w => Math.Round(w.BoundingBox.Bottom / 3))
                             .OrderByDescending(g => g.Key)
                             .Select(g => (Text: string.Join(" ", g.OrderBy(w => w.BoundingBox.Left).Select(w => w.Text)),
                                           Size: g.Average(w => w.Letters.Average(l => l.PointSize)), Y: g.Average(w => w.BoundingBox.Bottom)))
                             .ToList();
            var body = lines.Select(l => l.Size).OrderBy(s => s).ElementAt(lines.Count / 2);
            double? lastY = null;
            foreach (var l in lines)
            {
                if (lastY != null && lastY - l.Y > body * 1.8) sb.AppendLine();
                if (l.Size > body * 1.3) sb.AppendLine().AppendLine($"## {l.Text}").AppendLine();
                else sb.AppendLine(l.Text);
                lastY = l.Y;
            }
            sb.AppendLine().AppendLine();
            index++;
        }
        return (sb.ToString(), ocr);
    }

    public record Cell(string Text, double MinX, double MaxX, double MidY, double Height);

    /// Words grouped into cells wherever the horizontal gap is much wider than a space.
    static List<Cell> TextCells(PdfPig.Content.Page page)
    {
        var cells = new List<Cell>();
        var words = page.GetWords().ToList();
        foreach (var line in words.GroupBy(w => Math.Round(w.BoundingBox.Bottom / 2)).OrderByDescending(g => g.Key))
        {
            var sorted = line.OrderBy(w => w.BoundingBox.Left).ToList();
            var em = sorted.Average(w => w.BoundingBox.Height);
            Cell? current = null;
            foreach (var w in sorted)
            {
                var b = w.BoundingBox;
                if (current != null && b.Left - current.MaxX < em * 0.9)
                    current = current with { Text = current.Text + " " + w.Text, MaxX = b.Right };
                else
                {
                    if (current != null) cells.Add(current);
                    current = new Cell(w.Text, b.Left, b.Right, (b.Top + b.Bottom) / 2, Math.Max(b.Height, 1));
                }
            }
            if (current != null) cells.Add(current);
        }
        return cells;
    }

    static List<Cell> OcrCells(string path, int pageIndex, double pageW, double pageH)
    {
        var img = PdfWorker.RenderOne(path, pageIndex);
        try
        {
            var mi = new MagickImageInfo(img);
            var sx = pageW / mi.Width; var sy = pageH / mi.Height;
            return Platform.Current.Ocr!.Lines(img)
                .Select(l => new Cell(l.Text, l.X * sx, (l.X + l.W) * sx, pageH - (l.Y + l.H / 2) * sy, l.H * sy)).ToList();
        }
        finally { FileOps.TryDelete(img); }
    }
}

/// Rows by vertical position, columns by clustering where text runs start across the page.
public static class TableBuilder
{
    public static List<List<string>> Rows(List<PdfConvert.Cell> cells)
    {
        if (cells.Count == 0) return new();
        var groups = new List<List<PdfConvert.Cell>>();
        foreach (var c in cells.OrderByDescending(c => c.MidY))
        {
            var first = groups.LastOrDefault()?.First();
            if (first != null && Math.Abs(first.MidY - c.MidY) < Math.Max(first.Height, c.Height) * 0.6) groups[^1].Add(c);
            else groups.Add(new() { c });
        }
        var anchors = new List<double>(); var cluster = new List<double>();
        foreach (var x in cells.Select(c => c.MinX).OrderBy(x => x))
        {
            if (cluster.Count > 0 && x - cluster[^1] > 14) { anchors.Add(cluster.Min()); cluster.Clear(); }
            cluster.Add(x);
        }
        if (cluster.Count > 0) anchors.Add(cluster.Min());

        return groups.Select(g =>
        {
            var row = Enumerable.Repeat("", anchors.Count).ToList();
            foreach (var c in g.OrderBy(c => c.MinX))
            {
                var col = Math.Max(anchors.FindLastIndex(a => a <= c.MinX + 4), 0);
                row[col] = row[col].Length == 0 ? c.Text : row[col] + " " + c.Text;
            }
            while (row.Count > 0 && row[^1].Length == 0) row.RemoveAt(row.Count - 1);
            return row;
        }).Where(r => r.Count > 0).ToList();
    }
}
