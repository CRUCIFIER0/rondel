using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace Rondel.Core;

// MARK: - External tools

/// Bundled tools live in "<app>\tools\" (Windows). Falls back to PATH and Homebrew (for testing on a Mac).
public sealed class ExternalTool
{
    public static readonly ExternalTool Ffmpeg = new("ffmpeg", "Missing ffmpeg");
    public static readonly ExternalTool Ffprobe = new("ffprobe", "Missing ffprobe");
    public static readonly ExternalTool Pandoc = new("pandoc", "Missing pandoc");
    public static readonly ExternalTool Soffice = new("soffice", "Needs LibreOffice");

    readonly string name;
    public string InstallHint { get; }
    string? cached; bool resolved;
    ExternalTool(string name, string hint) { this.name = name; InstallHint = hint; }

    public static string ToolsDir => Path.Combine(AppContext.BaseDirectory, "tools");
    public static string ModelsDir => Path.Combine(ToolsDir, "models");

    public string? Path_
    {
        get
        {
            if (resolved) return cached;
            resolved = true;
            var exe = OperatingSystem.IsWindows() ? name + ".exe" : name;
            var dirs = new List<string> { ToolsDir };
            if (name == "soffice") dirs.AddRange(new[] { @"C:\Program Files\LibreOffice\program", "/Applications/LibreOffice.app/Contents/MacOS" });
            dirs.AddRange((Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator));
            dirs.AddRange(new[] { "/opt/homebrew/bin", "/usr/local/bin" });
            cached = dirs.Where(d => d.Length > 0).Select(d => Path.Combine(d, exe)).FirstOrDefault(File.Exists);
            return cached;
        }
    }
    public bool IsAvailable => Path_ != null;
    public bool IsBundled => Path_?.StartsWith(ToolsDir, StringComparison.OrdinalIgnoreCase) == true;
    public string Require() => Path_ ?? throw new WorkException(InstallHint);
}

// MARK: - Processes

public static class Shell
{
    /// Runs a program to completion. Attached to the current Job so Cancel kills it.
    /// `onLine` streams stdout line by line (ffmpeg progress). `stdoutFile` captures binary output.
    public static string Run(string exe, IEnumerable<string> args, string? cwd = null, string? stdoutFile = null, Action<string>? onLine = null)
    {
        Job.CheckCancelled();
        var psi = new ProcessStartInfo(exe) { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false,
                                              CreateNoWindow = true, StandardOutputEncoding = Encoding.UTF8 };
        foreach (var a in args) psi.ArgumentList.Add(a);
        if (cwd != null) psi.WorkingDirectory = cwd;
        using var p = new Process { StartInfo = psi };
        var err = new StringBuilder();
        var output = new StringBuilder();
        p.ErrorDataReceived += (_, e) => { if (e.Data != null) lock (err) err.AppendLine(e.Data); };
        p.Start();
        Job.Current?.Attach(p);
        p.BeginErrorReadLine();
        if (stdoutFile != null)
        {
            using var fs = File.Create(stdoutFile);
            p.StandardOutput.BaseStream.CopyTo(fs);
        }
        else
        {
            string? line;
            while ((line = p.StandardOutput.ReadLine()) != null)
            {
                if (onLine != null) onLine(line); else output.AppendLine(line);
            }
        }
        p.WaitForExit();
        Job.Current?.Attach(null);
        if (Job.Current?.IsCancelled == true) throw new CancelledException();
        if (p.ExitCode != 0)
        {
            var text = err.ToString();
            Log.Write($"command failed: {exe} {string.Join(' ', args)}\n{(text.Length > 1500 ? text[^1500..] : text)}");
            var last = text.Split('\n').Select(l => l.Trim()).LastOrDefault(l => l.Length > 0);
            throw new WorkException(last is { Length: > 140 } ? last[..140] : last ?? $"{Path.GetFileName(exe)} failed");
        }
        return output.ToString();
    }

    /// Runs and returns stderr (ffmpeg writes analysis such as cropdetect there).
    public static string RunCapturingStderr(string exe, IEnumerable<string> args)
    {
        var psi = new ProcessStartInfo(exe) { RedirectStandardError = true, RedirectStandardOutput = true, UseShellExecute = false, CreateNoWindow = true };
        foreach (var a in args) psi.ArgumentList.Add(a);
        using var p = Process.Start(psi)!;
        var errTask = p.StandardError.ReadToEndAsync();
        p.StandardOutput.ReadToEnd();
        p.WaitForExit();
        return errTask.Result;
    }
}

