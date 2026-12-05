using System.Globalization;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml;
using QuestPDF.Fluent;
using QuestPDF.Helpers;
using QuestPDF.Infrastructure;
using SharpCompress.Archives;
using SharpCompress.Common;

namespace Rondel.Core;

/// Spreadsheets (port of SheetWorker.swift): reads CSV/TSV/XLSX/ODS natively (XLS via Excel/LibreOffice).
public static class SheetWorker
{
    public record Sheet(string Name, List<List<string>> Rows);

    public static WorkResult Convert(IReadOnlyList<string> files, SheetFormat format)
    {
        var outputs = new List<string>();
        foreach (var f in files)
        {
            if (FileKinds.Ext(f) == format.ToString().ToLowerInvariant()) continue;
            var sheets = Read(f);
            if (!sheets.Any(s => s.Rows.Count > 0)) throw new WorkException($"“{Path.GetFileName(f)}” is empty");
            outputs.AddRange(Write(sheets, f, format));
        }
        var what = outputs.Count == 1 ? $"“{Path.GetFileName(outputs[0])}”" : $"{outputs.Count} files";
        return new WorkResult($"Saved {what}", outputs);
    }

    // MARK: Reading

    public static List<Sheet> Read(string path)
    {
        var name = Path.GetFileNameWithoutExtension(path);
        switch (FileKinds.Ext(path))
        {
            case "csv":
                var csv = ReadText(path);
                return new() { new Sheet(name, ParseDelimited(csv, Sniff(csv))) };
            case "tsv" or "tab":
                return new() { new Sheet(name, ParseDelimited(ReadText(path), '\t')) };
            case "xlsx" or "xlsm": return ReadXlsx(path);
            case "ods": return ReadOds(path);
            case "xls":
                var office = Platform.Current.Office ?? throw new WorkException("Old .xls files need Excel or LibreOffice");
                var tmp = FileOps.TempDir();
                try { var x = Path.Combine(tmp, name + ".xlsx"); office.Convert(path, "xlsx", x); return ReadXlsx(x); }
                finally { FileOps.TryDelete(tmp); }
            default: throw new WorkException($"Can't read .{FileKinds.Ext(path)} spreadsheets");
        }
    }

    static string ReadText(string path)
    {
        var bytes = File.ReadAllBytes(path);
        try { return new UTF8Encoding(false, true).GetString(bytes).TrimStart('﻿'); }
        catch { return Encoding.Latin1.GetString(bytes); }
    }

    static char Sniff(string s)
    {
        var head = s.Length > 4000 ? s[..4000] : s;
        return head.Count(c => c == ';') > head.Count(c => c == ',') ? ';' : ',';
    }

    /// RFC 4180: quoted fields, doubled quotes, newlines inside quotes.
    public static List<List<string>> ParseDelimited(string s, char sep)
    {
        var rows = new List<List<string>>(); var row = new List<string>(); var field = new StringBuilder(); var quoted = false;
        s = s.Replace("\r\n", "\n");
        for (var i = 0; i < s.Length; i++)
        {
            var c = s[i];
            if (quoted)
            {
                if (c == '"') { if (i + 1 < s.Length && s[i + 1] == '"') { field.Append('"'); i++; } else quoted = false; }
                else field.Append(c);
            }
            else if (c == '"') quoted = true;
            else if (c == sep) { row.Add(field.ToString()); field.Clear(); }
            else if (c is '\n' or '\r') { row.Add(field.ToString()); rows.Add(row); row = new(); field.Clear(); }
            else field.Append(c);
        }
        if (field.Length > 0 || row.Count > 0) { row.Add(field.ToString()); rows.Add(row); }
        return rows;
    }

