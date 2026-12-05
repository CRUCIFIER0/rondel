using System.Diagnostics;
using System.Text.Json;

namespace Rondel.Core;

/// The action currently running: progress, cancellation and its subprocess. (Port of Job.swift.)
public sealed class Job
{
    static readonly AsyncLocal<Job?> current = new();
    public static Job? Current { get => current.Value; set => current.Value = value; }

    public Guid Id { get; } = Guid.NewGuid();
    public Command Command { get; }
    public IReadOnlyList<string> Files { get; }
    public DateTime Started { get; } = DateTime.Now;
    /// Overall progress 0…1 (called on the worker thread; the UI marshals it).
    public Action<double>? OnProgress { get; set; }

    readonly object gate = new();
    bool cancelled;
    Process? process;
    int fileIndex, fileCount = 1;
    double lastReported = -1;

    public Job(Command command, IReadOnlyList<string> files) { Command = command; Files = files; }

    public bool IsCancelled { get { lock (gate) return cancelled; } }

    public void Cancel()
    {
        Process? p;
        lock (gate) { cancelled = true; p = process; }
        try { p?.Kill(entireProcessTree: true); } catch { }
    }

    public void Attach(Process? p)
    {
        bool stop;
        lock (gate) { process = p; stop = cancelled; }
        if (stop) try { p?.Kill(true); } catch { }
    }

    public void BeginFile(int index, int count)
    {
        lock (gate) { fileIndex = index; fileCount = Math.Max(count, 1); }
        Report(0);
    }

    public void Report(double fraction)
    {
        double overall; bool send;
        lock (gate)
        {
            overall = (fileIndex + Math.Clamp(fraction, 0, 1)) / fileCount;
            send = overall - lastReported >= 0.005 || overall >= 1;
            if (send) lastReported = overall;
        }
        if (send) OnProgress?.Invoke(overall);
    }

    public static void CheckCancelled() { if (Current?.IsCancelled == true) throw new CancelledException(); }
}

public record JobOutcome(WorkResult Result, List<WorkFailure> Failures, bool Cancelled, TimeSpan Duration, long BytesIn, long BytesOut, int Succeeded);

public static class JobRunner
{
    /// Files run one at a time so one bad file doesn't stop a batch, unless the action needs them together.
    public static JobOutcome Execute(Job job, ActionOptions options)
    {
        Job.Current = job;
        try
        {
            var command = job.Command; var files = job.Files;
            var outputs = new List<string>(); var failures = new List<WorkFailure>(); var ok = new List<string>();
            WorkResult? last = null; var cancelled = false;

            if (command.CombinesFiles || files.Count == 1)
            {
                job.BeginFile(0, 1);
                try
                {
                    var r = Workers.Run(command, files, options);
                    last = r; outputs = r.Outputs; failures = r.Failures.ToList();
                    if (r.IsError) failures.AddRange(files.Select(f => new WorkFailure(f, r.Message))); else ok.AddRange(files);
                }
                catch (CancelledException) { cancelled = true; }
                catch (Exception e) { failures = files.Select(f => new WorkFailure(f, Describe(e))).ToList(); }
            }
            else
            {
                for (var i = 0; i < files.Count; i++)
                {
                    if (job.IsCancelled) { cancelled = true; break; }
                    job.BeginFile(i, files.Count);
                    try
                    {
                        var r = Workers.Run(command, new[] { files[i] }, options);
                        last = r;
                        if (r.IsError) failures.Add(new WorkFailure(files[i], r.Message));
                        else { outputs.AddRange(r.Outputs); ok.Add(files[i]); }
                    }
                    catch (CancelledException) { cancelled = true; break; }
                    catch (Exception e) { failures.Add(new WorkFailure(files[i], Describe(e))); }
                }
            }
            job.Report(1);
            outputs = OutputSettings.Relocate(outputs, command);

            var bytesIn = ok.Sum(FileOps.TotalSize);
            var bytesOut = outputs.Sum(FileOps.TotalSize);
            var processed = last?.ProcessedCount ?? ok.Count;
            string message; bool isError = false;

            if (cancelled)
            {
                message = processed > 0 && files.Count > 1 ? $"Cancelled after {processed} of {files.Count}" : "Cancelled";
                isError = true;
            }
            else if (files.Count == 1 || command.CombinesFiles)
            {
                if (last != null && (!last.IsError || last.Failures.Count > 0)) { message = last.Message; isError = last.IsError; }
                else { message = failures.FirstOrDefault()?.Reason ?? "Failed"; isError = true; }
            }
            else
            {
                var noun = FileKinds.Noun(files, processed);
                message = processed > 0 ? $"{command.BatchVerb} {processed} {noun}" : "Nothing was processed";
                if (bytesOut > 0 && bytesIn > 0 && bytesOut < bytesIn * 99 / 100 && command.ReportsSavings)
                    message += $" · saved {FileOps.Bytes(bytesIn - bytesOut)}";
                if (failures.Count > 0) message += $" · {failures.Count} failed";
                isError = processed == 0;
            }
            var result = new WorkResult(message, outputs, isError) { Failures = failures };
            return new JobOutcome(result, failures, cancelled, DateTime.Now - job.Started, bytesIn, bytesOut, processed);
        }
        finally { Job.Current = null; }
    }

    static string Describe(Exception e) => e is WorkException ? e.Message : e.Message.Length > 0 ? e.Message : e.GetType().Name;
}

// MARK: - History

public record HistoryEntry(Guid Id, DateTime Date, string Title, string Message, List<string> Files, List<string> Outputs,
                           double Duration, long BytesIn, long BytesOut, List<WorkFailure> Failures, bool Cancelled, bool IsError)
{
    public string Status => Cancelled ? "cancelled" : IsError ? "failed" : Failures.Count == 0 ? "ok" : "partial";
    public long? Saved => BytesOut > 0 && BytesIn > BytesOut ? BytesIn - BytesOut : null;
}

/// Every job, newest first, in %APPDATA%\Rondel\history.json.
public sealed class History
{
    public static History Shared { get; } = new();
    public List<HistoryEntry> Entries { get; private set; } = new();
    public event Action? Changed;
    static string FilePath => Path.Combine(Prefs.Dir, "history.json");

    History()
    {
        try { Entries = JsonSerializer.Deserialize<List<HistoryEntry>>(File.ReadAllText(FilePath)) ?? new(); } catch { }
    }

    public Guid Record(Job job, JobOutcome o)
    {
        var e = new HistoryEntry(job.Id, job.Started, job.Command.Title, o.Result.Message, job.Files.ToList(), o.Result.Outputs,
                                 o.Duration.TotalSeconds, o.BytesIn, o.BytesOut, o.Failures, o.Cancelled, o.Result.IsError);
        lock (this)
        {
            Entries.Insert(0, e);
            var limit = Math.Max(Prefs.Current.HistoryLimit, 50);
            if (Entries.Count > limit) Entries.RemoveRange(limit, Entries.Count - limit);
            Save();
        }
        Changed?.Invoke();
        return e.Id;
    }

    public void Clear() { lock (this) { Entries.Clear(); Save(); } Changed?.Invoke(); }

    void Save()
    {
        try { File.WriteAllText(FilePath, JsonSerializer.Serialize(Entries)); } catch { }
    }
}
