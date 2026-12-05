using System.IO.Compression;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace Rondel.Core;

/// Any-file ring actions (port of FileTools.swift). Copy Path, Share, Preview and Reveal are handled by the app UI.
public static class FileTools
{
    public static WorkResult Zip(IReadOnlyList<string> files)
    {
        var first = files[0].TrimEnd('\\', '/');
        var parent = Path.GetDirectoryName(Path.GetFullPath(first))!;
        var name = files.Count == 1 ? Path.GetFileNameWithoutExtension(first) : "Archive";
        var output = FileOps.Unique(Path.Combine(parent, name + ".zip"));
        using (var zip = ZipFile.Open(output, ZipArchiveMode.Create))
        {
            foreach (var f in files.Select(f => f.TrimEnd('\\', '/')))
            {
                Job.CheckCancelled();
                if (Directory.Exists(f))
                {
                    var root = Path.GetFileName(f);
                    zip.CreateEntry(root + "/");
                    foreach (var file in Directory.EnumerateFiles(f, "*", SearchOption.AllDirectories))
                        zip.CreateEntryFromFile(file, root + "/" + Path.GetRelativePath(f, file).Replace('\\', '/'), CompressionLevel.Optimal);
                }
                else zip.CreateEntryFromFile(f, Path.GetFileName(f), CompressionLevel.Optimal);
            }
        }
        long before = files.Sum(FileOps.TotalSize), after = FileOps.Size(output);
        var what = files.Count == 1 ? $"“{Path.GetFileName(first)}”" : $"{files.Count} items";
        return new WorkResult($"Zipped {what} · {FileOps.Bytes(before)} → {FileOps.Bytes(after)}", new[] { output });
    }

    public static WorkResult Hash(IReadOnlyList<string> files)
    {
        var lines = new List<string>();
        for (var i = 0; i < files.Count; i++)
        {
            Job.Current?.BeginFile(i, files.Count);
            if (Directory.Exists(files[i])) throw new WorkException("Can't hash a folder — zip it first");
            using var stream = File.OpenRead(files[i]);
            using var sha = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            var buffer = new byte[4 << 20]; long read = 0; int n;
            while ((n = stream.Read(buffer)) > 0)
            {
                Job.CheckCancelled();
                sha.AppendData(buffer, 0, n);
                read += n;
                Job.Current?.Report((double)read / Math.Max(stream.Length, 1));
            }
            var hex = Convert.ToHexString(sha.GetHashAndReset()).ToLowerInvariant();
            lines.Add(files.Count == 1 ? hex : $"{hex}  {Path.GetFileName(files[i])}");
        }
        var text = string.Join("\n", lines);
        Platform.Current.Clipboard.SetText(text);
        return new WorkResult(files.Count == 1 ? $"SHA-256 {text[..12]}… copied" : $"Copied SHA-256 of {files.Count} files");
    }

    /// One item: new name (extension kept unless typed). Several: ### becomes 001, 002…
    public static WorkResult Rename(IReadOnlyList<string> files, string pattern)
    {
        if (pattern.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) throw new WorkException("That name has characters Windows doesn't allow");
        var outputs = new List<string>();
        var sorted = files.Select(f => f.TrimEnd('\\', '/')).OrderBy(Path.GetFileName, StringComparer.CurrentCultureIgnoreCase).ToList();
        for (var i = 0; i < sorted.Count; i++)
        {
            var path = sorted[i];
            var isFolder = Directory.Exists(path);
            string name;
            if (sorted.Count == 1) name = pattern;
            else
            {
                var m = Regex.Match(pattern, "#+");
                name = m.Success ? pattern[..m.Index] + (i + 1).ToString().PadLeft(m.Length, '0') + pattern[(m.Index + m.Length)..] : $"{pattern} {i + 1}";
            }
            var ext = Path.GetExtension(path);
            if (!isFolder && ext.Length > 0 && Path.GetExtension(name).Length == 0) name += ext;
            var target = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(path))!, name);
            if (string.Equals(Path.GetFullPath(target), Path.GetFullPath(path), StringComparison.OrdinalIgnoreCase)) { outputs.Add(path); continue; }
            if (File.Exists(target) || Directory.Exists(target)) throw new WorkException($"“{name}” already exists");
            if (isFolder) Directory.Move(path, target); else File.Move(path, target);
            outputs.Add(target);
        }
        return new WorkResult(outputs.Count == 1 ? $"Renamed to “{Path.GetFileName(outputs[0])}”" : $"Renamed {outputs.Count} items", outputs);
    }

    public static string CopyPath(IReadOnlyList<string> files)
    {
        Platform.Current.Clipboard.SetText(string.Join(Environment.NewLine, files));
        return files.Count == 1 ? "Copied path" : $"Copied {files.Count} paths";
    }
}