// MARK: - Files

public static class FileOps
{
    public static string TempDir()
    {
        var d = Path.Combine(Path.GetTempPath(), "Rondel-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(d);
        return d;
    }

    public static void TryDelete(string path)
    {
        try { if (Directory.Exists(path)) Directory.Delete(path, true); else if (File.Exists(path)) File.Delete(path); } catch { }
    }

    /// "a.mp4" → "a 2.mp4", "a 3.mp4"… if taken.
    public static string Unique(string path)
    {
        if (!File.Exists(path) && !Directory.Exists(path)) return path;
        var dir = Path.GetDirectoryName(path)!;
        var ext = Path.GetExtension(path);
        var stem = Path.GetFileNameWithoutExtension(path);
        if (stem.EndsWith(".tar", StringComparison.OrdinalIgnoreCase)) { ext = ".tar" + ext; stem = stem[..^4]; }
        for (var n = 2; ; n++)
        {
            var candidate = Path.Combine(dir, $"{stem} {n}{ext}");
            if (!File.Exists(candidate) && !Directory.Exists(candidate)) return candidate;
        }
    }

    static string Dir(string p) => Path.GetDirectoryName(Path.GetFullPath(p.TrimEnd('\\', '/')))!;
    static string Stem(string p) => Path.GetFileNameWithoutExtension(p.TrimEnd('\\', '/'));

    /// "talk.mov" → "talk.mp4"
    public static string Sibling(string path, string ext) => Unique(Path.Combine(Dir(path), $"{Stem(path)}.{ext}"));
    /// "talk.mov" + "muted" → "talk (muted).mov"
    public static string Sibling(string path, string suffix, string? ext)
    {
        var e = ext ?? Path.GetExtension(path).TrimStart('.');
        return Unique(Path.Combine(Dir(path), e.Length > 0 ? $"{Stem(path)} ({suffix}).{e}" : $"{Stem(path)} ({suffix})"));
    }
    /// "talk.mov" + "Frames" → "talk – Frames\"
    public static string SiblingFolder(string path, string name)
    {
        var d = Unique(Path.Combine(Dir(path), $"{Stem(path)} – {name}"));
        Directory.CreateDirectory(d);
        return d;
    }

    public static long Size(string path) => File.Exists(path) ? new FileInfo(path).Length : 0;
    public static long TotalSize(string path)
    {
        if (File.Exists(path)) return new FileInfo(path).Length;
        if (!Directory.Exists(path)) return 0;
        return new DirectoryInfo(path).EnumerateFiles("*", SearchOption.AllDirectories).Sum(f => f.Length);
    }

    public static string Bytes(long n)
    {
        string[] u = { "bytes", "KB", "MB", "GB", "TB" };
        double v = n; var i = 0;
        while (v >= 1000 && i < u.Length - 1) { v /= 1000; i++; }
        return i == 0 ? $"{n} bytes" : v >= 100 || i == 1 ? $"{v:0} {u[i]}" : $"{v:0.#} {u[i]}";
    }

    public static string SizeReport(long before, long after, List<string> outputs, string? note = null)
    {
        if (outputs.Count == 0) return "Already as small as it gets";
        var pct = (int)((1 - (double)after / Math.Max(before, 1)) * 100);
        return $"{Bytes(before)} → {Bytes(after)}  (−{pct}%){(note == null ? "" : $" · {note}")}";
    }
}

public static class Log
{
    static readonly object Gate = new();
    public static string PathName => System.IO.Path.Combine(Prefs.Dir, "Rondel.log");
    public static void Write(string message)
    {
        try { lock (Gate) File.AppendAllText(PathName, $"{DateTime.Now:HH:mm:ss.fff} {message}\n"); } catch { }
    }
}

// MARK: - Settings

public enum Strength { Light, Balanced, Strong }

public static class StrengthValues
{
    static int I(Strength s) => (int)s;
    public static int ImageQuality(this Strength s) => new[] { 82, 62, 42 }[I(s)];
    public static int ImageMaxEdge(this Strength s) => new[] { 3840, 2560, 1600 }[I(s)];
    public static int VideoCrf(this Strength s) => new[] { 23, 28, 33 }[I(s)];
    public static int PdfQuality(this Strength s) => new[] { 80, 65, 45 }[I(s)];
    public static int PdfDpi(this Strength s) => new[] { 220, 150, 110 }[I(s)];
}

/// Same settings and defaults as the Mac app. Stored as JSON in %APPDATA%\Rondel\settings.json.
public sealed class Prefs
{
    public bool TriggerShift { get; set; } = true;
    public bool TriggerCtrl { get; set; } = true;
    public bool TriggerAlt { get; set; } = true;
    public bool RevealWhenDone { get; set; }
    public bool PlayDoneSound { get; set; } = true;
    public int ImageQuality { get; set; } = 85;
    public Strength ImageCompression { get; set; } = Strength.Balanced;
    public Strength VideoCompression { get; set; } = Strength.Balanced;
    public int VideoMaxEdge { get; set; } = 1920;
    public int AudioBitrate { get; set; } = 96;
    public Strength PdfCompression { get; set; } = Strength.Balanced;
    public int HistoryLimit { get; set; } = 500;
    public bool HoverSoundsEnabled { get; set; } = true;
    public string HoverSoundStyle { get; set; } = "wood";
    public string HoverSoundVolume { get; set; } = "medium";
    public bool OutputUseFolder { get; set; }
    public string? OutputFolder { get; set; }
    public bool StartWithWindows { get; set; }
    public bool OnboardingComplete { get; set; }