    static List<Sheet> ReadXlsx(string path)
    {
        using var zip = ZipFile.OpenRead(path);
        XmlDocument? Load(string name)
        {
            var e = zip.GetEntry(name);
            if (e == null) return null;
            var d = new XmlDocument(); using var s = e.Open(); d.Load(s); return d;
        }
        var shared = new List<string>();
        if (Load("xl/sharedStrings.xml") is { } sst)
            foreach (XmlNode si in sst.GetElementsByTagName("si")) shared.Add(string.Concat(si.SelectNodes(".//*[local-name()='t']")!.Cast<XmlNode>().Select(n => n.InnerText)));
        var rels = new Dictionary<string, string>();
        if (Load("xl/_rels/workbook.xml.rels") is { } r)
            foreach (XmlElement rel in r.GetElementsByTagName("Relationship")) rels[rel.GetAttribute("Id")] = rel.GetAttribute("Target");
        var sheets = new List<Sheet>();
        var wb = Load("xl/workbook.xml") ?? throw new WorkException("Not a valid XLSX file");
        var i = 0;
        foreach (XmlElement s in wb.GetElementsByTagName("sheet"))
        {
            i++;
            var rid = s.Attributes.Cast<XmlAttribute>().FirstOrDefault(a => a.LocalName == "id")?.Value ?? "";
            var target = rels.TryGetValue(rid, out var t) ? t : $"worksheets/sheet{i}.xml";
            target = target.StartsWith('/') ? target[1..] : "xl/" + target;
            var doc = Load(target);
            if (doc == null) continue;
            var cells = new SortedDictionary<int, SortedDictionary<int, string>>();
            int rowIndex = 0;
            foreach (XmlElement row in doc.GetElementsByTagName("row"))
            {
                rowIndex = int.TryParse(row.GetAttribute("r"), out var rr) ? rr - 1 : rowIndex + 1;
                var col = -1;
                foreach (XmlElement c in row.ChildNodes.OfType<XmlElement>().Where(e => e.LocalName == "c"))
                {
                    var refAttr = c.GetAttribute("r");
                    col = refAttr.Length > 0 ? Column(refAttr) : col + 1;
                    var type = c.GetAttribute("t");
                    var v = c.ChildNodes.OfType<XmlElement>().FirstOrDefault(e => e.LocalName == "v")?.InnerText;
                    var text = type switch
                    {
                        "s" when int.TryParse(v, out var si2) && si2 < shared.Count => shared[si2],
                        "inlineStr" => c.InnerText,
                        "b" => v == "1" ? "TRUE" : "FALSE",
                        _ => v ?? "",
                    };
                    if (text.Length > 0) { if (!cells.ContainsKey(rowIndex)) cells[rowIndex] = new(); cells[rowIndex][col] = text; }
                }
            }
            sheets.Add(new Sheet(s.GetAttribute("name"), Grid(cells)));
        }
        return sheets;
    }

    static List<List<string>> Grid(SortedDictionary<int, SortedDictionary<int, string>> cells)
    {
        if (cells.Count == 0) return new();
        var maxRow = cells.Keys.Max(); var maxCol = cells.Values.SelectMany(d => d.Keys).Max();
        return Enumerable.Range(0, maxRow + 1).Select(r => Enumerable.Range(0, maxCol + 1)
            .Select(c => cells.TryGetValue(r, out var row) && row.TryGetValue(c, out var v) ? v : "").ToList()).ToList();
    }

    static int Column(string reference) => reference.TakeWhile(char.IsLetter).Aggregate(0, (n, ch) => n * 26 + (char.ToUpperInvariant(ch) - 'A' + 1)) - 1;