/// Folder ring actions (port of FolderWorker).
public static class FolderWorker
{
    public static List<string> FilesIn(string folder) =>
        Directory.EnumerateFiles(folder, "*", new EnumerationOptions { RecurseSubdirectories = true, AttributesToSkip = FileAttributes.Hidden | FileAttributes.System })
                 .Where(f => !Path.GetFileName(f).StartsWith('.')).ToList();

    public record Plan(string Label, string Key);

    public static List<Plan> Plans(IReadOnlyList<string> folders)
    {
        var counts = folders.SelectMany(FilesIn).GroupBy(FileKinds.Of).ToDictionary(g => g.Key, g => g.Count());
        var plans = new List<Plan>();
        void Add(FileKind k, string noun, params string[] formats)
        {
            if (!counts.TryGetValue(k, out var n) || n == 0) return;
            foreach (var f in formats) plans.Add(new Plan($"{noun} → {f.ToUpperInvariant()}  ({n})", $"{k.ToString().ToLowerInvariant()}:{f}"));
        }
        Add(FileKind.Image, "Images", "jpg", "png", "webp", "heic");
        Add(FileKind.Video, "Videos", "mp4", "gif");
        Add(FileKind.Audio, "Audio", "mp3", "m4a");
        Add(FileKind.Document, "Documents", "pdf", "docx");
        Add(FileKind.Pdf, "PDFs", "docx", "txt");
        Add(FileKind.Spreadsheet, "Spreadsheets", "csv", "pdf");
        return plans;
    }

