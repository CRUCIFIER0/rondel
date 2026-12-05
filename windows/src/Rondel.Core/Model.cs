namespace Rondel.Core;

// Port of Orbit.swift / *Action enums. Same commands, CLI names and ring layouts as the Mac app.
// Windows mapping: ⇧ Shift = convert, Ctrl = tools for that type (⌘ on Mac), Alt = any file (⌥ on Mac).

public enum Trigger { Shift, Ctrl, Alt }

public enum PdfAction { Compress, Merge, Split, Rotate, Images, Text, Protect, Unlock, Metadata, Organize }
public enum PdfConvertFormat { Docx, Pptx, Xlsx, Jpg, Png, Epub, Txt, Md }
public enum ImageFormat { Png, Jpeg, Webp, Heic, Avif, Tiff, Bmp, Pdf }
public enum ImageTool { Compress, Resize, RemoveBackground, Rotate, Grayscale, BlurFaces, CopyText, StripMetadata }
public enum MediaFormat { Mp4, Mov, Mkv, Webm, Avi, Wmv, Gif, Mp3, M4a, Wav, Flac, Ogg, Opus, Aiff, Wma }
public enum VideoTool { Compress, Metadata, Mute, Trim, Crop, Speed, Snapshot, Split, Redact }
public enum AudioTool { Compress, Metadata, Normalize, Visualize, Trim, Channels, Bleep }
public enum DocFormat { Pdf, Docx, Txt, Md, Html, Epub, Png, Jpg }
public enum SlideFormat { Pdf, Jpg, Png }
public enum SheetFormat { Ods, Csv, Tsv, Pdf }
public enum SubtitleFormat { Srt, Vtt, Txt }
public enum ArchiveFormat { Zip, Tar, Gzip }
public enum FileTool { Summarize, Zip, CopyPath, Rename, Share, Hash, Preview, Reveal }
public enum FolderTool { Zip, BatchConvert, Flatten, LargestFiles, CopyPath, Rename }

/// What a ring slice does.
public abstract record Command
{
    public sealed record Pdf(PdfAction A) : Command;
    public sealed record PdfConvert(PdfConvertFormat F) : Command;
    public sealed record Convert(ImageFormat F) : Command;
    public sealed record Image(ImageTool T) : Command;
    public sealed record Media(MediaFormat F) : Command;
    public sealed record Video(VideoTool T) : Command;
    public sealed record Audio(AudioTool T) : Command;
    public sealed record Doc(DocFormat F) : Command;
    public sealed record Slides(SlideFormat F) : Command;
    public sealed record Sheet(SheetFormat F) : Command;
    public sealed record Subtitle(SubtitleFormat F) : Command;
    public sealed record Archive(ArchiveFormat F) : Command;
    public sealed record Extract : Command;
    public sealed record File(FileTool T) : Command;
    public sealed record Folder(FolderTool T) : Command;

    public const string Accent = "#FF4D29";

    static string Low<T>(T e) where T : Enum => e.ToString().ToLowerInvariant();
    static string Camel<T>(T e) where T : Enum { var s = e.ToString(); return char.ToLowerInvariant(s[0]) + s[1..]; }

    /// Same names as the Mac app's `--cli` mode, so the test suite drives both.
    public string CliName => this switch
    {
        Pdf p => Camel(p.A),
        PdfConvert p => $"pdf-{Low(p.F)}",
        Convert c => $"to-{Low(c.F)}",
        Image i => $"img-{Camel(i.T)}",
        Media m => $"media-{Low(m.F)}",
        Video v => $"video-{Camel(v.T)}",
        Audio a => $"audio-{Camel(a.T)}",
        Doc d => $"doc-{Low(d.F)}",
        Slides s => $"slides-{Low(s.F)}",
        Sheet s => $"sheet-{Low(s.F)}",
        Subtitle s => $"sub-{Low(s.F)}",
        Archive a => $"archive-{Low(a.F)}",
        Extract => "extract",
        File f => $"file-{(f.T == FileTool.Share ? "airdrop" : f.T == FileTool.Preview ? "quickLook" : Camel(f.T))}",
        Folder f => $"folder-{Camel(f.T)}",
        _ => "?",
    };