    static List<Sheet> ReadOds(string path)
    {
        using var zip = ZipFile.OpenRead(path);
        var doc = new XmlDocument();
        using (var s = (zip.GetEntry("content.xml") ?? throw new WorkException("Not a valid ODS file")).Open()) doc.Load(s);
        var sheets = new List<Sheet>();
        foreach (XmlElement table in doc.GetElementsByTagName("table:table"))
        {
            var rows = new List<List<string>>();
            foreach (XmlElement tr in table.GetElementsByTagName("table:table-row"))
            {
                var row = new List<string>();
                foreach (XmlElement cell in tr.ChildNodes.OfType<XmlElement>().Where(e => e.LocalName is "table-cell" or "covered-table-cell"))
                {
                    var repeat = Math.Min(int.TryParse(cell.GetAttribute("table:number-columns-repeated"), out var n) ? n : 1, 1000);
                    var text = string.Join("\n", cell.ChildNodes.OfType<XmlElement>().Where(e => e.LocalName == "p").Select(p => p.InnerText));
                    row.AddRange(Enumerable.Repeat(text, repeat));
                }
                while (row.Count > 0 && row[^1].Length == 0) row.RemoveAt(row.Count - 1);
                var rowRepeat = Math.Min(int.TryParse(tr.GetAttribute("table:number-rows-repeated"), out var rn) ? rn : 1, 10000);
                rows.AddRange(Enumerable.Repeat(row, row.Count == 0 ? Math.Min(rowRepeat, 1) : rowRepeat));
            }
            while (rows.Count > 0 && rows[^1].Count == 0) rows.RemoveAt(rows.Count - 1);
            var width = rows.Count == 0 ? 0 : rows.Max(r => r.Count);
            sheets.Add(new Sheet(table.GetAttribute("table:name"), rows.Select(r => r.Concat(Enumerable.Repeat("", width - r.Count)).ToList()).ToList()));
        }
        return sheets;
    }

    // MARK: Writing

    static List<string> Write(List<Sheet> sheets, string like, SheetFormat format)
    {
        var nonEmpty = sheets.Where(s => s.Rows.Count > 0).ToList();
        switch (format)
        {
            case SheetFormat.Csv or SheetFormat.Tsv:
                var sep = format == SheetFormat.Csv ? "," : "\t";
                var ext = format.ToString().ToLowerInvariant();
                return nonEmpty.Select(sheet =>
                {
                    var o = nonEmpty.Count == 1 ? FileOps.Sibling(like, ext)
                        : FileOps.Unique(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(like))!, $"{Path.GetFileNameWithoutExtension(like)} – {sheet.Name}.{ext}"));
                    File.WriteAllText(o, string.Join("\n", sheet.Rows.Select(r => string.Join(sep, r.Select(v => Escape(v, sep))))) + "\n");
                    return o;
                }).ToList();
            case SheetFormat.Ods:
                var ods = FileOps.Sibling(like, "ods");
                WriteOds(nonEmpty, ods);
                return new() { ods };
            default:
                var pdf = FileOps.Sibling(like, "pdf");
                TablePdf.Render(nonEmpty, pdf);
                return new() { pdf };
        }
    }

    static string Escape(string v, string sep) =>
        v.Contains(sep) || v.Contains('"') || v.Contains('\n') ? "\"" + v.Replace("\"", "\"\"") + "\"" : v;

    static string Xml(string s) => new string(s.Where(c => c >= 0x20 || c is '\t' or '\n').ToArray())
        .Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;");

    static void WriteOds(List<Sheet> sheets, string output)
    {
        var body = new StringBuilder();
        foreach (var sheet in sheets)
        {
            body.Append($"<table:table table:name=\"{Xml(sheet.Name)}\">");
            foreach (var row in sheet.Rows)
            {
                body.Append("<table:table-row>");
                foreach (var cell in row)
                {
                    if (cell.Length == 0) { body.Append("<table:table-cell/>"); continue; }
                    var plain = cell.Replace(",", "");
                    if (double.TryParse(plain, NumberStyles.Float, CultureInfo.InvariantCulture, out var n) && (!cell.StartsWith('0') || cell == "0" || cell.StartsWith("0.")))
                        body.Append($"<table:table-cell office:value-type=\"float\" office:value=\"{n.ToString(CultureInfo.InvariantCulture)}\"><text:p>{Xml(cell)}</text:p></table:table-cell>");
                    else
                        body.Append($"<table:table-cell office:value-type=\"string\"><text:p>{Xml(cell)}</text:p></table:table-cell>");
                }
                body.Append("</table:table-row>");
            }
            body.Append("</table:table>");
        }
        using var fs = File.Create(output);
        using var zip = new ZipArchive(fs, ZipArchiveMode.Create);
        // mimetype must come first, uncompressed.
        using (var w = new StreamWriter(zip.CreateEntry("mimetype", CompressionLevel.NoCompression).Open())) w.Write("application/vnd.oasis.opendocument.spreadsheet");
        using (var w = new StreamWriter(zip.CreateEntry("META-INF/manifest.xml").Open()))
            w.Write("<?xml version=\"1.0\" encoding=\"UTF-8\"?><manifest:manifest xmlns:manifest=\"urn:oasis:names:tc:opendocument:xmlns:manifest:1.0\" manifest:version=\"1.2\"><manifest:file-entry manifest:full-path=\"/\" manifest:media-type=\"application/vnd.oasis.opendocument.spreadsheet\"/><manifest:file-entry manifest:full-path=\"content.xml\" manifest:media-type=\"text/xml\"/></manifest:manifest>");
        using (var w = new StreamWriter(zip.CreateEntry("content.xml").Open()))
            w.Write("<?xml version=\"1.0\" encoding=\"UTF-8\"?><office:document-content xmlns:office=\"urn:oasis:names:tc:opendocument:xmlns:office:1.0\" xmlns:table=\"urn:oasis:names:tc:opendocument:xmlns:table:1.0\" xmlns:text=\"urn:oasis:names:tc:opendocument:xmlns:text:1.0\" office:version=\"1.2\"><office:body><office:spreadsheet>" + body + "</office:spreadsheet></office:body></office:document-content>");
    }
}