    /// Converts every matching file inside, into "<folder> (FORMAT)\<same sub-path>".
    public static WorkResult BatchConvert(IReadOnlyList<string> folders, string key)
    {
        var parts = key.Split(':');
        if (parts.Length != 2) throw new WorkException("Nothing chosen");
        var (kindName, target) = (parts[0], parts[1]);
        var outputs = new List<string>(); var failures = new List<WorkFailure>(); var done = 0;
        foreach (var folderRaw in folders)
        {
            var folder = folderRaw.TrimEnd('\\', '/');
            var matching = FilesIn(folder).Where(f => FileKinds.Of(f).ToString().Equals(kindName, StringComparison.OrdinalIgnoreCase)).ToList();
            var root = FileOps.Unique(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(folder))!, $"{Path.GetFileName(folder)} ({target.ToUpperInvariant()})"));
            for (var i = 0; i < matching.Count; i++)
            {
                Job.CheckCancelled();
                Job.Current?.BeginFile(i, matching.Count);
                var file = matching[i];
                if (FormatResolver.CommandFor(FileKinds.Of(file), target) is not { } command || FormatResolver.IsAlready(file, target)) continue;
                try
                {
                    var r = Workers.Run(command, new[] { file }, ActionOptions.Empty);
                    if (r.IsError) { failures.Add(new WorkFailure(file, r.Message)); continue; }
                    var rel = Path.GetRelativePath(folder, Path.GetDirectoryName(file)!);
                    var dest = rel == "." ? root : Path.Combine(root, rel);
                    Directory.CreateDirectory(dest);
                    foreach (var o in r.Outputs)
                    {
                        var to = FileOps.Unique(Path.Combine(dest, Path.GetFileName(o)));
                        if (Directory.Exists(o)) Directory.Move(o, to); else File.Move(o, to);
                    }
                    done++;
                }
                catch (CancelledException) { throw; }
                catch (Exception e) { failures.Add(new WorkFailure(file, e.Message)); }
            }
            if (Directory.Exists(root)) outputs.Add(root);
        }
        Enum.TryParse<FileKind>(kindName, true, out var kind);
        var message = $"Converted {done} {FileKinds.Noun(kind, done)} to {target.ToUpperInvariant()}";
        if (failures.Count > 0) message += $" · {failures.Count} failed";
        return new WorkResult(message, outputs, done == 0 && failures.Count > 0) { Failures = failures, ProcessedCount = done };
    }

    public static WorkResult Flatten(string folderRaw)
    {
        var folder = folderRaw.TrimEnd('\\', '/');
        var all = FilesIn(folder);
        if (all.Count == 0) throw new WorkException($"“{Path.GetFileName(folder)}” has no files");
        var output = FileOps.Unique(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(folder))!, $"{Path.GetFileName(folder)} (flattened)"));
        Directory.CreateDirectory(output);
        for (var i = 0; i < all.Count; i++)
        {
            Job.CheckCancelled();
            Job.Current?.Report((double)i / all.Count);
            File.Copy(all[i], FileOps.Unique(Path.Combine(output, Path.GetFileName(all[i]))));
        }
        return new WorkResult($"Flattened {all.Count} files", new[] { output });
    }

    public record Big(string Path, long Size);

    public static (List<Big> Items, long Total, int Count) Largest(IReadOnlyList<string> folders, int limit = 40)
    {
        var all = folders.SelectMany(f => Directory.EnumerateFiles(f, "*", new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true }))
                         .Select(f => { try { return new Big(f, new FileInfo(f).Length); } catch { return new Big(f, 0); } }).ToList();
        return (all.OrderByDescending(b => b.Size).Take(limit).ToList(), all.Sum(b => b.Size), all.Count);
    }
}

/// Summaries (port of Summarizer.swift): extractive, on-device. Recordings are transcribed with Whisper first.
public static class Summarizer
{
    public record Summary(string Title, string Text, int WordCount, string? Transcript);

    /// Set by the app to show the summary panel.
    public static Action<Summary, string>? Show { get; set; }

    public static WorkResult Run(IReadOnlyList<string> files)
    {
        var path = files[0];
        var s = Summarize(path);
        var output = FileOps.Unique(Path.Combine(OutputSettings.DirectoryFor(path), $"{Path.GetFileNameWithoutExtension(path)} (summary).md"));
        File.WriteAllText(output, $"# {s.Title}\n\n{s.Text}\n\n---\n*Summary of {Path.GetFileName(path)} · {s.WordCount:N0} words · Rondel quick summary*\n");
        Platform.Current.Clipboard.SetText(s.Text);
        Show?.Invoke(s, output);
        var outputs = new List<string> { output };
        if (s.Transcript != null) outputs.Add(s.Transcript);
        return new WorkResult("Summary copied · quick summary", outputs);
    }

    public static Summary Summarize(string path)
    {
        string? transcript = null;
        var text = ExtractText(path, ref transcript);
        var words = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Length;
        if (words < 8) throw new WorkException("Not enough text to summarize");
        Job.CheckCancelled();
        return new Summary(Path.GetFileNameWithoutExtension(path), Extractive(text), words, transcript);
    }