    public string Title => this switch
    {
        Pdf p => Labels.Title(p.A),
        PdfConvert p => $"PDF to {p.F.ToString().ToUpperInvariant()}",
        Convert c => $"Convert to {Labels.Label(c.F)}",
        Image i => Labels.Title(i.T),
        Media m => $"Convert to {m.F.ToString().ToUpperInvariant()}",
        Video v => $"Video: {Labels.Title(v.T)}",
        Audio a => $"Audio: {Labels.Title(a.T)}",
        Doc d => $"Convert to {d.F.ToString().ToUpperInvariant()}",
        Slides s => $"Slides to {s.F.ToString().ToUpperInvariant()}",
        Sheet s => $"Convert to {s.F.ToString().ToUpperInvariant()}",
        Subtitle s => $"Convert to {s.F.ToString().ToUpperInvariant()}",
        Archive a => $"Repack as {a.F.ToString().ToUpperInvariant()}",
        Extract => "Extract Archive",
        File f => Labels.Title(f.T),
        Folder f => Labels.Title(f.T),
        _ => "",
    };

    public string BatchVerb => this switch
    {
        PdfConvert or Convert or Media or Doc or Slides or Sheet or Subtitle or Archive => "Converted",
        Pdf { A: PdfAction.Compress } or Image { T: ImageTool.Compress } or Video { T: VideoTool.Compress } or Audio { T: AudioTool.Compress } => "Compressed",
        Pdf { A: PdfAction.Metadata } or Image { T: ImageTool.StripMetadata } or Video { T: VideoTool.Metadata } or Audio { T: AudioTool.Metadata } => "Cleaned",
        Pdf { A: PdfAction.Rotate } or Image { T: ImageTool.Rotate } => "Rotated",
        Image { T: ImageTool.Resize } => "Resized",
        Image { T: ImageTool.RemoveBackground } => "Cut out",
        Extract => "Extracted",
        File { T: FileTool.Summarize } => "Summarized",
        _ => "Processed",
    };

    public bool ReportsSavings => this is Pdf { A: PdfAction.Compress } or Image { T: ImageTool.Compress }
        or Video { T: VideoTool.Compress } or Audio { T: AudioTool.Compress } or Convert or Media;

    /// One output from many inputs.
    public bool CombinesFiles => this is Pdf { A: PdfAction.Merge } or Convert { F: ImageFormat.Pdf } or File { T: FileTool.Zip }
        or File { T: FileTool.Hash } or File { T: FileTool.Rename } or Folder { T: FolderTool.Zip } or Folder { T: FolderTool.Rename }
        or Folder { T: FolderTool.BatchConvert };

    public string Tint => this switch
    {
        Pdf p => Labels.Tint(p.A),
        Image i => Labels.Tint(i.T),
        _ => Accent,
    };

    public static IEnumerable<Command> All()
    {
        foreach (var x in Enum.GetValues<PdfAction>()) yield return new Pdf(x);
        foreach (var x in Enum.GetValues<PdfConvertFormat>()) yield return new PdfConvert(x);
        foreach (var x in Enum.GetValues<ImageFormat>()) yield return new Convert(x);
        foreach (var x in Enum.GetValues<ImageTool>()) yield return new Image(x);
        foreach (var x in Enum.GetValues<MediaFormat>()) yield return new Media(x);
        foreach (var x in Enum.GetValues<VideoTool>()) yield return new Video(x);
        foreach (var x in Enum.GetValues<AudioTool>()) yield return new Audio(x);
        foreach (var x in Enum.GetValues<DocFormat>()) yield return new Doc(x);
        foreach (var x in Enum.GetValues<SlideFormat>()) yield return new Slides(x);
        foreach (var x in Enum.GetValues<SheetFormat>()) yield return new Sheet(x);
        foreach (var x in Enum.GetValues<SubtitleFormat>()) yield return new Subtitle(x);
        foreach (var x in Enum.GetValues<ArchiveFormat>()) yield return new Archive(x);
        yield return new Extract();
        foreach (var x in Enum.GetValues<FileTool>()) yield return new File(x);
        foreach (var x in Enum.GetValues<FolderTool>()) yield return new Folder(x);
    }
}

