using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Rondel.Core;

/// Video and audio (port of MediaWorker.swift) on ffmpeg.
public static class MediaWorker
{
    static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
    static string N(double d) => d.ToString("0.###", Inv);

    public record Probe(double Duration, string? VideoCodec, string? AudioCodec, int Width, int Height, int Channels)
    {
        public bool HasVideo => VideoCodec != null;
        public bool HasAudio => AudioCodec != null;
    }

    public static Probe ProbeFile(string path)
    {
        var json = Shell.Run(ExternalTool.Ffprobe.Require(), new[] { "-v", "error", "-show_entries",
            "format=duration:stream=codec_type,codec_name,width,height,channels:stream_disposition=attached_pic", "-of", "json", path });
        using var doc = JsonDocument.Parse(json);
        double dur = 0; string? v = null, a = null; int w = 0, h = 0, ch = 0;
        if (doc.RootElement.TryGetProperty("format", out var f) && f.TryGetProperty("duration", out var d))
            double.TryParse(d.GetString(), NumberStyles.Float, Inv, out dur);
        if (doc.RootElement.TryGetProperty("streams", out var streams))
            foreach (var s in streams.EnumerateArray())
            {
                var type = s.GetProperty("codec_type").GetString();
                var codec = s.TryGetProperty("codec_name", out var c) ? c.GetString() : null;
                var attached = s.TryGetProperty("disposition", out var disp) && disp.TryGetProperty("attached_pic", out var ap) && ap.GetInt32() == 1;
                if (type == "video" && v == null && !attached) { v = codec; w = s.TryGetProperty("width", out var ww) ? ww.GetInt32() : 0; h = s.TryGetProperty("height", out var hh) ? hh.GetInt32() : 0; }
                if (type == "audio" && a == null) { a = codec; ch = s.TryGetProperty("channels", out var cc) ? cc.GetInt32() : 0; }
            }
        return new Probe(dur, v, a, w, h, ch);
    }

    /// ffmpeg with -progress streamed into the current Job. Expected length: -t value, else the input's duration.
    static void Ffmpeg(IList<string> args, double? expected = null)
    {
        var total = expected ?? 0;
        var t = args.IndexOf("-t");
        if (total <= 0 && t >= 0 && t + 1 < args.Count) double.TryParse(args[t + 1], NumberStyles.Float, Inv, out total);
        var i = args.IndexOf("-i");
        if (total <= 0 && i >= 0 && i + 1 < args.Count) { try { total = ProbeFile(args[i + 1]).Duration; } catch { } }
        var job = Job.Current;
        var all = new List<string> { "-hide_banner", "-nostdin", "-loglevel", "error", "-n", "-progress", "pipe:1", "-nostats" };
        all.AddRange(args);
        Shell.Run(ExternalTool.Ffmpeg.Require(), all, onLine: line =>
        {
            if (total > 0 && line.StartsWith("out_time_us=") && double.TryParse(line[12..], NumberStyles.Float, Inv, out var us))
                job?.Report(us / 1_000_000 / total);
        });
    }

    static void Ffmpeg(IList<string> args, string output, double? expected = null)
    {
        try { Ffmpeg(args.Append(output).ToList(), expected); }
        catch { FileOps.TryDelete(output); throw; }
    }

    static readonly string[] H264 = { "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p" };

    public static string[] AudioArgs(MediaFormat f, string? bitrate = null) => f switch
    {
        MediaFormat.Mp3 => bitrate != null ? new[] { "-c:a", "libmp3lame", "-b:a", bitrate } : new[] { "-c:a", "libmp3lame", "-q:a", "2" },
        MediaFormat.Wav => new[] { "-c:a", "pcm_s16le" },
        MediaFormat.Aiff => new[] { "-c:a", "pcm_s16be" },
        MediaFormat.Flac => new[] { "-c:a", "flac" },
        MediaFormat.Ogg => new[] { "-c:a", "libvorbis", "-b:a", bitrate ?? "192k" },
        MediaFormat.Opus or MediaFormat.Webm => new[] { "-c:a", "libopus", "-b:a", bitrate ?? "128k" },
        MediaFormat.Wma or MediaFormat.Wmv => new[] { "-c:a", "wmav2", "-b:a", bitrate ?? "192k" },
        MediaFormat.Avi => new[] { "-c:a", "libmp3lame", "-q:a", "3" },
        _ => new[] { "-c:a", "aac", "-b:a", bitrate ?? "192k" },
    };

