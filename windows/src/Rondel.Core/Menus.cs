namespace Rondel.Core;

public enum FileKind { Pdf, Image, Video, Audio, Document, Epub, Presentation, Spreadsheet, Subtitle, Archive, Folder, Other }

public static class FileKinds
{
    static readonly Dictionary<FileKind, HashSet<string>> Table = new()
    {
        [FileKind.Video] = new() { "mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "flv", "mpg", "mpeg", "3gp", "ts", "mts", "m2ts", "ogv" },
        [FileKind.Audio] = new() { "mp3", "m4a", "aac", "wav", "aif", "aiff", "aifc", "flac", "ogg", "oga", "opus", "wma", "caf", "amr" },
        [FileKind.Document] = new() { "doc", "docx", "rtf", "odt", "txt", "text", "md", "markdown", "html", "htm" },
        [FileKind.Epub] = new() { "epub" },
        [FileKind.Presentation] = new() { "pptx", "ppt", "key", "odp" },
        [FileKind.Spreadsheet] = new() { "xlsx", "xlsm", "xls", "ods", "csv", "tsv" },
        [FileKind.Subtitle] = new() { "srt", "vtt" },
        [FileKind.Archive] = new() { "zip", "tar", "tgz", "gz", "tbz", "tbz2", "bz2", "txz", "xz", "7z", "rar" },
        [FileKind.Image] = new() { "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "tif", "tiff", "bmp", "ico", "jxl", "psd" },
    };

    public static FileKind Of(string path)
    {
        if (Directory.Exists(path)) return FileKind.Folder;
        var ext = Ext(path);
        if (ext == "pdf") return FileKind.Pdf;
        foreach (var (k, set) in Table) if (set.Contains(ext)) return k;
        return FileKind.Other;
    }

    public static string Ext(string path) => Path.GetExtension(path).TrimStart('.').ToLowerInvariant();

    public static bool Summarizable(this FileKind k) =>
        k is FileKind.Pdf or FileKind.Document or FileKind.Epub or FileKind.Subtitle or FileKind.Audio or FileKind.Video;

    static string Plural(FileKind k) => k switch
    {
        FileKind.Pdf => "PDFs", FileKind.Image => "photos", FileKind.Video => "videos", FileKind.Audio => "audio files",
        FileKind.Document => "documents", FileKind.Epub => "books", FileKind.Presentation => "presentations",
        FileKind.Spreadsheet => "spreadsheets", FileKind.Subtitle => "subtitle files", FileKind.Archive => "archives",
        FileKind.Folder => "folders", _ => "files",
    };
    static string Singular(FileKind k) => k switch
    {
        FileKind.Pdf => "PDF", FileKind.Image => "photo", FileKind.Video => "video", FileKind.Audio => "audio file",
        FileKind.Document => "document", FileKind.Epub => "book", FileKind.Presentation => "presentation",
        FileKind.Spreadsheet => "spreadsheet", FileKind.Subtitle => "subtitle file", FileKind.Archive => "archive",
        FileKind.Folder => "folder", _ => "file",
    };

    public static string Noun(IEnumerable<string> files, int count)
    {
        var kinds = files.Select(Of).Distinct().ToList();
        var k = kinds.Count == 1 ? kinds[0] : FileKind.Other;
        return count == 1 ? Singular(k) : Plural(k);
    }
    public static string Noun(FileKind k, int count) => count == 1 ? Singular(k) : Plural(k);
}

/// One slice of the ring. `Glyph` null → the caption is drawn large (format names like "PNG").
public record MenuItem(int Id, string Title, string Caption, string? Glyph, Command Command, bool Enabled = true, string DisabledHint = "")
{
    public string Tint => Command.Tint;
}

public record Menu(IReadOnlyList<MenuItem> Items, string HubTitle, string HubGlyph, IReadOnlyList<string> Files);

public static class Menus
{
    static Menu Make(IEnumerable<MenuItem> items, string glyph, IReadOnlyList<string> files, string noun)
    {
        var list = items.Select((it, i) => it with { Id = i }).ToList();
        var hub = files.Count == 1 ? Path.GetFileNameWithoutExtension(files[0].TrimEnd('\\', '/')) : $"{files.Count} {noun}";
        return new Menu(list, hub, glyph, files);
    }

    static MenuItem Format(string label, Command c, string? unavailable = null) =>
        new(0, $"Convert to {label}", label, null, c, unavailable == null, unavailable ?? "");

    static string? Already<T>(IReadOnlyList<string> files, T format, Func<string, T?> of, string label) =>
        files.All(f => Equals(of(f), format)) ? $"Already {label}" : null;

    /// Shift converts, Ctrl shows that type's tools, Alt shows the any-file ring (folder ring for folders).
    public static Menu? For(IReadOnlyList<string> paths, Trigger trigger)
    {
        if (paths.Count == 0) return null;
        if (paths.All(p => FileKinds.Of(p) == FileKind.Folder)) return FolderMenu(paths);
        if (trigger == Trigger.Alt) return FileMenu(paths);

        var groups = paths.GroupBy(FileKinds.Of).Where(g => g.Key is not FileKind.Other and not FileKind.Folder)
                          .OrderByDescending(g => g.Count()).ToList();
        if (groups.Count == 0) return FileMenu(paths);
        var kind = groups[0].Key;
        var files = groups[0].ToList();
        var shift = trigger == Trigger.Shift;
        if (!shift && kind is FileKind.Document or FileKind.Epub or FileKind.Presentation or FileKind.Spreadsheet or FileKind.Subtitle)
            return FileMenu(files);

        return kind switch
        {
            FileKind.Pdf => shift ? PdfConvertMenu(files) : PdfMenu(files),
            FileKind.Image => shift ? ImageConvertMenu(files) : ImageToolsMenu(files),
            FileKind.Video => shift ? MediaMenu(files, MediaFormats.VideoMenu, "videos", "") : VideoToolsMenu(files),
            FileKind.Audio => shift ? MediaMenu(files, MediaFormats.AudioMenu, "audio files", "") : AudioToolsMenu(files),
            FileKind.Document => DocMenu(files, DocFormats.DocumentMenu, "documents", ""),
            FileKind.Epub => DocMenu(files, DocFormats.EpubMenu, "books", ""),
            FileKind.Presentation => SlidesMenu(files),
            FileKind.Spreadsheet => SheetMenu(files),
            FileKind.Subtitle => SubtitleMenu(files),
            FileKind.Archive => shift ? ArchiveMenu(files) : ExtractMenu(files),
            _ => FileMenu(files),
        };
    }

    public static Menu PdfConvertMenu(IReadOnlyList<string> files) =>
        Make(Enum.GetValues<PdfConvertFormat>().Select(f => Format(f.ToString().ToUpperInvariant(), new Command.PdfConvert(f),
            f is PdfConvertFormat.Pptx or PdfConvertFormat.Epub or PdfConvertFormat.Md && !ExternalTool.Pandoc.IsAvailable ? ExternalTool.Pandoc.InstallHint : null)),
            "", files, "PDFs");

    public static Menu PdfMenu(IReadOnlyList<string> files) =>
        Make(Labels.PdfToolsRing.Select(a => new MenuItem(0, Labels.Title(a), Labels.Caption(a), Labels.Glyph(a), new Command.Pdf(a),
            a != PdfAction.Merge || files.Count >= 2, a == PdfAction.Merge ? "Select 2+ PDFs" : "")), "", files, "PDFs");

    public static Menu ImageConvertMenu(IReadOnlyList<string> files) =>
        Make(Enum.GetValues<ImageFormat>().Select(f => Format(Labels.Label(f), new Command.Convert(f),
            Already(files, f, p => ImageFormats.Of(p), Labels.Label(f))
            ?? (f == ImageFormat.Heic && Platform.Current.Heic == null ? "Needs HEIF Image Extensions" : null))), "", files, "images");

    public static Menu ImageToolsMenu(IReadOnlyList<string> files) =>
        Make(Enum.GetValues<ImageTool>().Select(t => new MenuItem(0, Labels.Title(t), Labels.Caption(t), Labels.Glyph(t), new Command.Image(t),
            Platform.Current.Supports(t), Platform.Current.Supports(t) ? "" : "Not available on this PC")), "", files, "images");

    public static Menu MediaMenu(IReadOnlyList<string> files, MediaFormat[] formats, string noun, string glyph)
    {
        var ff = ExternalTool.Ffmpeg.IsAvailable ? null : ExternalTool.Ffmpeg.InstallHint;
        return Make(formats.Select(f => Format(f.ToString().ToUpperInvariant(), new Command.Media(f),
            ff ?? Already(files, (MediaFormat?)f, p => MediaFormats.Of(p), f.ToString().ToUpperInvariant()))), glyph, files, noun);
    }

    public static Menu VideoToolsMenu(IReadOnlyList<string> files)
    {
        var ff = ExternalTool.Ffmpeg.IsAvailable ? null : ExternalTool.Ffmpeg.InstallHint;
        return Make(Enum.GetValues<VideoTool>().Select(t => new MenuItem(0, Labels.Title(t), Labels.Caption(t), Labels.Glyph(t),
            new Command.Video(t), ff == null, ff ?? "")), "", files, "videos");
    }

    public static Menu AudioToolsMenu(IReadOnlyList<string> files)
    {
        var ff = ExternalTool.Ffmpeg.IsAvailable ? null : ExternalTool.Ffmpeg.InstallHint;
        return Make(Enum.GetValues<AudioTool>().Select(t => new MenuItem(0, Labels.Title(t), t.ToString().ToUpperInvariant(), Labels.Glyph(t),
            new Command.Audio(t), ff == null && (t != AudioTool.Bleep || Platform.Current.Speech != null), ff ?? "Needs the speech model")),
            "", files, "audio files");
    }

    public static Menu DocMenu(IReadOnlyList<string> files, DocFormat[] formats, string noun, string glyph)
    {
        var pandoc = ExternalTool.Pandoc.IsAvailable ? null : ExternalTool.Pandoc.InstallHint;
        return Make(formats.Select(f => Format(f.ToString().ToUpperInvariant(), new Command.Doc(f),
            pandoc ?? Already(files, (DocFormat?)f, p => DocFormats.Of(p), f.ToString().ToUpperInvariant()))), glyph, files, noun);
    }

    public static Menu SlidesMenu(IReadOnlyList<string> files) =>
        Make(Enum.GetValues<SlideFormat>().Select(f => Format(f.ToString().ToUpperInvariant(), new Command.Slides(f),
            Platform.Current.Office?.CanExportSlides == true ? null : "Needs PowerPoint or LibreOffice")), "", files, "presentations");

    public static Menu SheetMenu(IReadOnlyList<string> files) =>
        Make(Enum.GetValues<SheetFormat>().Select(f => Format(f.ToString().ToUpperInvariant(), new Command.Sheet(f),
            Already(files, f.ToString().ToLowerInvariant(), FileKinds.Ext, f.ToString().ToUpperInvariant()))), "", files, "spreadsheets");

    public static Menu SubtitleMenu(IReadOnlyList<string> files) =>
        Make(Enum.GetValues<SubtitleFormat>().Select(f => Format(f.ToString().ToUpperInvariant(), new Command.Subtitle(f),
            Already(files, f.ToString().ToLowerInvariant(), FileKinds.Ext, f.ToString().ToUpperInvariant()))), "", files, "subtitle files");

    public static Menu ArchiveMenu(IReadOnlyList<string> files) =>
        Make(Enum.GetValues<ArchiveFormat>().Select(f => Format(f.ToString().ToUpperInvariant(), new Command.Archive(f),
            Already(files, (ArchiveFormat?)f, ArchiveWorker.FormatOf, f.ToString().ToUpperInvariant()))), "", files, "archives");

    public static Menu ExtractMenu(IReadOnlyList<string> files) =>
        Make(new[] { new MenuItem(0, "Extract Archive", "EXTRACT", "", new Command.Extract()) }, "", files, "archives");

    public static Menu FileMenu(IReadOnlyList<string> files)
    {
        var canSummarize = files.All(f => FileKinds.Of(f).Summarizable());
        var tools = Enum.GetValues<FileTool>().Where(t => t != FileTool.Summarize || canSummarize);
        return Make(tools.Select(t =>
        {
            var item = new MenuItem(0, Labels.Title(t), Labels.Caption(t), Labels.Glyph(t), new Command.File(t));
            if (t == FileTool.Hash && files.Any(f => FileKinds.Of(f) == FileKind.Folder)) item = item with { Enabled = false, DisabledHint = "Can't hash folders" };
            return item;
        }), files.Count > 1 ? "" : "", files, "items");
    }

    public static Menu FolderMenu(IReadOnlyList<string> folders) =>
        Make(Enum.GetValues<FolderTool>().Select(t => new MenuItem(0, Labels.Title(t), Labels.Caption(t), Labels.Glyph(t), new Command.Folder(t))),
            "", folders, "folders");
}