/// Human labels, short captions, icon glyphs (Segoe Fluent Icons) and tints.
public static class Labels
{
    public static string Label(ImageFormat f) => f switch { ImageFormat.Jpeg => "JPG", _ => f.ToString().ToUpperInvariant() };
    public static string Ext(ImageFormat f) => f switch { ImageFormat.Jpeg => "jpg", _ => f.ToString().ToLowerInvariant() };

    public static string Title(PdfAction a) => a switch
    {
        PdfAction.Split => "Split Pages", PdfAction.Rotate => "Rotate 90°", PdfAction.Images => "To Images",
        PdfAction.Text => "Extract Text", PdfAction.Metadata => "Strip Metadata", PdfAction.Organize => "Organize Pages",
        _ => a.ToString(),
    };
    public static string Caption(PdfAction a) => a switch { PdfAction.Images => "TO IMAGES", _ => a.ToString().ToUpperInvariant() };
    public static string Glyph(PdfAction a) => a switch
    {
        PdfAction.Compress => "", PdfAction.Merge => "", PdfAction.Split => "", PdfAction.Rotate => "",
        PdfAction.Images => "", PdfAction.Text => "", PdfAction.Protect => "", PdfAction.Unlock => "",
        PdfAction.Metadata => "", _ => "",
    };
    public static string Tint(PdfAction a) => a switch
    {
        PdfAction.Compress => "#FF8A00", PdfAction.Merge => "#FF2D78", PdfAction.Split => "#AF52DE", PdfAction.Rotate => "#0A84FF",
        PdfAction.Images => "#30B0C7", PdfAction.Text => "#34C759", PdfAction.Protect => "#FF3B30", PdfAction.Unlock => "#FFCC00",
        PdfAction.Metadata => "#FF2D78", _ => "#5856D6",
    };
    /// ⌘/Ctrl ring order: Compress at 12, Metadata at 3, Split at 6, Organize at 9.
    public static readonly PdfAction[] PdfToolsRing =
        { PdfAction.Compress, PdfAction.Merge, PdfAction.Metadata, PdfAction.Rotate, PdfAction.Split, PdfAction.Protect, PdfAction.Organize, PdfAction.Unlock };

    public static string Title(ImageTool t) => t switch
    {
        ImageTool.Resize => "Resize to 50%", ImageTool.RemoveBackground => "Remove Background", ImageTool.Rotate => "Rotate 90°",
        ImageTool.Grayscale => "Black & White", ImageTool.BlurFaces => "Blur Faces", ImageTool.CopyText => "Copy Text (OCR)",
        ImageTool.StripMetadata => "Strip Metadata", _ => t.ToString(),
    };
    public static string Caption(ImageTool t) => t switch
    {
        ImageTool.Resize => "RESIZE ½", ImageTool.RemoveBackground => "REMOVE BG", ImageTool.Grayscale => "B & W",
        ImageTool.BlurFaces => "BLUR FACES", ImageTool.CopyText => "COPY TEXT", ImageTool.StripMetadata => "METADATA",
        _ => t.ToString().ToUpperInvariant(),
    };
    public static string Glyph(ImageTool t) => t switch
    {
        ImageTool.Compress => "", ImageTool.Resize => "", ImageTool.RemoveBackground => "", ImageTool.Rotate => "",
        ImageTool.Grayscale => "", ImageTool.BlurFaces => "", ImageTool.CopyText => "", _ => "",
    };
    public static string Tint(ImageTool t) => t switch
    {
        ImageTool.Resize => "#0A84FF", ImageTool.RemoveBackground => "#AF52DE", ImageTool.Rotate => "#30B0C7", ImageTool.Grayscale => "#8E8E93",
        ImageTool.BlurFaces => "#5856D6", ImageTool.CopyText => "#34C759", ImageTool.StripMetadata => "#FF2D78", _ => Command.Accent,
    };