    static string ExtractText(string path, ref string? transcript)
    {
        var ext = FileKinds.Ext(path);
        switch (FileKinds.Of(path))
        {
            case FileKind.Pdf: return string.Join("\n\n", PdfWorker.PageTexts(path).Pages);
            case FileKind.Subtitle: return Regex.Replace(string.Join(" ", SubtitleWorker.Parse(File.ReadAllText(path)).Select(c => c.Text)), "<[^>]+>", "");
            case FileKind.Document when ext is "txt" or "text" or "md" or "markdown": return File.ReadAllText(path);
            case FileKind.Document or FileKind.Epub:
                var tmp = FileOps.TempDir();
                try { var o = Path.Combine(tmp, "t.txt"); DocWorker.Pandoc(path, "plain", o, new[] { "--wrap=none" }); return File.ReadAllText(o); }
                finally { FileOps.TryDelete(tmp); }
            case FileKind.Audio or FileKind.Video:
                var text = string.Join(" ", MediaWorker.Transcribe(path).Select(w => w.Word.Trim())).Replace(" ,", ",").Replace(" .", ".");
                transcript = FileOps.Sibling(path, "transcript", "txt");
                File.WriteAllText(transcript, text);
                return text;
            default: throw new WorkException($"Can't read text from “{Path.GetFileName(path)}”");
        }
    }

    static readonly HashSet<string> Stop = new(("the a an and or but if of to in on at for with by from as is are was were be been being it its this that these those i you he she we they them his her our their my your not no so than then there here have has had do does did will would can could should may might must also just about into over more most some such which who what when where how all any each other up out very one two").Split(' '));

    /// Scores sentences by frequent content words and keeps the best few in order.
    public static string Extractive(string text)
    {
        // Re-join hard-wrapped lines, then split paragraphs into sentences.
        var paragraphs = new List<string>();
        foreach (var raw in text.Replace("\r", "").Split('\n'))
        {
            var line = raw.Trim();
            if (line.Length == 0) { paragraphs.Add(""); continue; }
            if (paragraphs.Count > 0 && paragraphs[^1].Length > 0 && !".!?:;".Contains(paragraphs[^1][^1]) && char.IsLower(line[0])) paragraphs[^1] += " " + line;
            else paragraphs.Add(line);
        }
        var sentences = new List<string>(); var seen = new HashSet<string>();
        foreach (var p in paragraphs.Where(p => p.Length > 0))
            foreach (var raw in Regex.Split(Regex.Replace(p, @"\s+", " "), @"(?<=[.!?])\s+(?=[A-Z0-9""“])"))
            {
                var s = raw.Trim();
                if (s.Length > 320) s = s[..300] + "…";
                if (s.Split(' ').Length >= 6 && seen.Add(s.ToLowerInvariant())) sentences.Add(s);
            }
        if (sentences.Count == 0) { var flat = Regex.Replace(text, @"\s+", " ").Trim(); return "- " + (flat.Length > 300 ? flat[..300] + "…" : flat); }

        List<string> Words(string s) => Regex.Split(s.ToLowerInvariant(), @"[^\p{L}\p{N}]+").Where(w => w.Length > 2 && !Stop.Contains(w)).ToList();
        var freq = new Dictionary<string, double>();
        foreach (var w in sentences.SelectMany(Words)) freq[w] = freq.GetValueOrDefault(w) + 1;
        var top = freq.Count == 0 ? 1 : freq.Values.Max();
        var scored = sentences.Select((s, i) =>
        {
            var ws = Words(s);
            if (ws.Count == 0) return (i, 0.0);
            var score = ws.Sum(w => freq[w] / top) / Math.Sqrt(ws.Count);
            if (i < 3) score *= 1.25;
            if (s.Any(char.IsDigit)) score *= 1.1;
            return (i, score);
        });
        var keep = Math.Min(6, Math.Max(3, sentences.Count / 12));
        return string.Join("\n", scored.OrderByDescending(x => x.Item2).Take(keep).Select(x => x.i).OrderBy(i => i).Select(i => "- " + sentences[i]));
    }
}