/// Paginated grid PDF: header repeated per page, zebra rows, landscape (port of TablePDF).
public static class TablePdf
{
    public static void Render(List<SheetWorker.Sheet> sheets, string output)
    {
        QuestPDF.Settings.License = LicenseType.Community;
        Document.Create(c =>
        {
            foreach (var sheet in sheets)
            {
                var width = sheet.Rows.Max(r => r.Count);
                var rows = sheet.Rows.Select(r => r.Concat(Enumerable.Repeat("", width - r.Count)).ToList()).ToList();
                // Column widths from the longest cell in the first 400 rows (in characters).
                var widths = Enumerable.Range(0, width).Select(c => Math.Clamp(rows.Take(400).Max(r => r[c].Length), 3, 45)).ToList();
                c.Page(page =>
                {
                    page.Size(PageSizes.A4.Landscape());
                    page.Margin(28);
                    page.DefaultTextStyle(t => t.FontSize(7.5f).FontColor(Colors.Black));
                    page.Header().PaddingBottom(6).Text(sheet.Name).FontSize(11).Bold();
                    page.Content().Table(t =>
                    {
                        t.ColumnsDefinition(cd => { foreach (var w in widths) cd.RelativeColumn(w); });
                        t.Header(h => { foreach (var cell in rows[0]) h.Cell().Background(Colors.Grey.Lighten3).Border(0.4f).BorderColor(Colors.Grey.Lighten1).Padding(2).Text(Clean(cell)).Bold(); });
                        for (var r = 1; r < rows.Count; r++)
                        {
                            var bg = r % 2 == 0 ? Colors.Grey.Lighten5 : Colors.White;
                            foreach (var cell in rows[r])
                            {
                                var numeric = double.TryParse(cell.Replace(",", ""), NumberStyles.Float, CultureInfo.InvariantCulture, out _);
                                var box = t.Cell().Background(bg).Border(0.4f).BorderColor(Colors.Grey.Lighten1).Padding(2);
                                (numeric ? box.AlignRight() : box).Text(Clean(cell)).ClampLines(1);
                            }
                        }
                    });
                    page.Footer().AlignRight().Text(x => { x.CurrentPageNumber(); x.Span(" / "); x.TotalPages(); });
                });
            }
        }).GeneratePdf(output);
    }

    static string Clean(string s) => s.Replace('\n', ' ').Replace('\r', ' ').Replace('\t', ' ');
}

