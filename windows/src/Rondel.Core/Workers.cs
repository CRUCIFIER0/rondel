namespace Rondel.Core;

/// One entry point for every command (port of Workers.swift). Options are collected by the UI beforehand.
public static class Workers
{
    public static readonly string[] CropChoices = { "Remove black bars", "Square 1:1", "Vertical 9:16", "Landscape 16:9", "Portrait 4:5" };
    public static readonly string[] SpeedChoices = { "0.25×  (slow motion)", "0.5×", "1.5×", "2×", "4×" };
    public static readonly string[] SnapshotChoices = { "Middle frame", "First frame", "Contact sheet (3 × 3)", "A frame every 10 seconds" };
    public static readonly string[] SplitChoices = { "2 equal parts", "3 equal parts", "4 equal parts", "Every 1 minute", "Every 5 minutes", "Every 10 minutes" };
    public static readonly string[] ChannelChoices = { "Mono (mix down)", "Stereo (duplicate mono)", "Swap left and right", "Left channel only", "Right channel only" };

    public static string Progress(Command c, IReadOnlyList<string> files) => c switch
    {
        Command.Pdf { A: PdfAction.Compress } => "Compressing…",
        Command.PdfConvert { F: PdfConvertFormat.Xlsx } => "Finding tables…",
        Command.Video { T: VideoTool.Redact } => "Finding faces in every frame…",
        Command.Audio { T: AudioTool.Bleep } => "Listening for profanity…",
        Command.File { T: FileTool.Summarize } => files.Any(f => FileKinds.Of(f) is FileKind.Audio or FileKind.Video) ? "Transcribing & summarizing…" : "Summarizing…",
        Command.Extract => "Extracting…",
        _ => c.Title + "…",
    };

    public static WorkResult Run(Command c, IReadOnlyList<string> files, ActionOptions o) => c switch
    {
        Command.Pdf p => PdfWorker.Run(p.A, files, (o as ActionOptions.Password)?.Value),
        Command.PdfConvert p => PdfConvert.Convert(files, p.F),
        Command.Convert x => ImageWorker.Convert(files, x.F),
        Command.Image i => ImageWorker.Run(i.T, files),
        Command.Media m => MediaWorker.Convert(files, m.F),
        Command.Video v => MediaWorker.Run(v.T, files, o),
        Command.Audio a => MediaWorker.Run(a.T, files, o),
        Command.Doc d => DocWorker.Convert(files, d.F),
        Command.Slides s => SlideWorker.Convert(files, s.F),
        Command.Sheet s => SheetWorker.Convert(files, s.F),
        Command.Subtitle s => SubtitleWorker.Convert(files, s.F),
        Command.Archive a => ArchiveWorker.Convert(files, a.F),
        Command.Extract => ArchiveWorker.ExtractAll(files),
        Command.File { T: FileTool.Summarize } => Summarizer.Run(files),
        Command.File { T: FileTool.Zip } or Command.Folder { T: FolderTool.Zip } => FileTools.Zip(files),
        Command.File { T: FileTool.Hash } => FileTools.Hash(files),
        Command.File { T: FileTool.Rename } or Command.Folder { T: FolderTool.Rename } =>
            FileTools.Rename(files, (o as ActionOptions.Text)?.Value ?? throw new WorkException("No name given")),
        Command.Folder { T: FolderTool.BatchConvert } =>
            FolderWorker.BatchConvert(files, (o as ActionOptions.Text)?.Value ?? throw new WorkException("Nothing chosen")),
        Command.Folder { T: FolderTool.Flatten } => FolderWorker.Flatten(files[0]),
        _ => throw new WorkException("This action runs from the ring"),
    };
}

public static class ImageFormats
{
    public static ImageFormat? Of(string path) => FileKinds.Ext(path) switch
    {
        "png" => ImageFormat.Png, "jpg" or "jpeg" => ImageFormat.Jpeg, "webp" => ImageFormat.Webp, "heic" or "heif" => ImageFormat.Heic,
        "avif" => ImageFormat.Avif, "tif" or "tiff" => ImageFormat.Tiff, "bmp" => ImageFormat.Bmp, "pdf" => ImageFormat.Pdf, _ => null,
    };
    public static bool IsLossy(this ImageFormat f) => f is ImageFormat.Jpeg or ImageFormat.Webp or ImageFormat.Heic or ImageFormat.Avif;
    public static bool SupportsAlpha(this ImageFormat f) => f is not (ImageFormat.Jpeg or ImageFormat.Bmp);
}