    public static string Dir
    {
        get
        {
            var d = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Rondel");
            Directory.CreateDirectory(d);
            return d;
        }
    }
    static string FilePath => System.IO.Path.Combine(Dir, "settings.json");
    static readonly JsonSerializerOptions Json = new() { WriteIndented = true };

    static Prefs? current;
    /// Factory defaults when RONDEL_FACTORY_DEFAULTS=1 (automated tests), otherwise the saved file.
    public static Prefs Current
    {
        get
        {
            if (current != null) return current;
            if (Environment.GetEnvironmentVariable("RONDEL_FACTORY_DEFAULTS") == "1") return current = new Prefs();
            try { current = JsonSerializer.Deserialize<Prefs>(File.ReadAllText(FilePath)) ?? new Prefs(); }
            catch { current = new Prefs(); }
            return current;
        }
    }

    public static void Save()
    {
        if (Environment.GetEnvironmentVariable("RONDEL_FACTORY_DEFAULTS") == "1") return;
        try { File.WriteAllText(FilePath, JsonSerializer.Serialize(Current, Json)); } catch { }
    }

    public bool Trigger(Trigger t) => t switch { Core.Trigger.Shift => TriggerShift, Core.Trigger.Ctrl => TriggerCtrl, _ => TriggerAlt };
}

/// Where finished files go: next to the original (default) or one chosen folder.
public static class OutputSettings
{
    public static string? Destination
    {
        get
        {
            var p = Prefs.Current;
            if (!p.OutputUseFolder || string.IsNullOrEmpty(p.OutputFolder)) return null;
            Directory.CreateDirectory(p.OutputFolder);
            return p.OutputFolder;
        }
    }

    public static string DirectoryFor(string source) =>
        Destination ?? Path.GetDirectoryName(Path.GetFullPath(source.TrimEnd('\\', '/')))!;

    public static bool KeepsInPlace(Command c) => c is Command.File { T: FileTool.Rename } or Command.Folder { T: FolderTool.Rename };