    static bool HasEncoder(string name)
    {
        try { return Shell.Run(ExternalTool.Ffmpeg.Require(), new[] { "-hide_banner", "-encoders" }).Contains(" " + name + " "); } catch { return false; }
    }
    static readonly Lazy<bool> HasLibVorbis = new(() => HasEncoder("libvorbis"));
    static string[] Fix(string[] a) =>
        a.Length > 1 && a[1] == "libvorbis" && !HasLibVorbis.Value ? new[] { "-c:a", "vorbis", "-strict", "-2", "-ac", "2", "-b:a", a[^1] } : a;

    // MARK: Convert

    public static WorkResult Convert(IReadOnlyList<string> files, MediaFormat format)
    {
        var outputs = new List<string>();
        foreach (var f in files)
        {
            if (MediaFormats.Of(f) == format) continue;
            outputs.Add(ConvertOne(f, format));
        }
        if (outputs.Count == 0) return new WorkResult($"Already {format.ToString().ToUpperInvariant()}");
        var what = outputs.Count == 1 ? $"“{Path.GetFileName(outputs[0])}”" : $"{outputs.Count} files";
        return new WorkResult($"Saved {what}", outputs);
    }

    static string ConvertOne(string path, MediaFormat format)
    {
        var p = ProbeFile(path);
        var output = FileOps.Sibling(path, format.Ext());
        var input = new List<string> { "-i", path };
        if (format.IsAudio())
        {
            if (!p.HasAudio) throw new WorkException($"“{Path.GetFileName(path)}” has no audio");
            Ffmpeg(input.Concat(new[] { "-vn", "-map_metadata", "0" }).Concat(Fix(AudioArgs(format))).ToList(), output);
            return output;
        }
        if (!p.HasVideo) throw new WorkException($"“{Path.GetFileName(path)}” has no video");
        switch (format)
        {
            case MediaFormat.Mkv:
                Ffmpeg(input.Concat(new[] { "-map", "0", "-c", "copy" }).ToList(), output); break;
            case MediaFormat.Mp4 or MediaFormat.Mov:
                var videoOk = p.VideoCodec is "h264" or "hevc";
                var audioOk = p.AudioCodec is null or "aac" or "alac" or "mp3";
                if (videoOk && audioOk)
                    Ffmpeg(input.Concat(new[] { "-map", "0:v:0", "-map", "0:a?", "-c", "copy", "-movflags", "+faststart", "-tag:v", p.VideoCodec == "hevc" ? "hvc1" : "avc1" }).ToList(), output);
                else
                    Ffmpeg(input.Concat(new[] { "-map", "0:v:0", "-map", "0:a?" }).Concat(H264).Concat(AudioArgs(format)).Concat(new[] { "-movflags", "+faststart" }).ToList(), output);
                break;
            case MediaFormat.Webm:
                Ffmpeg(input.Concat(new[] { "-map", "0:v:0", "-map", "0:a?", "-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0", "-row-mt", "1", "-deadline", "good", "-cpu-used", "4" }).Concat(AudioArgs(format)).ToList(), output); break;
            case MediaFormat.Avi:
                Ffmpeg(input.Concat(new[] { "-map", "0:v:0", "-map", "0:a?", "-c:v", "mpeg4", "-q:v", "3" }).Concat(AudioArgs(format)).ToList(), output); break;
            case MediaFormat.Wmv:
                Ffmpeg(input.Concat(new[] { "-map", "0:v:0", "-map", "0:a?", "-c:v", "wmv2", "-q:v", "3" }).Concat(AudioArgs(format)).ToList(), output); break;
            case MediaFormat.Gif:
                Ffmpeg(input.Concat(new[] { "-filter_complex", "fps=12,scale='min(640,iw)':-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4", "-loop", "0" }).ToList(), output); break;
            default: throw new WorkException("Unsupported format");
        }
        return output;
    }