    public static string Title(VideoTool t) => t switch
    {
        VideoTool.Metadata => "Strip Metadata", VideoTool.Mute => "Remove Audio", VideoTool.Speed => "Change Speed",
        VideoTool.Redact => "Blur Faces", _ => t.ToString(),
    };
    public static string Caption(VideoTool t) => t == VideoTool.Redact ? "REDACT" : t.ToString().ToUpperInvariant();
    public static string Glyph(VideoTool t) => t switch
    {
        VideoTool.Compress => "", VideoTool.Metadata => "", VideoTool.Mute => "", VideoTool.Trim => "",
        VideoTool.Crop => "", VideoTool.Speed => "", VideoTool.Snapshot => "", VideoTool.Split => "", _ => "",
    };

    public static string Title(AudioTool t) => t switch
    {
        AudioTool.Metadata => "Strip Metadata", AudioTool.Normalize => "Normalize Loudness", AudioTool.Visualize => "Waveform Image",
        AudioTool.Bleep => "Bleep Profanity", _ => t.ToString(),
    };
    public static string Glyph(AudioTool t) => t switch
    {
        AudioTool.Compress => "", AudioTool.Metadata => "", AudioTool.Normalize => "", AudioTool.Visualize => "",
        AudioTool.Trim => "", AudioTool.Channels => "", _ => "",
    };

    public static string Title(FileTool t) => t switch
    {
        FileTool.Zip => "Compress to ZIP", FileTool.CopyPath => "Copy Path", FileTool.Share => "Share",
        FileTool.Hash => "Copy SHA-256", FileTool.Preview => "Open Preview", FileTool.Reveal => "Show in Explorer", _ => t.ToString(),
    };
    public static string Caption(FileTool t) => t switch
    {
        FileTool.CopyPath => "COPY PATH", FileTool.Hash => "HASH", FileTool.Preview => "PREVIEW", _ => t.ToString().ToUpperInvariant(),
    };
    public static string Glyph(FileTool t) => t switch
    {
        FileTool.Summarize => "", FileTool.Zip => "", FileTool.CopyPath => "", FileTool.Rename => "",
        FileTool.Share => "", FileTool.Hash => "", FileTool.Preview => "", _ => "",
    };

    public static string Title(FolderTool t) => t switch
    {
        FolderTool.Zip => "Compress to ZIP", FolderTool.BatchConvert => "Convert Everything Inside", FolderTool.LargestFiles => "Largest Files",
        FolderTool.CopyPath => "Copy Path", _ => t.ToString(),
    };
    public static string Caption(FolderTool t) => t switch
    {
        FolderTool.BatchConvert => "CONVERT ALL", FolderTool.LargestFiles => "LARGEST", FolderTool.CopyPath => "COPY PATH",
        _ => t.ToString().ToUpperInvariant(),
    };
    public static string Glyph(FolderTool t) => t switch
    {
        FolderTool.Zip => "", FolderTool.BatchConvert => "", FolderTool.Flatten => "", FolderTool.LargestFiles => "",
        FolderTool.CopyPath => "", _ => "",
    };
}

/// Extra input some actions need, collected before the work starts.
public abstract record ActionOptions
{
    public sealed record None : ActionOptions;
    public sealed record Password(string Value) : ActionOptions;
    public sealed record Choice(int Index) : ActionOptions;
    public sealed record Range(double Start, double End) : ActionOptions;
    public sealed record Text(string Value) : ActionOptions;
    public static readonly ActionOptions Empty = new None();
}

public record WorkFailure(string File, string Reason);

public class WorkResult
{
    public string Message { get; set; } = "";
    public List<string> Outputs { get; set; } = new();
    public bool IsError { get; set; }
    public List<WorkFailure> Failures { get; set; } = new();
    public int? ProcessedCount { get; set; }

    public WorkResult() { }
    public WorkResult(string message, IEnumerable<string>? outputs = null, bool isError = false)
    {
        Message = message; Outputs = outputs?.ToList() ?? new(); IsError = isError;
    }
}

public class WorkException(string message) : Exception(message);
public class CancelledException() : Exception("Cancelled");
