using ImageMagick;
using QuestPDF.Fluent;
using QuestPDF.Infrastructure;

namespace Rondel.Core;

/// Image convert and tools (port of ImageWorker.swift) on ImageMagick.
public static class ImageWorker
{
    static MagickImage Load(string path)
    {
        try
        {
            var img = new MagickImage(path);
            img.AutoOrient();
            return img;
        }
        catch { throw new WorkException($"Couldn't read “{Path.GetFileName(path)}”"); }
    }

    static MagickFormat Magick(ImageFormat f) => f switch
    {
        ImageFormat.Png => MagickFormat.Png, ImageFormat.Jpeg => MagickFormat.Jpeg, ImageFormat.Webp => MagickFormat.WebP,
        ImageFormat.Heic => MagickFormat.Heic, ImageFormat.Avif => MagickFormat.Avif, ImageFormat.Tiff => MagickFormat.Tiff,
        ImageFormat.Bmp => MagickFormat.Bmp, _ => MagickFormat.Pdf,
    };

    static void Write(MagickImage img, string outPath, ImageFormat f, int quality, bool keepMetadata = true)
    {
        if (!f.SupportsAlpha() && img.HasAlpha)
        {
            img.BackgroundColor = MagickColors.White;
            img.Alpha(AlphaAction.Remove);
        }
        if (!keepMetadata) img.Strip();
        img.Orientation = Orientation.TopLeft;
        if (f.IsLossy()) img.Quality = (uint)quality;
        if (f == ImageFormat.Heic)
        {
            var enc = Platform.Current.Heic ?? throw new WorkException("HEIC needs the HEIF Image Extensions");
            var png = Path.Combine(Path.GetTempPath(), $"rondel-heic-{Guid.NewGuid():N}.png");
            try { img.Write(png, MagickFormat.Png); enc.Encode(png, outPath, quality); }
            finally { FileOps.TryDelete(png); }
            return;
        }
        img.Format = Magick(f);
        try { img.Write(outPath); }
        catch (Exception e) { FileOps.TryDelete(outPath); throw new WorkException($"Couldn't save {f} ({e.Message.Split('\n')[0]})"); }
    }

    public static WorkResult Convert(IReadOnlyList<string> files, ImageFormat format)
    {
        if (format == ImageFormat.Pdf) return ImagesToPdf(files);
        var outputs = new List<string>();
        foreach (var f in files)
        {
            if (ImageFormats.Of(f) == format) continue;
            using var img = Load(f);
            var outPath = FileOps.Sibling(f, Labels.Ext(format));
            Write(img, outPath, format, Prefs.Current.ImageQuality);
            outputs.Add(outPath);
        }
        if (outputs.Count == 0) return new WorkResult($"Already {Labels.Label(format)}");
        var what = outputs.Count == 1 ? $"“{Path.GetFileName(outputs[0])}”" : $"{outputs.Count} images";
        return new WorkResult($"Saved {what}", outputs);
    }