    // MARK: Video tools

    public static WorkResult Run(VideoTool tool, IReadOnlyList<string> files, ActionOptions o)
    {
        if (tool == VideoTool.Compress) return CompressVideos(files);
        var outputs = new List<string>();
        foreach (var f in files)
        {
            var p = ProbeFile(f);
            if (!p.HasVideo) throw new WorkException($"“{Path.GetFileName(f)}” has no video");
            outputs.Add(RunVideo(tool, f, p, o));
        }
        var name = files.Count == 1 ? $"“{Path.GetFileNameWithoutExtension(files[0])}”" : $"{files.Count} videos";
        var verb = tool switch
        {
            VideoTool.Metadata => "Removed metadata from", VideoTool.Mute => "Removed audio from", VideoTool.Trim => "Trimmed",
            VideoTool.Crop => "Cropped", VideoTool.Speed => "Changed speed of", VideoTool.Snapshot => "Captured frames from",
            VideoTool.Split => "Split", _ => "Blurred faces in",
        };
        return new WorkResult($"{verb} {name}", outputs);
    }

    static WorkResult CompressVideos(IReadOnlyList<string> files)
    {
        long before = 0, after = 0; var outputs = new List<string>();
        var prefs = Prefs.Current;
        foreach (var f in files)
        {
            var p = ProbeFile(f);
            var output = FileOps.Sibling(f, "compressed", "mp4");
            var edge = prefs.VideoMaxEdge;
            var scale = edge > 0 && Math.Max(p.Width, p.Height) > edge
                ? new[] { "-vf", $"scale='if(gt(iw,ih),min({edge},iw),-2)':'if(gt(iw,ih),-2,min({edge},ih))'" } : Array.Empty<string>();
            Ffmpeg(new[] { "-i", f, "-map", "0:v:0", "-map", "0:a?", "-c:v", "libx264", "-preset", "medium", "-crf", prefs.VideoCompression.VideoCrf().ToString(), "-pix_fmt", "yuv420p" }
                   .Concat(scale).Concat(new[] { "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart" }).ToList(), output);
            long b = FileOps.Size(f), a = FileOps.Size(output);
            if (a >= b) { File.Delete(output); continue; }
            before += b; after += a; outputs.Add(output);
        }
        return new WorkResult(FileOps.SizeReport(before, after, outputs), outputs);
    }