/// Minimal XLSX writer (inline strings, numbers as numbers).
public static class XlsxWriter
{
    public static void Write(List<SheetWorker.Sheet> sheets, string output)
    {
        string Xml(string s) => new string(s.Where(c => c >= 0x20 || c is '\t' or '\n').ToArray()).Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;");
        var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var names = sheets.Select(s =>
        {
            var n = new string(s.Name.Where(c => !"[]:*?/\\".Contains(c)).ToArray());
            n = n.Length == 0 ? "Sheet" : n.Length > 31 ? n[..31] : n;
            var u = n; var k = 2;
            while (!used.Add(u)) u = $"{(n.Length > 28 ? n[..28] : n)} {k++}";
            return u;
        }).ToList();

        using var fs = File.Create(output);
        using var zip = new ZipArchive(fs, ZipArchiveMode.Create);
        void Put(string path, string body) { using var w = new StreamWriter(zip.CreateEntry(path).Open()); w.Write(body); }
        var n = sheets.Count;
        Put("[Content_Types].xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
            + string.Concat(Enumerable.Range(1, n).Select(i => $"<Override PartName=\"/xl/worksheets/sheet{i}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>")) + "</Types>");
        Put("_rels/.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>");
        Put("xl/workbook.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets>"
            + string.Concat(names.Select((nm, i) => $"<sheet name=\"{Xml(nm)}\" sheetId=\"{i + 1}\" r:id=\"rId{i + 1}\"/>")) + "</sheets></workbook>");
        Put("xl/_rels/workbook.xml.rels", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + string.Concat(Enumerable.Range(1, n).Select(i => $"<Relationship Id=\"rId{i}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet{i}.xml\"/>")) + "</Relationships>");
        for (var s = 0; s < n; s++)
        {
            var rows = new StringBuilder();
            for (var r = 0; r < sheets[s].Rows.Count; r++)
            {
                rows.Append($"<row r=\"{r + 1}\">");
                for (var c = 0; c < sheets[s].Rows[r].Count; c++)
                {
                    var v = sheets[s].Rows[r][c];
                    if (v.Length == 0) continue;
                    var reference = Col(c) + (r + 1);
                    var num = v.Replace(",", "");
                    if (double.TryParse(num, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) && (num[0] != '0' || num == "0" || num.StartsWith("0.")))
                        rows.Append($"<c r=\"{reference}\"><v>{d.ToString(CultureInfo.InvariantCulture)}</v></c>");
                    else rows.Append($"<c r=\"{reference}\" t=\"inlineStr\"><is><t xml:space=\"preserve\">{Xml(v)}</t></is></c>");
                }
                rows.Append("</row>");
            }
            Put($"xl/worksheets/sheet{s + 1}.xml", "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>" + rows + "</sheetData></worksheet>");
        }
    }

    public static string Col(int index)
    {
        var s = ""; var n = index + 1;
        while (n > 0) { var r = (n - 1) % 26; s = (char)('A' + r) + s; n = (n - 1) / 26; }
        return s;
    }
}

/// Subtitles (port of SubtitleWorker).
public static class SubtitleWorker
{
    public record Cue(double Start, double End, string Text);

    public static WorkResult Convert(IReadOnlyList<string> files, SubtitleFormat format)
    {
        var outputs = new List<string>();
        foreach (var f in files)
        {
            if (FileKinds.Ext(f) == format.ToString().ToLowerInvariant()) continue;
            var cues = Parse(File.ReadAllText(f));
            if (cues.Count == 0) throw new WorkException($"No subtitles found in “{Path.GetFileName(f)}”");
            var o = FileOps.Sibling(f, format.ToString().ToLowerInvariant());
            File.WriteAllText(o, Render(cues, format));
            outputs.Add(o);
        }
        var what = outputs.Count == 1 ? $"“{Path.GetFileName(outputs[0])}”" : $"{outputs.Count} files";
        return new WorkResult($"Saved {what}", outputs);
    }