public static class MediaFormats
{
    public static readonly MediaFormat[] VideoMenu = { MediaFormat.Mp4, MediaFormat.Mkv, MediaFormat.Webm, MediaFormat.Avi, MediaFormat.Wmv, MediaFormat.Mov, MediaFormat.Gif, MediaFormat.Mp3 };
    public static readonly MediaFormat[] AudioMenu = { MediaFormat.M4a, MediaFormat.Mp3, MediaFormat.Wav, MediaFormat.Flac, MediaFormat.Ogg, MediaFormat.Opus, MediaFormat.Aiff, MediaFormat.Wma };

    public static MediaFormat? Of(string path) => FromExt(FileKinds.Ext(path));
    public static MediaFormat? FromExt(string ext) => ext switch
    {
        "mp4" or "m4v" => MediaFormat.Mp4, "aif" or "aifc" or "aiff" => MediaFormat.Aiff, "aac" or "m4a" or "alac" or "caf" => MediaFormat.M4a,
        "oga" or "ogg" => MediaFormat.Ogg, _ => Enum.TryParse<MediaFormat>(ext, true, out var f) ? f : null,
    };
    public static bool IsAudio(this MediaFormat f) => f is MediaFormat.Mp3 or MediaFormat.M4a or MediaFormat.Wav or MediaFormat.Flac
        or MediaFormat.Ogg or MediaFormat.Opus or MediaFormat.Aiff or MediaFormat.Wma;
    public static string Ext(this MediaFormat f) => f.ToString().ToLowerInvariant();
}

public static class DocFormats
{
    public static readonly DocFormat[] DocumentMenu = { DocFormat.Pdf, DocFormat.Docx, DocFormat.Txt, DocFormat.Md, DocFormat.Html, DocFormat.Epub, DocFormat.Png, DocFormat.Jpg };
    public static readonly DocFormat[] EpubMenu = { DocFormat.Pdf, DocFormat.Docx, DocFormat.Txt, DocFormat.Md, DocFormat.Html };
    public static DocFormat? Of(string path) => FileKinds.Ext(path) switch
    {
        "markdown" or "md" => DocFormat.Md, "htm" or "html" => DocFormat.Html, "text" or "txt" => DocFormat.Txt,
        "docx" => DocFormat.Docx, "pdf" => DocFormat.Pdf, "epub" => DocFormat.Epub, _ => null,
    };
}

/// Which command converts a file of a given kind to a target extension (folder batch convert, scripting).
public static class FormatResolver
{
    public static Command? CommandFor(FileKind kind, string target)
    {
        var t = target.ToLowerInvariant();
        switch (kind)
        {
            case FileKind.Image:
                var img = t == "jpg" ? ImageFormat.Jpeg : Enum.TryParse<ImageFormat>(t, true, out var f1) ? f1 : (ImageFormat?)null;
                if (img != null) return new Command.Convert(img.Value);
                break;
            case FileKind.Pdf:
                if (Enum.TryParse<PdfConvertFormat>(t == "jpeg" ? "jpg" : t, true, out var f2)) return new Command.PdfConvert(f2);
                break;
            case FileKind.Video or FileKind.Audio:
                if (MediaFormats.FromExt(t) is { } m) return new Command.Media(m);
                break;
            case FileKind.Document or FileKind.Epub:
                if (Enum.TryParse<DocFormat>(t == "jpeg" ? "jpg" : t, true, out var f3)) return new Command.Doc(f3);
                break;
            case FileKind.Spreadsheet:
                if (Enum.TryParse<SheetFormat>(t, true, out var f4)) return new Command.Sheet(f4);
                break;
            case FileKind.Presentation:
                if (Enum.TryParse<SlideFormat>(t, true, out var f5)) return new Command.Slides(f5);
                break;
            case FileKind.Subtitle:
                if (Enum.TryParse<SubtitleFormat>(t, true, out var f6)) return new Command.Subtitle(f6);
                break;
            case FileKind.Archive:
                if (Enum.TryParse<ArchiveFormat>(t is "tgz" or "gz" ? "gzip" : t, true, out var f7)) return new Command.Archive(f7);
                break;
        }
        return t == "zip" ? new Command.File(FileTool.Zip) : null;
    }

    public static bool IsAlready(string path, string target)
    {
        var e = FileKinds.Ext(path);
        return e == target || (e == "jpeg" && target == "jpg") || (e == "jpg" && target == "jpeg");
    }
}