    static string RunVideo(VideoTool tool, string path, Probe p, ActionOptions o)
    {
        var input = new List<string> { "-i", path };
        switch (tool)
        {
            case VideoTool.Metadata:
            {
                var output = FileOps.Sibling(path, "no metadata", null);
                Ffmpeg(input.Concat(new[] { "-map", "0", "-map_metadata", "-1", "-map_chapters", "-1", "-c", "copy" }).ToList(), output);
                return output;
            }
            case VideoTool.Mute:
            {
                if (!p.HasAudio) throw new WorkException($"“{Path.GetFileName(path)}” is already silent");
                var output = FileOps.Sibling(path, "muted", null);
                Ffmpeg(input.Concat(new[] { "-map", "0", "-map", "-0:a", "-c", "copy" }).ToList(), output);
                return output;
            }
            case VideoTool.Trim:
            {
                if (o is not ActionOptions.Range r) throw new WorkException("No range given");
                var output = FileOps.Sibling(path, "trimmed", "mp4");
                Ffmpeg(new[] { "-ss", N(r.Start), "-i", path, "-t", N(r.End - r.Start), "-map", "0:v:0", "-map", "0:a?" }
                       .Concat(H264).Concat(new[] { "-crf", "18", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart" }).ToList(), output);
                return output;
            }
            case VideoTool.Crop:
            {
                if (o is not ActionOptions.Choice c) throw new WorkException("No crop chosen");
                var filter = c.Index switch
                {
                    0 => DetectBlackBars(path, p.Duration) ?? throw new WorkException("No black bars found"),
                    1 => CentreCrop(1, 1), 2 => CentreCrop(9, 16), 3 => CentreCrop(16, 9), _ => CentreCrop(4, 5),
                };
                var output = FileOps.Sibling(path, "cropped", "mp4");
                Ffmpeg(input.Concat(new[] { "-map", "0:v:0", "-map", "0:a?", "-vf", filter }).Concat(H264).Concat(new[] { "-c:a", "copy", "-movflags", "+faststart" }).ToList(), output);
                return output;
            }
            case VideoTool.Speed:
            {
                if (o is not ActionOptions.Choice c) throw new WorkException("No speed chosen");
                var s = new[] { 0.25, 0.5, 1.5, 2, 4 }[c.Index];
                var output = FileOps.Sibling(path, $"{N(s)}×", "mp4");
                var args = input.Concat(new[] { "-map", "0:v:0", "-filter:v", $"setpts=PTS/{N(s)}" }).Concat(H264).ToList();
                if (p.HasAudio) args.AddRange(new[] { "-map", "0:a:0", "-filter:a", AtempoChain(s), "-c:a", "aac", "-b:a", "192k" });
                args.AddRange(new[] { "-movflags", "+faststart" });
                Ffmpeg(args, output, p.Duration / s);
                return output;
            }
            case VideoTool.Snapshot:
            {
                if (o is not ActionOptions.Choice c) throw new WorkException("No snapshot chosen");
                switch (c.Index)
                {
                    case 0 or 1:
                        var output = FileOps.Sibling(path, c.Index == 0 ? "frame" : "first frame", "png");
                        Ffmpeg(new[] { "-ss", N(c.Index == 0 ? p.Duration / 2 : 0), "-i", path, "-frames:v", "1" }, output);
                        return output;
                    case 2:
                        var sheet = FileOps.Sibling(path, "contact sheet", "jpg");
                        Ffmpeg(input.Concat(new[] { "-vf", $"fps={N(9.0 / Math.Max(p.Duration, 1))},scale=480:-2,tile=3x3:padding=6:margin=6:color=white", "-frames:v", "1", "-q:v", "3" }).ToList(), sheet);
                        return sheet;
                    default:
                        var folder = FileOps.SiblingFolder(path, "Frames");
                        Ffmpeg(input.Concat(new[] { "-vf", "fps=1/10" }).ToList(), Path.Combine(folder, "frame %03d.png"));
                        return folder;
                }
            }
            case VideoTool.Split:
            {
                if (o is not ActionOptions.Choice c) throw new WorkException("No split chosen");
                var seconds = c.Index < 3 ? p.Duration / (c.Index + 2) : new[] { 60.0, 300, 600 }[c.Index - 3];
                var folder = FileOps.SiblingFolder(path, "Parts");
                var stem = Path.GetFileNameWithoutExtension(path);
                Ffmpeg(input.Concat(new[] { "-map", "0:v:0", "-map", "0:a?" }).Concat(H264).Concat(new[] { "-force_key_frames", $"expr:gte(t,n_forced*{N(seconds)})",
                       "-c:a", "aac", "-b:a", "192k", "-f", "segment", "-segment_time", N(seconds), "-segment_time_delta", "0.05", "-reset_timestamps", "1" }).ToList(),
                       Path.Combine(folder, $"{stem} – part %02d.mp4"));
                return folder;
            }
            default:
                return BlurFacesInVideo(path, p);
        }
    }

    static string CentreCrop(int w, int h)
    {
        var r = $"{w}/{h}";
        return $"crop='trunc(if(gt(iw/ih,{r}),ih*{r},iw)/2)*2':'trunc(if(gt(iw/ih,{r}),ih,iw/({r}))/2)*2'";
    }

    static string? DetectBlackBars(string path, double duration)
    {
        var log = Shell.RunCapturingStderr(ExternalTool.Ffmpeg.Require(), new[] { "-hide_banner", "-nostdin", "-ss", N(Math.Min(duration * 0.1, 60)),
            "-i", path, "-t", "20", "-vf", "cropdetect=limit=24:round=2", "-f", "null", "-" });
        var m = Regex.Matches(log, @"crop=(\d+):(\d+):(\d+):(\d+)").LastOrDefault();
        if (m == null) return null;
        if (m.Groups[3].Value == "0" && m.Groups[4].Value == "0") return null;
        return m.Value;
    }

    static string AtempoChain(double speed)
    {
        var parts = new List<string>(); var s = speed;
        while (s > 2) { parts.Add("atempo=2"); s /= 2; }
        while (s < 0.5) { parts.Add("atempo=0.5"); s /= 0.5; }
        parts.Add($"atempo={N(s)}");
        return string.Join(",", parts);
    }

    /// Decode frames through ffmpeg, detect faces (every 3rd frame), pixelate, re-encode, then add the original audio.
    static string BlurFacesInVideo(string path, Probe p)
    {
        var detector = Platform.Current.Faces ?? throw new WorkException("Face detection needs the face model");
        int w = p.Width / 2 * 2, h = p.Height / 2 * 2;
        var tmp = FileOps.TempDir();
        try
        {
            var videoOnly = Path.Combine(tmp, "video.mp4");
            var ff = ExternalTool.Ffmpeg.Require();
            var decode = Process.Start(new ProcessStartInfo(ff) { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false, CreateNoWindow = true,
                ArgumentList = { "-hide_banner", "-loglevel", "error", "-i", path, "-vf", $"scale={w}:{h}", "-f", "rawvideo", "-pix_fmt", "bgra", "-" } })!;
            var fps = Shell.Run(ExternalTool.Ffprobe.Require(), new[] { "-v", "error", "-select_streams", "v:0", "-show_entries",
                "stream=r_frame_rate", "-of", "csv=p=0", path }).Trim();
            if (fps.Length == 0 || fps == "0/0") fps = "30";
            var encode = Process.Start(new ProcessStartInfo(ff) { RedirectStandardInput = true, RedirectStandardError = true, UseShellExecute = false, CreateNoWindow = true,
                ArgumentList = { "-hide_banner", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", $"{w}x{h}", "-r", fps, "-i", "-",
                                 "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p", videoOnly } })!;
            _ = decode.StandardError.ReadToEndAsync(); _ = encode.StandardError.ReadToEndAsync();
            var frameBytes = w * h * 4; var buffer = new byte[frameBytes];
            var faces = new List<(int, int, int, int)>(); var frame = 0; var withFaces = 0;
            var parts = fps.Split('/');
            var rate = parts.Length == 2 && double.TryParse(parts[1], NumberStyles.Float, Inv, out var den) && den > 0
                ? double.Parse(parts[0], Inv) / den : 30;
            var total = Math.Max(1, p.Duration * rate);
            var input = decode.StandardOutput.BaseStream; var output = encode.StandardInput.BaseStream;
            while (true)
            {
                var read = 0;
                while (read < frameBytes) { var n = input.Read(buffer, read, frameBytes - read); if (n == 0) break; read += n; }
                if (read < frameBytes) break;
                if (Job.Current?.IsCancelled == true) { decode.Kill(true); encode.Kill(true); throw new CancelledException(); }
                Job.Current?.Report(frame / total);
                if (frame % 3 == 0) faces = detector.Detect(buffer, w, h);
                if (faces.Count > 0) { withFaces++; ImageWorker.Pixelate(buffer, w, h, faces); }
                output.Write(buffer, 0, frameBytes);
                frame++;
            }
            output.Close(); decode.WaitForExit(); encode.WaitForExit();
            if (withFaces == 0) throw new WorkException("No faces found");
            var result = FileOps.Sibling(path, "faces blurred", "mp4");
            if (p.HasAudio)
                Ffmpeg(new[] { "-i", videoOnly, "-i", path, "-map", "0:v:0", "-map", "1:a:0", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-shortest", "-movflags", "+faststart" }, result);
            else File.Move(videoOnly, result);
            return result;
        }
        finally { FileOps.TryDelete(tmp); }
    }

    // MARK: Audio tools

    public static WorkResult Run(AudioTool tool, IReadOnlyList<string> files, ActionOptions o)
    {
        if (tool == AudioTool.Compress) return CompressAudio(files);
        var outputs = new List<string>(); string? note = null;
        foreach (var f in files)
        {
            var p = ProbeFile(f);
            if (!p.HasAudio) throw new WorkException($"“{Path.GetFileName(f)}” has no audio");
            var (output, n) = RunAudio(tool, f, p, o);
            outputs.Add(output); note ??= n;
        }
        var name = files.Count == 1 ? $"“{Path.GetFileNameWithoutExtension(files[0])}”" : $"{files.Count} files";
        if (tool == AudioTool.Bleep && files.Count == 1 && note != null) return new WorkResult(note, outputs);
        var verb = tool switch
        {
            AudioTool.Metadata => "Removed metadata from", AudioTool.Normalize => "Normalized", AudioTool.Visualize => "Drew waveform of",
            AudioTool.Trim => "Trimmed", AudioTool.Channels => "Remixed", _ => "Bleeped",
        };
        return new WorkResult($"{verb} {name}", outputs);
    }

    static MediaFormat Same(string path) => MediaFormats.Of(path) is { } f && f.IsAudio() ? f : MediaFormat.M4a;

    static WorkResult CompressAudio(IReadOnlyList<string> files)
    {
        long before = 0, after = 0; var outputs = new List<string>();
        var kbps = Math.Max(Prefs.Current.AudioBitrate, 32);
        foreach (var f in files)
        {
            var fmt = Same(f); var bitrate = $"{kbps}k";
            if (fmt is MediaFormat.Wav or MediaFormat.Aiff or MediaFormat.Flac) { fmt = MediaFormat.M4a; bitrate = "160k"; }
            if (fmt == MediaFormat.Opus) bitrate = $"{Math.Max(kbps * 2 / 3, 32)}k";
            var output = FileOps.Sibling(f, "compressed", fmt.Ext());
            Ffmpeg(new[] { "-i", f, "-vn", "-map_metadata", "0" }.Concat(Fix(AudioArgs(fmt, bitrate))).ToList(), output);
            long b = FileOps.Size(f), a = FileOps.Size(output);
            if (a >= b) { File.Delete(output); continue; }
            before += b; after += a; outputs.Add(output);
        }
        return new WorkResult(FileOps.SizeReport(before, after, outputs), outputs);
    }

    static (string, string?) RunAudio(AudioTool tool, string path, Probe p, ActionOptions o)
    {
        var f = Same(path); var input = new[] { "-i", path };
        switch (tool)
        {
            case AudioTool.Metadata:
            {
                var output = FileOps.Sibling(path, "no metadata", null);
                Ffmpeg(input.Concat(new[] { "-map", "0:a", "-map_metadata", "-1", "-c", "copy" }).ToList(), output);
                return (output, null);
            }
            case AudioTool.Normalize:
            {
                var output = FileOps.Sibling(path, "normalized", f.Ext());
                Ffmpeg(input.Concat(new[] { "-vn", "-af", "loudnorm=I=-16:TP=-1.5:LRA=11", "-ar", "48000" }).Concat(Fix(AudioArgs(f))).ToList(), output);
                return (output, null);
            }
            case AudioTool.Visualize:
            {
                var output = FileOps.Sibling(path, "waveform", "png");
                Ffmpeg(input.Concat(new[] { "-filter_complex", $"aformat=channel_layouts=mono,showwavespic=s=2400x600:colors={Command.Accent}", "-frames:v", "1" }).ToList(), output);
                return (output, null);
            }
            case AudioTool.Trim:
            {
                if (o is not ActionOptions.Range r) throw new WorkException("No range given");
                var output = FileOps.Sibling(path, "trimmed", f.Ext());
                Ffmpeg(new[] { "-ss", N(r.Start), "-i", path, "-t", N(r.End - r.Start), "-vn" }.Concat(Fix(AudioArgs(f))).ToList(), output);
                return (output, null);
            }
            case AudioTool.Channels:
            {
                if (o is not ActionOptions.Choice c) throw new WorkException("No option chosen");
                var (filter, suffix) = new[] { ("pan=mono|c0=0.5*c0+0.5*c1", "mono"), ("pan=stereo|c0=c0|c1=c0", "stereo"),
                    ("pan=stereo|c0=c1|c1=c0", "swapped"), ("pan=mono|c0=c0", "left"), ("pan=mono|c0=c1", "right") }[c.Index];
                if (c.Index != 1 && p.Channels < 2) throw new WorkException("That file is already mono");
                var enc = Fix(AudioArgs(f)).ToList();
                var ac = enc.IndexOf("-ac"); if (ac >= 0) enc.RemoveRange(ac, 2);
                var output = FileOps.Sibling(path, suffix, f.Ext());
                Ffmpeg(input.Concat(new[] { "-vn", "-af", filter }).Concat(enc).ToList(), output);
                return (output, null);
            }
            default:
                return Bleep(path, f, p.Duration);
        }
    }

    // MARK: Speech (on-device Whisper)

    public static List<(string Word, double Start, double End)> Transcribe(string path)
    {
        var speech = Platform.Current.Speech ?? throw new WorkException("Speech recognition needs the Whisper model");
        var tmp = FileOps.TempDir();
        try
        {
            var wav = Path.Combine(tmp, "speech.wav");
            Ffmpeg(new[] { "-i", path, "-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le" }, wav);
            return speech.Transcribe(wav);
        }
        finally { FileOps.TryDelete(tmp); }
    }

    static readonly HashSet<string> Profanity = new() { "fuck", "fucking", "fucked", "fucker", "motherfucker", "shit", "shitty", "bullshit",
        "bitch", "bitches", "asshole", "ass", "bastard", "cunt", "dick", "dickhead", "cock", "pussy", "piss", "pissed", "slut",
        "whore", "damn", "goddamn", "crap", "prick", "twat", "wanker", "bollocks" };

    static bool IsProfane(string word)
    {
        var w = new string(word.ToLowerInvariant().Where(ch => char.IsLetter(ch) || ch == '*').ToArray());
        return w.Contains('*') || Profanity.Contains(w) || new[] { "fuck", "shit", "cunt" }.Any(w.Contains);
    }

    static (string, string?) Bleep(string path, MediaFormat f, double duration)
    {
        var hits = Transcribe(path).Where(w => IsProfane(w.Word)).ToList();
        if (hits.Count == 0) throw new WorkException("No profanity found");
        var windows = string.Join("+", hits.Select(h => $"between(t,{N(Math.Max(0, h.Start - 0.05))},{N(Math.Max(h.End, h.Start + 0.25) + 0.05)})"));
        var filter = $"[0:a]volume=0:enable='{windows}'[m];sine=frequency=1000:sample_rate=48000:duration={N(duration + 1)},volume=0.3,volume=0:enable='not({windows})'[s];[m][s]amix=inputs=2:duration=first:normalize=0[out]";
        var output = FileOps.Sibling(path, "bleeped", f.Ext());
        Ffmpeg(new[] { "-i", path, "-filter_complex", filter, "-map", "[out]" }.Concat(Fix(AudioArgs(f))).ToList(), output);
        return (output, $"Bleeped {hits.Count} word{(hits.Count == 1 ? "" : "s")}");
    }
}