    public static List<Cue> Parse(string s)
    {
        var cues = new List<Cue>();
        foreach (var block in s.Replace("\r\n", "\n").Split("\n\n"))
        {
            var lines = block.Split('\n');
            var i = Array.FindIndex(lines, l => l.Contains("-->"));
            if (i < 0) continue;
            var parts = lines[i].Split("-->");
            if (parts.Length != 2 || Time(parts[0]) is not { } a || Time(parts[1].Trim().Split(' ')[0]) is not { } b) continue;
            var text = string.Join("\n", lines.Skip(i + 1)).Trim();
            if (text.Length > 0) cues.Add(new Cue(a, b, text));
        }
        return cues;
    }

    static double? Time(string s)
    {
        var parts = s.Trim().Replace(',', '.').Split(':');
        if (parts.Length < 2) return null;
        double total = 0;
        foreach (var p in parts) { if (!double.TryParse(p, NumberStyles.Float, CultureInfo.InvariantCulture, out var v)) return null; total = total * 60 + v; }
        return total;
    }

    static string Stamp(double t, bool comma)
    {
        var ms = (long)Math.Round(t * 1000);
        return $"{ms / 3_600_000:00}:{ms / 60_000 % 60:00}:{ms / 1000 % 60:00}{(comma ? ',' : '.')}{ms % 1000:000}";
    }

    public static string Render(List<Cue> cues, SubtitleFormat f) => f switch
    {
        SubtitleFormat.Srt => string.Join("\n\n", cues.Select((c, i) => $"{i + 1}\n{Stamp(c.Start, true)} --> {Stamp(c.End, true)}\n{c.Text}")) + "\n",
        SubtitleFormat.Vtt => "WEBVTT\n\n" + string.Join("\n\n", cues.Select(c => $"{Stamp(c.Start, false)} --> {Stamp(c.End, false)}\n{c.Text}")) + "\n",
        _ => string.Join("\n", cues.Select(c => Regex.Replace(c.Text, "<[^>]+>", ""))) + "\n",
    };
}

/// Archives (port of ArchiveWorker): extract anything SharpCompress reads; repack as ZIP/TAR/TAR.GZ.
public static class ArchiveWorker
{
    public static ArchiveFormat? FormatOf(string path)
    {
        var n = Path.GetFileName(path).ToLowerInvariant();
        if (n.EndsWith(".zip")) return ArchiveFormat.Zip;
        if (n.EndsWith(".tar")) return ArchiveFormat.Tar;
        if (n.EndsWith(".tar.gz") || n.EndsWith(".tgz")) return ArchiveFormat.Gzip;
        return null;
    }

    public static string BaseName(string path)
    {
        var name = Path.GetFileName(path);
        foreach (var s in new[] { ".tar.gz", ".tar.bz2", ".tar.xz", ".tgz", ".tbz2", ".tbz", ".txz", ".zip", ".tar", ".gz", ".bz2", ".xz", ".7z", ".rar" })
            if (name.EndsWith(s, StringComparison.OrdinalIgnoreCase)) return name[..^s.Length];
        return name;
    }

    static void Unpack(string path, string dir)
    {
        var n = path.ToLowerInvariant();
        if (n.EndsWith(".zip")) { ZipFile.ExtractToDirectory(path, dir, overwriteFiles: true); return; }
        if (n.EndsWith(".tar")) { System.Formats.Tar.TarFile.ExtractToDirectory(path, dir, overwriteFiles: true); return; }
        if (n.EndsWith(".tar.gz") || n.EndsWith(".tgz"))
        {
            using var gz = new GZipStream(File.OpenRead(path), CompressionMode.Decompress);
            System.Formats.Tar.TarFile.ExtractToDirectory(gz, dir, overwriteFiles: true);
            return;
        }
        if (n.EndsWith(".gz"))
        {
            // A gzip not named .tar.gz may still hold a tarball; otherwise it's one compressed file.
            var tmp = Path.Combine(dir, BaseName(path));
            using (var input = new GZipStream(File.OpenRead(path), CompressionMode.Decompress))
            using (var output = File.Create(tmp)) input.CopyTo(output);
            var isTar = false;
            try { using var probe = File.OpenRead(tmp); using var reader = new System.Formats.Tar.TarReader(probe); isTar = reader.GetNextEntry() != null; } catch { }
            if (isTar) { System.Formats.Tar.TarFile.ExtractToDirectory(tmp, dir, true); File.Delete(tmp); }
            return;
        }
        using var stream = File.OpenRead(path);
        using var r = SharpCompress.Readers.ReaderFactory.OpenReader(stream);
        SharpCompress.Readers.IReaderExtensions.WriteAllToDirectory(r, dir, new ExtractionOptions { ExtractFullPath = true, Overwrite = true });
    }

