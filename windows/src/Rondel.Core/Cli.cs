namespace Rondel.Core;

/// `--cli <command> [--password pw] [--choice N] [--range s e] [--text t] [--cancel-after s] file…` — same as the Mac app.
public static class Cli
{
    public static int Run(string[] args)
    {
        var a = args.ToList();
        if (a.Count > 0 && a[0] == "--cli") a.RemoveAt(0);
        if (a.Count == 0) { Console.WriteLine("usage: rondel --cli <command> [options] file…   (rondel --cli list)"); return 2; }
        var name = a[0]; a.RemoveAt(0);
        if (name == "list") { foreach (var c in Command.All()) Console.WriteLine(c.CliName); return 0; }

        ActionOptions options = ActionOptions.Empty; double? cancelAfter = null;
        string? Take(string flag, int count = 1)
        {
            var i = a.IndexOf(flag);
            if (i < 0 || i + count >= a.Count + 0 && i + count > a.Count - 1 + 1) return null;
            var v = string.Join("\u0001", a.GetRange(i + 1, count)); a.RemoveRange(i, count + 1); return v;
        }
        if (Take("--password") is { } pw) options = new ActionOptions.Password(pw);
        if (Take("--choice") is { } ch) options = new ActionOptions.Choice(int.Parse(ch));
        if (Take("--range", 2) is { } rg) { var p = rg.Split('\u0001'); options = new ActionOptions.Range(double.Parse(p[0], System.Globalization.CultureInfo.InvariantCulture), double.Parse(p[1], System.Globalization.CultureInfo.InvariantCulture)); }
        if (Take("--text") is { } tx) options = new ActionOptions.Text(tx);
        if (Take("--cancel-after") is { } ca) cancelAfter = double.Parse(ca, System.Globalization.CultureInfo.InvariantCulture);

        var command = Command.All().FirstOrDefault(c => c.CliName == name);
        if (command == null) { Console.WriteLine($"Unknown command {name} — try: --cli list"); return 2; }

        var job = new Job(command, a.Select(Path.GetFullPath).ToList());
        if (cancelAfter is { } s) _ = Task.Delay(TimeSpan.FromSeconds(s)).ContinueWith(_ => job.Cancel());
        var last = -1;
        job.OnProgress = p => { var pct = (int)(p * 100); if (pct / 25 != last / 25) { last = pct; Console.WriteLine($"  progress {pct}%"); } };
        var outcome = JobRunner.Execute(job, options);
        foreach (var f in outcome.Failures) Console.WriteLine($"  ✗ {Path.GetFileName(f.File)}: {f.Reason}");
        var r = outcome.Result;
        Console.WriteLine(r.IsError ? $"Error: {r.Message}" : r.Message);
        foreach (var o in r.Outputs) Console.WriteLine($"  → {o}");
        return r.IsError ? 1 : 0;
    }
}
