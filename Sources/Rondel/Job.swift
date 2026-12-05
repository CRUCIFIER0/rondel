import Foundation

struct CancelledError: LocalizedError {
    var errorDescription: String? { "Cancelled" }
}

/// The action currently running on the work queue: progress, cancellation and its running subprocess.
final class Job: @unchecked Sendable {
    private static let staticLock = NSLock()
    nonisolated(unsafe) private static var _current: Job?
    static var current: Job? {
        get { staticLock.lock(); defer { staticLock.unlock() }; return _current }
        set { staticLock.lock(); _current = newValue; staticLock.unlock() }
    }

    let id = UUID()
    let command: OrbitCommand
    let files: [URL]
    let started = Date()
    /// Overall progress 0…1, delivered on the main thread.
    var onProgress: ((Double) -> Void)?

    private let lock = NSLock()
    private var cancelled = false
    private var process: Process?
    private var fileIndex = 0, fileCount = 1
    private var lastReported = -1.0

    init(command: OrbitCommand, files: [URL]) {
        self.command = command
        self.files = files
    }

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func cancel() {
        lock.lock(); cancelled = true; let p = process; lock.unlock()
        p?.terminate()
    }

    /// The subprocess to terminate if the user cancels.
    func attach(_ p: Process?) {
        lock.lock(); process = p; let stop = cancelled; lock.unlock()
        if stop { p?.terminate() }
    }

    /// Marks the start of file `index` of `count`; progress within it is reported via `report`.
    func beginFile(_ index: Int, of count: Int) {
        lock.lock(); fileIndex = index; fileCount = max(count, 1); lock.unlock()
        report(0)
    }

    /// Progress within the current file (0…1).
    func report(_ fraction: Double) {
        lock.lock()
        let overall = (Double(fileIndex) + min(max(fraction, 0), 1)) / Double(fileCount)
        let send = overall - lastReported >= 0.005 || overall >= 1
        if send { lastReported = overall }
        let handler = onProgress
        lock.unlock()
        if send, let handler { DispatchQueue.main.async { handler(overall) } }
    }

    static func checkCancelled() throws {
        if current?.isCancelled == true { throw CancelledError() }
    }
}

/// Everything known about a finished job; also what History stores.
struct JobOutcome {
    var result: WorkResult
    var failures: [WorkFailure]
    var cancelled: Bool
    var duration: TimeInterval
    var bytesIn: Int64
    var bytesOut: Int64
    var succeeded: Int
}

enum JobRunner {
    /// Runs on the work queue. Files are processed one at a time so one bad file doesn't stop a batch,
    /// unless the action needs them together (merge, zip, …).
    static func execute(_ job: Job, options: ActionOptions) -> JobOutcome {
        Job.current = job
        defer { Job.current = nil }
        let command = job.command, files = job.files

        var outputs: [URL] = []
        var failures: [WorkFailure] = []
        var okFiles: [URL] = []
        var lastResult: WorkResult?
        var cancelled = false

        if command.combinesFiles || files.count == 1 {
            job.beginFile(0, of: 1)
            do {
                let r = try Workers.run(command, files: files, options: options)
                lastResult = r
                outputs = r.outputs
                failures = r.failures
                if !r.isError { okFiles = files }
                if r.isError { failures += files.map { WorkFailure(file: $0.path, reason: r.message) } }
            } catch is CancelledError {
                cancelled = true
            } catch {
                failures = files.map { WorkFailure(file: $0.path, reason: error.localizedDescription) }
            }
        } else {
            for (i, file) in files.enumerated() {
                if job.isCancelled { cancelled = true; break }
                job.beginFile(i, of: files.count)
                do {
                    let r = try Workers.run(command, files: [file], options: options)
                    lastResult = r
                    if r.isError {
                        failures.append(WorkFailure(file: file.path, reason: r.message))
                    } else {
                        outputs += r.outputs
                        okFiles.append(file)
                    }
                } catch is CancelledError {
                    cancelled = true
                    break
                } catch {
                    failures.append(WorkFailure(file: file.path, reason: error.localizedDescription))
                }
            }
        }
        job.report(1)

        // "Save Results → In a Folder": move finished files there (no-op for "Next to the Original").
        outputs = OutputSettings.relocate(outputs, for: command)

        let bytesIn = okFiles.reduce(Int64(0)) { $0 + FileOps.totalSize($1) }
        let bytesOut = outputs.reduce(Int64(0)) { $0 + FileOps.totalSize($1) }
        let processed = lastResult?.processedCount ?? okFiles.count
        var message: String
        var isError = false

        if cancelled {
            message = processed > 0 && files.count > 1 ? "Cancelled after \(processed) of \(files.count)" : "Cancelled"
            isError = true
        } else if files.count == 1 || command.combinesFiles {
            // One worker call: keep its specific message ("4.8 MB → 2.4 MB (−49%)", "Converted 34 photos to WEBP").
            if let r = lastResult, !r.isError || !r.failures.isEmpty { message = r.message; isError = r.isError }
            else { message = failures.first?.reason ?? "Failed"; isError = true }
        } else {
            // Batch: "Converted 48 photos · saved 120 MB · 2 failed"
            let noun = FileKind.noun(for: files, count: processed)
            message = processed > 0 ? "\(command.batchVerb) \(processed) \(noun)" : "Nothing was processed"
            if bytesOut > 0, bytesIn > 0, bytesOut < bytesIn * 99 / 100, command.reportsSavings {
                message += " · saved \(ByteCountFormatter().string(fromByteCount: bytesIn - bytesOut))"
            }
            if !failures.isEmpty { message += " · \(failures.count) failed" }
            isError = processed == 0
        }

        var result = WorkResult(message: message, outputs: outputs, isError: isError)
        result.failures = failures
        return JobOutcome(result: result, failures: failures, cancelled: cancelled,
                          duration: Date().timeIntervalSince(job.started),
                          bytesIn: bytesIn, bytesOut: bytesOut, succeeded: processed)
    }

    /// Convenience for callers that just want the outputs (Shortcuts). Runs on the work queue and waits.
    static func runAndWait(_ command: OrbitCommand, files: [URL], options: ActionOptions = .none) async -> JobOutcome {
        await withCheckedContinuation { continuation in
            AppQueues.work.async {
                let job = Job(command: command, files: files)
                let outcome = execute(job, options: options)
                DispatchQueue.main.async { History.shared.record(job: job, outcome: outcome) }
                continuation.resume(returning: outcome)
            }
        }
    }
}

enum AppQueues {
    static let work = DispatchQueue(label: "rondel.work", qos: .userInitiated)
}

extension FileOps {
    /// File size, or the total of everything inside a folder.
    static func totalSize(_ url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        guard isDir.boolValue else { return size(url) }
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) {
            for case let f as URL in e {
                if let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true { total += Int64(v.fileSize ?? 0) }
            }
        }
        return total
    }
}