    static List<string> Contents(string dir) =>
        Directory.EnumerateFileSystemEntries(dir).Where(p => Path.GetFileName(p) is not ("__MACOSX" or ".DS_Store")).ToList();

    public static WorkResult ExtractAll(IReadOnlyList<string> files)
    {
        var outputs = new List<string>();
        foreach (var f in files)
        {
            var tmp = FileOps.TempDir();
            try
            {
                Unpack(f, tmp);
                var items = Contents(tmp);
                if (items.Count == 0) throw new WorkException($"“{Path.GetFileName(f)}” is empty");
                var dir = Path.GetDirectoryName(Path.GetFullPath(f))!;
                string target;
                if (items.Count == 1)
                {
                    target = FileOps.Unique(Path.Combine(dir, Path.GetFileName(items[0])));
                    if (Directory.Exists(items[0])) Directory.Move(items[0], target); else File.Move(items[0], target);
                }
                else
                {
                    target = FileOps.Unique(Path.Combine(dir, BaseName(f)));
                    Directory.CreateDirectory(target);
                    foreach (var i in items)
                    {
                        var dest = Path.Combine(target, Path.GetFileName(i));
                        if (Directory.Exists(i)) Directory.Move(i, dest); else File.Move(i, dest);
                    }
                }
                outputs.Add(target);
            }
            finally { FileOps.TryDelete(tmp); }
        }
        var what = files.Count == 1 ? $"“{Path.GetFileName(files[0])}”" : $"{files.Count} archives";
        return new WorkResult($"Extracted {what}", outputs);
    }

    public static WorkResult Convert(IReadOnlyList<string> files, ArchiveFormat format)
    {
        var outputs = new List<string>();
        foreach (var f in files)
        {
            if (FormatOf(f) == format) continue;
            var tmp = FileOps.TempDir();
            try
            {
                Unpack(f, tmp);
                if (Contents(tmp).Count == 0) throw new WorkException($"“{Path.GetFileName(f)}” is empty");
                var ext = format switch { ArchiveFormat.Zip => "zip", ArchiveFormat.Tar => "tar", _ => "tar.gz" };
                var output = FileOps.Unique(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(f))!, $"{BaseName(f)}.{ext}"));
                Pack(tmp, output, format);
                outputs.Add(output);
            }
            finally { FileOps.TryDelete(tmp); }
        }
        var what = outputs.Count == 1 ? $"“{Path.GetFileName(outputs[0])}”" : $"{outputs.Count} archives";
        return new WorkResult($"Saved {what}", outputs);
    }

    /// Packs everything inside `dir` (entries relative to it).
    public static void Pack(string dir, string output, ArchiveFormat format)
    {
        if (format == ArchiveFormat.Zip) { ZipFile.CreateFromDirectory(dir, output, CompressionLevel.Optimal, includeBaseDirectory: false); return; }
        using var fs = File.Create(output);
        using Stream target = format == ArchiveFormat.Gzip ? new GZipStream(fs, CompressionLevel.Optimal) : fs;
        System.Formats.Tar.TarFile.CreateFromDirectory(dir, target, includeBaseDirectory: false);
    }
}