    public static List<string> Relocate(List<string> outputs, Command c)
    {
        var dest = Destination;
        if (dest == null || KeepsInPlace(c)) return outputs;
        return outputs.Select(o =>
        {
            try
            {
                if (string.Equals(Path.GetDirectoryName(Path.GetFullPath(o)), Path.GetFullPath(dest), StringComparison.OrdinalIgnoreCase)) return o;
                var target = FileOps.Unique(Path.Combine(dest, Path.GetFileName(o.TrimEnd('\\', '/'))));
                if (Directory.Exists(o)) Directory.Move(o, target); else if (File.Exists(o)) File.Move(o, target); else return o;
                return target;
            }
            catch (Exception e) { Log.Write($"couldn't move {o}: {e.Message}"); return o; }
        }).ToList();
    }
}

// MARK: - Platform services (Windows provides OCR, Office, WebView2 PDF printing, clipboard)

public interface IOcr { string Recognize(string imagePath); List<(string Text, double X, double Y, double W, double H)> Lines(string imagePath); }
public interface IFaceDetector { List<(int X, int Y, int W, int H)> Detect(byte[] bgra, int width, int height); }
public interface IBackgroundRemover { void RemoveBackground(string input, string outputPng); }
public interface ISpeech { List<(string Word, double Start, double End)> Transcribe(string wav16kMono); }
public interface IHtmlToPdf { void Convert(string htmlFile, string pdfOut, bool landscape); }
/// Word/PowerPoint (Windows, via COM) or LibreOffice. `targetExt` is "pdf" or "docx".
public interface IOffice { bool CanExportSlides { get; } bool CanOpenDoc { get; } void Convert(string input, string targetExt, string output); }
public interface IClipboard { void SetText(string text); }
/// HEIC writer (Windows: WIC + "HEIF Image Extensions"). ImageMagick reads HEIC but can't write it.
public interface IHeicEncoder { void Encode(string inputPng, string outputHeic, int quality); }

public class PlatformServices
{
    public IOcr? Ocr { get; set; }
    public IFaceDetector? Faces { get; set; }
    public IBackgroundRemover? Background { get; set; }
    public ISpeech? Speech { get; set; }
    public IHtmlToPdf? HtmlToPdf { get; set; }
    public IOffice? Office { get; set; }
    public IClipboard Clipboard { get; set; } = new CommandLineClipboard();
    public IHeicEncoder? Heic { get; set; }

    public bool Supports(ImageTool t) => t switch
    {
        ImageTool.RemoveBackground => Background != null,
        ImageTool.BlurFaces => Faces != null,
        ImageTool.CopyText => Ocr != null,
        _ => true,
    };
}

public static class Platform
{
    /// Cross-platform services by default; the Windows app adds OCR, WebView2 and Office on top.
    public static PlatformServices Current { get; set; } = CreateDefault();

    public static PlatformServices CreateDefault()
    {
        var s = new PlatformServices();
        var models = ExternalTool.ModelsDir;
        if (File.Exists(Path.Combine(models, "u2netp.onnx"))) s.Background = new OnnxBackgroundRemover(Path.Combine(models, "u2netp.onnx"));
        if (File.Exists(Path.Combine(models, "ultraface.onnx"))) s.Faces = new OnnxFaceDetector(Path.Combine(models, "ultraface.onnx"));
        var whisper = Directory.Exists(models) ? Directory.GetFiles(models, "ggml-*.bin").FirstOrDefault() : null;
        if (whisper != null) s.Speech = new WhisperSpeech(whisper);
        if (ExternalTool.Soffice.IsAvailable) s.Office = new LibreOffice();
        return s;
    }
}

/// Clipboard without a UI framework: clip.exe on Windows, pbcopy on macOS.
public sealed class CommandLineClipboard : IClipboard
{
    public void SetText(string text)
    {
        var exe = OperatingSystem.IsWindows() ? "clip.exe" : OperatingSystem.IsMacOS() ? "/usr/bin/pbcopy" : "xclip";
        try
        {
            var psi = new ProcessStartInfo(exe) { RedirectStandardInput = true, UseShellExecute = false, CreateNoWindow = true };
            if (OperatingSystem.IsWindows()) psi.StandardInputEncoding = Encoding.Unicode;
            using var p = Process.Start(psi)!;
            p.StandardInput.Write(text);
            p.StandardInput.Close();
            p.WaitForExit(5000);
        }
        catch (Exception e) { Log.Write($"clipboard failed: {e.Message}"); }
    }
}

/// LibreOffice headless conversion (Windows and Mac).
public sealed class LibreOffice : IOffice
{
    public bool CanExportSlides => true;
    public bool CanOpenDoc => true;
    void IOffice.Convert(string input, string targetExt, string output) => Convert(input, targetExt, output);

    public static void Convert(string input, string format, string output)
    {
        var tmp = FileOps.TempDir();
        try
        {
            Shell.Run(ExternalTool.Soffice.Require(), new[] { "--headless", "--norestore", "--convert-to", format, "--outdir", tmp, input });
            var produced = Path.Combine(tmp, Path.GetFileNameWithoutExtension(input) + "." + format);
            if (!File.Exists(produced)) throw new WorkException("LibreOffice couldn't convert it");
            File.Move(produced, output);
        }
        finally { FileOps.TryDelete(tmp); }
    }
}