    static WorkResult ImagesToPdf(IReadOnlyList<string> files)
    {
        QuestPDF.Settings.License = LicenseType.Community;
        var pngs = new List<(byte[] Data, uint W, uint H)>();
        foreach (var f in files)
        {
            using var img = Load(f);
            img.Format = MagickFormat.Png;
            pngs.Add((img.ToByteArray(), img.Width, img.Height));
        }
        var name = files.Count == 1 ? Path.GetFileNameWithoutExtension(files[0]) : "Images";
        var outPath = FileOps.Unique(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(files[0]))!, name + ".pdf"));
        Document.Create(c =>
        {
            foreach (var (data, w, h) in pngs)
            {
                var scale = Math.Min(1.0, 1400.0 / Math.Max(w, h)); // keep pages a sensible physical size
                c.Page(p => { p.Size((float)(w * scale), (float)(h * scale)); p.Margin(0); p.Content().Image(data).FitArea(); });
            }
        }).GeneratePdf(outPath);
        return new WorkResult(files.Count == 1 ? $"Saved “{Path.GetFileName(outPath)}”" : $"Combined {files.Count} images into a PDF", new[] { outPath });
    }

    public static WorkResult Run(ImageTool tool, IReadOnlyList<string> files) => tool switch
    {
        ImageTool.Compress => Compress(files),
        ImageTool.CopyText => CopyText(files),
        ImageTool.Resize => PerFile(files, "Resized", f => { using var i = Load(f); i.Resize(Math.Max(1, i.Width / 2), Math.Max(1, i.Height / 2)); return Save(i, f, "50%"); }),
        ImageTool.Rotate => PerFile(files, "Rotated", f => { using var i = Load(f); i.Rotate(90); return Save(i, f, "rotated"); }),
        ImageTool.Grayscale => PerFile(files, "Made black & white:", f => { using var i = Load(f); i.Grayscale(); i.SigmoidalContrast(3); return Save(i, f, "b&w"); }),
        ImageTool.StripMetadata => PerFile(files, "Removed metadata from", StripMetadata),
        ImageTool.RemoveBackground => PerFile(files, "Cut out", RemoveBackground),
        ImageTool.BlurFaces => PerFile(files, "Blurred faces in", BlurFaces),
        _ => throw new WorkException("Unknown tool"),
    };

    static WorkResult PerFile(IReadOnlyList<string> files, string verb, Func<string, string> body)
    {
        var outputs = files.Select(body).ToList();
        var what = files.Count == 1 ? $"“{Path.GetFileNameWithoutExtension(files[0])}”" : $"{files.Count} images";
        return new WorkResult($"{verb} {what}", outputs);
    }

    /// Saves in the original's format (PNG for anything that can't be written back).
    static string Save(MagickImage img, string like, string suffix)
    {
        var f = ImageFormats.Of(like) is { } x && x != ImageFormat.Pdf ? x : ImageFormat.Png;
        var outPath = FileOps.Sibling(like, suffix, Labels.Ext(f));
        Write(img, outPath, f, 90);
        return outPath;
    }

    static WorkResult Compress(IReadOnlyList<string> files)
    {
        long before = 0, after = 0; var outputs = new List<string>(); string? note = null;
        var strength = Prefs.Current.ImageCompression;
        foreach (var f in files)
        {
            using var img = Load(f);
            var format = ImageFormats.Of(f) is { } x && x != ImageFormat.Pdf ? x : ImageFormat.Jpeg;
            if (!format.IsLossy() && Math.Max(img.Width, img.Height) > strength.ImageMaxEdge())
                img.Resize(new MagickGeometry((uint)strength.ImageMaxEdge(), (uint)strength.ImageMaxEdge()) { Greater = true });
            // PNG/TIFF/BMP barely shrink as themselves: opaque → JPEG, transparent → WebP (keeps alpha).
            if (!format.IsLossy())
            {
                format = HasTransparency(img) ? ImageFormat.Webp : ImageFormat.Jpeg;
                if (format != ImageFormats.Of(f)) note = $"saved as {Labels.Label(format)}";
            }
            var outPath = FileOps.Sibling(f, "compressed", Labels.Ext(format));
            Write(img, outPath, format, strength.ImageQuality());
            long b = FileOps.Size(f), a = FileOps.Size(outPath);
            if (a >= b) { File.Delete(outPath); continue; }
            before += b; after += a; outputs.Add(outPath);
        }
        return new WorkResult(FileOps.SizeReport(before, after, outputs, note), outputs);
    }

    /// True if any pixel is actually see-through (an alpha channel alone doesn't mean transparency).
    public static bool HasTransparency(MagickImage img)
    {
        if (!img.HasAlpha) return false;
        using var alpha = img.Separate(Channels.Alpha).First();
        return alpha.Statistics().GetChannel(PixelChannel.Gray)?.Minimum < 250 * (Quantum.Max / 255.0);
    }

    static string StripMetadata(string path)
    {
        using var img = new MagickImage(path);
        var f = ImageFormats.Of(path) ?? ImageFormat.Png;
        var outPath = FileOps.Sibling(path, "no metadata", null);
        img.Strip();
        if (f.IsLossy() && img.Quality == 0) img.Quality = 95;
        img.Write(outPath);
        return outPath;
    }

    static WorkResult CopyText(IReadOnlyList<string> files)
    {
        var ocr = Platform.Current.Ocr ?? throw new WorkException("Text recognition isn't available on this PC");
        var chunks = new List<string>();
        foreach (var f in files)
        {
            var tmp = Path.Combine(Path.GetTempPath(), $"rondel-ocr-{Guid.NewGuid():N}.png");
            using (var img = Load(f)) { img.BackgroundColor = MagickColors.White; img.Alpha(AlphaAction.Remove); img.Write(tmp, MagickFormat.Png); }
            try { chunks.Add(ocr.Recognize(tmp)); } finally { FileOps.TryDelete(tmp); }
        }
        var text = string.Join("\n\n", chunks).Trim();
        if (text.Length == 0) return new WorkResult("No text found", isError: true);
        Platform.Current.Clipboard.SetText(text);
        return new WorkResult($"Copied {text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length} words");
    }

    static string RemoveBackground(string path)
    {
        var bg = Platform.Current.Background ?? throw new WorkException("Background removal needs the U²-Net model");
        var outPath = FileOps.Sibling(path, "no background", "png");
        bg.RemoveBackground(path, outPath);
        return outPath;
    }

    static string BlurFaces(string path)
    {
        var detector = Platform.Current.Faces ?? throw new WorkException("Face detection needs the face model");
        using var img = Load(path);
        var (bgra, w, h) = ToBgra(img);
        var faces = detector.Detect(bgra, w, h);
        if (faces.Count == 0) throw new WorkException("No faces found");
        Pixelate(bgra, w, h, faces);
        using var result = FromBgra(bgra, w, h);
        return Save(result, path, "faces blurred");
    }

    public static (byte[] Data, int W, int H) ToBgra(MagickImage img)
    {
        using var pixels = img.GetPixels();
        return (pixels.ToByteArray(PixelMapping.BGRA)!, (int)img.Width, (int)img.Height);
    }

    public static MagickImage FromBgra(byte[] data, int w, int h)
    {
        var img = new MagickImage();
        img.ReadPixels(data, new PixelReadSettings((uint)w, (uint)h, StorageType.Char, PixelMapping.BGRA));
        return img;
    }

    /// Chunky pixelation over each face (box enlarged a little), shared with video redaction.
    public static void Pixelate(byte[] bgra, int w, int h, List<(int X, int Y, int W, int H)> faces)
    {
        var block = Math.Max(8, Math.Max(w, h) / 40);
        foreach (var f in faces)
        {
            int x0 = Math.Max(0, f.X - f.W / 4), y0 = Math.Max(0, f.Y - f.H / 3);
            int x1 = Math.Min(w, f.X + f.W + f.W / 4), y1 = Math.Min(h, f.Y + f.H + f.H / 4);
            for (var by = y0; by < y1; by += block)
            for (var bx = x0; bx < x1; bx += block)
            {
                int ex = Math.Min(bx + block, x1), ey = Math.Min(by + block, y1);
                long b = 0, g = 0, r = 0, n = 0;
                for (var y = by; y < ey; y++) for (var x = bx; x < ex; x++) { var i = (y * w + x) * 4; b += bgra[i]; g += bgra[i + 1]; r += bgra[i + 2]; n++; }
                if (n == 0) continue;
                for (var y = by; y < ey; y++) for (var x = bx; x < ex; x++) { var i = (y * w + x) * 4; bgra[i] = (byte)(b / n); bgra[i + 1] = (byte)(g / n); bgra[i + 2] = (byte)(r / n); }
            }
        }
    }
}
