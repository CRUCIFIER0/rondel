import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Speech
import Vision

// MARK: - Formats

/// Every audio/video container the Shift menus can produce.
enum MediaFormat: String, CaseIterable {
    case mp4, mov, mkv, webm, avi, wmv, gif, mp3, m4a, wav, flac, ogg, opus, aiff, wma

    static let videoMenu: [MediaFormat] = [.mp4, .mkv, .webm, .avi, .wmv, .mov, .gif, .mp3]
    static let audioMenu: [MediaFormat] = [.m4a, .mp3, .wav, .flac, .ogg, .opus, .aiff, .wma]

    init?(ext: String) {
        switch ext.lowercased() {
        case "mp4", "m4v": self = .mp4
        case "aif", "aifc": self = .aiff
        case "aac", "m4a", "alac", "caf": self = .m4a
        case "oga": self = .ogg
        default: self.init(rawValue: ext.lowercased())
        }
    }

    var label: String { rawValue.uppercased() }
    var ext: String { rawValue }
    var isAudio: Bool { [.mp3, .m4a, .wav, .flac, .ogg, .opus, .aiff, .wma].contains(self) }

    /// Audio encoder arguments for this container (also used when re-encoding "in the same format").
    func audioArgs(bitrate: String? = nil) -> [String] {
        switch self {
        case .mp3:  return bitrate.map { ["-c:a", "libmp3lame", "-b:a", $0] } ?? ["-c:a", "libmp3lame", "-q:a", "2"]
        case .wav:  return ["-c:a", "pcm_s16le"]
        case .aiff: return ["-c:a", "pcm_s16be"]
        case .flac: return ["-c:a", "flac"]
        case .ogg:  return ["-c:a", "vorbis", "-strict", "-2", "-ac", "2", "-b:a", bitrate ?? "192k"]
        case .opus: return ["-c:a", "libopus", "-b:a", bitrate ?? "128k"]
        case .wma:  return ["-c:a", "wmav2", "-b:a", bitrate ?? "192k"]
        case .webm: return ["-c:a", "libopus", "-b:a", bitrate ?? "128k"]
        case .avi:  return ["-c:a", "libmp3lame", "-q:a", "3"]
        case .wmv:  return ["-c:a", "wmav2", "-b:a", bitrate ?? "192k"]
        default:    return ["-c:a", "aac", "-b:a", bitrate ?? "192k"]
        }
    }
}

enum VideoTool: Int, CaseIterable {
    case compress, metadata, mute, trim, crop, speed, snapshot, split, redact

    var title: String {
        switch self {
        case .compress: "Compress"
        case .metadata: "Strip Metadata"
        case .mute:     "Remove Audio"
        case .trim:     "Trim"
        case .crop:     "Crop"
        case .speed:    "Change Speed"
        case .snapshot: "Snapshot"
        case .split:    "Split"
        case .redact:   "Blur Faces"
        }
    }
    var caption: String {
        switch self {
        case .compress: "COMPRESS"; case .metadata: "METADATA"; case .mute: "MUTE"; case .trim: "TRIM"
        case .crop: "CROP"; case .speed: "SPEED"; case .snapshot: "SNAPSHOT"; case .split: "SPLIT"
        case .redact: "REDACT"
        }
    }
    var symbol: String {
        switch self {
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .metadata: "tag.slash"
        case .mute:     "speaker.slash"
        case .trim:     "scissors"
        case .crop:     "crop"
        case .speed:    "gauge.with.dots.needle.67percent"
        case .snapshot: "camera"
        case .split:    "film.stack"
        case .redact:   "eye.slash"
        }
    }
}

enum AudioTool: Int, CaseIterable {
    case compress, metadata, normalize, visualize, trim, channels, bleep

    var title: String {
        switch self {
        case .compress:  "Compress"
        case .metadata:  "Strip Metadata"
        case .normalize: "Normalize Loudness"
        case .visualize: "Waveform Image"
        case .trim:      "Trim"
        case .channels:  "Channels"
        case .bleep:     "Bleep Profanity"
        }
    }
    var caption: String {
        switch self {
        case .compress: "COMPRESS"; case .metadata: "METADATA"; case .normalize: "NORMALIZE"
        case .visualize: "VISUALIZE"; case .trim: "TRIM"; case .channels: "CHANNELS"; case .bleep: "BLEEP"
        }
    }
    var symbol: String {
        switch self {
        case .compress:  "arrow.down.right.and.arrow.up.left"
        case .metadata:  "tag.slash"
        case .normalize: "waveform"
        case .visualize: "waveform.path.ecg.rectangle"
        case .trim:      "scissors"
        case .channels:  "hifispeaker.2"
        case .bleep:     "waveform.badge.exclamationmark"
        }
    }
}

// MARK: - Worker

enum MediaWorker {
    static let accentHex = "#FF4D29"

    // Choices shown for tools that need input. Indexes are passed back as `.choice(i)`.
    static let cropChoices = ["Remove black bars", "Square 1:1", "Vertical 9:16", "Landscape 16:9", "Portrait 4:5"]
    static let speedChoices = ["0.25×  (slow motion)", "0.5×", "1.5×", "2×", "4×"]
    static let speedValues: [Double] = [0.25, 0.5, 1.5, 2, 4]
    static let snapshotChoices = ["Middle frame", "First frame", "Contact sheet (3 × 3)", "A frame every 10 seconds"]
    static let splitChoices = ["2 equal parts", "3 equal parts", "4 equal parts", "Every 1 minute", "Every 5 minutes", "Every 10 minutes"]
    static let channelChoices = ["Mono (mix down)", "Stereo (duplicate mono)", "Swap left and right", "Left channel only", "Right channel only"]

    // MARK: Probing

    struct Probe {
        var duration: Double = 0
        var videoCodec: String?
        var audioCodec: String?
        var width = 0, height = 0
        var hasVideo: Bool { videoCodec != nil }
        var hasAudio: Bool { audioCodec != nil }
    }

    static func probe(_ url: URL) throws -> Probe {
        let out = try Shell.run(try ExternalTool.ffprobe.require(), [
            "-v", "error", "-show_entries", "format=duration:stream=codec_type,codec_name,width,height,disposition",
            "-of", "json", url.path,
        ])
        var p = Probe()
        guard let json = try JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any] else { return p }
        if let f = json["format"] as? [String: Any], let d = f["duration"] as? String { p.duration = Double(d) ?? 0 }
        for s in json["streams"] as? [[String: Any]] ?? [] {
            let type = s["codec_type"] as? String, codec = s["codec_name"] as? String
            let attached = ((s["disposition"] as? [String: Any])?["attached_pic"] as? Int) == 1
            if type == "video", p.videoCodec == nil, !attached {
                p.videoCodec = codec
                p.width = s["width"] as? Int ?? 0; p.height = s["height"] as? Int ?? 0
            }
            if type == "audio", p.audioCodec == nil { p.audioCodec = codec }
        }
        return p
    }

    /// Runs ffmpeg, streaming its `-progress` output into the current Job's progress.
    /// Expected length: the `-t` value if given, else the first input's duration (or `expected`).
    private static func ffmpeg(_ args: [String], expected: Double? = nil) throws {
        var total = expected ?? 0
        if total <= 0, let t = args.firstIndex(of: "-t"), t + 1 < args.count { total = Double(args[t + 1]) ?? 0 }
        if total <= 0, let i = args.firstIndex(of: "-i"), i + 1 < args.count {
            total = (try? probe(URL(fileURLWithPath: args[i + 1])).duration) ?? 0
        }
        let job = Job.current
        try Shell.run(try ExternalTool.ffmpeg.require(),
                      ["-hide_banner", "-nostdin", "-loglevel", "error", "-n", "-progress", "pipe:1", "-nostats"] + args,
                      onLine: { line in
                          guard total > 0, line.hasPrefix("out_time_us="), let us = Double(line.dropFirst(12)) else { return }
                          job?.report(us / 1_000_000 / total)
                      })
    }

    /// Runs ffmpeg into `out`, removing a half-written file on failure.
    private static func ffmpeg(_ args: [String], out: URL, expected: Double? = nil) throws {
        do { try ffmpeg(args + [out.path], expected: expected) }
        catch { try? FileManager.default.removeItem(at: out); throw error }
    }

    private static let h264 = ["-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p"]

    // MARK: Convert

    static func convert(_ files: [URL], to format: MediaFormat) throws -> WorkResult {
        var outputs: [URL] = []
        for url in files {
            if MediaFormat(ext: url.pathExtension) == format { continue }
            outputs.append(try convert(url, to: format))
        }
        guard !outputs.isEmpty else { return WorkResult(message: "Already \(format.label)") }
        let what = outputs.count == 1 ? "“\(outputs[0].lastPathComponent)”" : "\(outputs.count) files"
        return WorkResult(message: "Saved \(what)", outputs: outputs)
    }

    private static func convert(_ url: URL, to format: MediaFormat) throws -> URL {
        let p = try probe(url)
        let out = FileOps.sibling(url, ext: format.ext)
        let input = ["-i", url.path]

        if format.isAudio {
            guard p.hasAudio else { throw WorkError("“\(url.lastPathComponent)” has no audio") }
            try ffmpeg(input + ["-vn", "-map_metadata", "0"] + format.audioArgs(), out: out)
            return out
        }
        guard p.hasVideo else { throw WorkError("“\(url.lastPathComponent)” has no video") }

        switch format {
        case .mkv:
            try ffmpeg(input + ["-map", "0", "-c", "copy"], out: out)
        case .mp4, .mov:
            // Rewrap without re-encoding when the codecs already fit; otherwise encode H.264/AAC.
            let videoOK = ["h264", "hevc"].contains(p.videoCodec ?? "")
            let audioOK = p.audioCodec == nil || ["aac", "alac", "mp3"].contains(p.audioCodec!)
            if videoOK && audioOK {
                try ffmpeg(input + ["-map", "0:v:0", "-map", "0:a?", "-c", "copy", "-movflags", "+faststart",
                                    "-tag:v", p.videoCodec == "hevc" ? "hvc1" : "avc1"], out: out)
            } else {
                try ffmpeg(input + ["-map", "0:v:0", "-map", "0:a?"] + h264 + format.audioArgs() + ["-movflags", "+faststart"], out: out)
            }
        case .webm:
            try ffmpeg(input + ["-map", "0:v:0", "-map", "0:a?", "-c:v", "libvpx-vp9", "-crf", "32", "-b:v", "0",
                                "-row-mt", "1", "-deadline", "good", "-cpu-used", "4"] + format.audioArgs(), out: out)
        case .avi:
            try ffmpeg(input + ["-map", "0:v:0", "-map", "0:a?", "-c:v", "mpeg4", "-q:v", "3"] + format.audioArgs(), out: out)
        case .wmv:
            try ffmpeg(input + ["-map", "0:v:0", "-map", "0:a?", "-c:v", "wmv2", "-q:v", "3"] + format.audioArgs(), out: out)
        case .gif:
            let filter = "fps=12,scale='min(640,iw)':-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4"
            try ffmpeg(input + ["-filter_complex", filter, "-loop", "0"], out: out)
        default:
            throw WorkError("Unsupported format")
        }
        return out
    }

    // MARK: Video tools

    static func run(_ tool: VideoTool, files: [URL], options: ActionOptions) throws -> WorkResult {
        if tool == .compress { return try compressVideos(files) }
        var outputs: [URL] = []
        for url in files {
            let p = try probe(url)
            guard p.hasVideo else { throw WorkError("“\(url.lastPathComponent)” has no video") }
            outputs.append(try runVideo(tool, url: url, probe: p, options: options))
        }
        let name = files.count == 1 ? "“\(files[0].deletingPathExtension().lastPathComponent)”" : "\(files.count) videos"
        let verb: String
        switch tool {
        case .metadata: verb = "Removed metadata from"
        case .mute:     verb = "Removed audio from"
        case .trim:     verb = "Trimmed"
        case .crop:     verb = "Cropped"
        case .speed:    verb = "Changed speed of"
        case .snapshot: verb = "Captured frames from"
        case .split:    verb = "Split"
        case .redact:   verb = "Blurred faces in"
        case .compress: verb = "Compressed"
        }
        return WorkResult(message: "\(verb) \(name)", outputs: outputs)
    }

    private static func compressVideos(_ files: [URL]) throws -> WorkResult {
        var before: Int64 = 0, after: Int64 = 0
        var outputs: [URL] = []
        for url in files {
            let p = try probe(url)
            let out = FileOps.sibling(url, suffix: "compressed", ext: "mp4")
            let edge = Prefs.videoMaxEdge
            let scale = edge > 0 && max(p.width, p.height) > edge
                ? ["-vf", "scale='if(gt(iw,ih),min(\(edge),iw),-2)':'if(gt(iw,ih),-2,min(\(edge),ih))'"] : []
            try ffmpeg(["-i", url.path, "-map", "0:v:0", "-map", "0:a?", "-c:v", "libx264", "-preset", "medium",
                        "-crf", String(Prefs.videoCompression.videoCRF), "-pix_fmt", "yuv420p"] + scale + ["-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart"],
                       out: out)
            let b = FileOps.size(url), a = FileOps.size(out)
            if a >= b { try? FileManager.default.removeItem(at: out); continue }
            before += b; after += a; outputs.append(out)
        }
        return sizeReport(before, after, outputs)
    }

    private static func runVideo(_ tool: VideoTool, url: URL, probe p: Probe, options: ActionOptions) throws -> URL {
        let input = ["-i", url.path]
        switch tool {
        case .metadata:
            let out = FileOps.sibling(url, suffix: "no metadata")
            try ffmpeg(input + ["-map", "0", "-map_metadata", "-1", "-map_chapters", "-1", "-c", "copy"], out: out)
            return out

        case .mute:
            guard p.hasAudio else { throw WorkError("“\(url.lastPathComponent)” is already silent") }
            let out = FileOps.sibling(url, suffix: "muted")
            try ffmpeg(input + ["-map", "0", "-map", "-0:a", "-c", "copy"], out: out)
            return out

        case .trim:
            guard case .range(let s, let e) = options else { throw WorkError("No range given") }
            let out = FileOps.sibling(url, suffix: "trimmed", ext: "mp4")
            try ffmpeg(["-ss", String(s), "-i", url.path, "-t", String(e - s), "-map", "0:v:0", "-map", "0:a?"]
                       + h264 + ["-crf", "18", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"], out: out)
            return out

        case .crop:
            guard case .choice(let c) = options else { throw WorkError("No crop chosen") }
            let filter: String
            switch c {
            case 0:
                guard let detected = try detectBlackBars(url, duration: p.duration) else {
                    throw WorkError("No black bars found")
                }
                filter = detected
            case 1: filter = centreCrop(1, 1)
            case 2: filter = centreCrop(9, 16)
            case 3: filter = centreCrop(16, 9)
            default: filter = centreCrop(4, 5)
            }
            let out = FileOps.sibling(url, suffix: "cropped", ext: "mp4")
            try ffmpeg(input + ["-map", "0:v:0", "-map", "0:a?", "-vf", filter] + h264 + ["-c:a", "copy", "-movflags", "+faststart"],
                       out: out)
            return out

        case .speed:
            guard case .choice(let c) = options else { throw WorkError("No speed chosen") }
            let s = speedValues[c]
            let out = FileOps.sibling(url, suffix: "\(s.formatted())×", ext: "mp4")
            var args = input + ["-map", "0:v:0", "-filter:v", "setpts=PTS/\(s)"] + h264
            if p.hasAudio { args += ["-map", "0:a:0", "-filter:a", atempoChain(s), "-c:a", "aac", "-b:a", "192k"] }
            try ffmpeg(args + ["-movflags", "+faststart"], out: out, expected: p.duration / s)
            return out

        case .snapshot:
            guard case .choice(let c) = options else { throw WorkError("No snapshot chosen") }
            switch c {
            case 0, 1:
                let t = c == 0 ? p.duration / 2 : 0
                let out = FileOps.sibling(url, suffix: c == 0 ? "frame" : "first frame", ext: "png")
                try ffmpeg(["-ss", String(t), "-i", url.path, "-frames:v", "1"], out: out)
                return out
            case 2:
                let out = FileOps.sibling(url, suffix: "contact sheet", ext: "jpg")
                let rate = 9.0 / max(p.duration, 1)
                try ffmpeg(input + ["-vf", "fps=\(rate),scale=480:-2,tile=3x3:padding=6:margin=6:color=white",
                                    "-frames:v", "1", "-q:v", "3"], out: out)
                return out
            default:
                let folder = try FileOps.siblingFolder(url, "Frames")
                try ffmpeg(input + ["-vf", "fps=1/10"], out: folder.appendingPathComponent("frame %03d.png"))
                return folder
            }

        case .split:
            guard case .choice(let c) = options else { throw WorkError("No split chosen") }
            let seconds: Double = c < 3 ? p.duration / Double(c + 2) : [60, 300, 600][c - 3]
            let folder = try FileOps.siblingFolder(url, "Parts")
            let base = url.deletingPathExtension().lastPathComponent
            try ffmpeg(input + ["-map", "0:v:0", "-map", "0:a?"] + h264
                       + ["-force_key_frames", "expr:gte(t,n_forced*\(seconds))", "-c:a", "aac", "-b:a", "192k",
                          "-f", "segment", "-segment_time", String(seconds), "-segment_time_delta", "0.05", "-reset_timestamps", "1"],
                       out: folder.appendingPathComponent("\(base) – part %02d.mp4"))
            return folder

        case .redact:
            return try blurFacesInVideo(url, hasAudio: p.hasAudio)

        case .compress:
            fatalError("handled in compressVideos")
        }
    }

    private static func centreCrop(_ w: Int, _ h: Int) -> String {
        let r = "\(w)/\(h)"
        return "crop='trunc(if(gt(iw/ih,\(r)),ih*\(r),iw)/2)*2':'trunc(if(gt(iw/ih,\(r)),ih,iw/(\(r)))/2)*2'"
    }

    private static func detectBlackBars(_ url: URL, duration: Double) throws -> String? {
        let start = String(min(duration * 0.1, 60))
        let log = try Shell.runCapturingStderr(try ExternalTool.ffmpeg.require(), [
            "-hide_banner", "-nostdin", "-ss", start, "-i", url.path, "-t", "20",
            "-vf", "cropdetect=limit=24:round=2", "-f", "null", "-",
        ])
        guard let range = log.range(of: "crop=[0-9]+:[0-9]+:[0-9]+:[0-9]+", options: [.regularExpression, .backwards])
        else { return nil }
        let crop = String(log[range])
        // "crop=W:H:0:0" with full size means nothing to remove — compared by the caller via probe size.
        let nums = crop.dropFirst(5).split(separator: ":").compactMap { Int($0) }
        if nums.count == 4, nums[2] == 0, nums[3] == 0 { return nil }
        return crop
    }

    /// atempo accepts 0.5…2 per filter, so chain them for bigger changes.
    private static func atempoChain(_ speed: Double) -> String {
        var s = speed, parts: [String] = []
        while s > 2 { parts.append("atempo=2"); s /= 2 }
        while s < 0.5 { parts.append("atempo=0.5"); s /= 0.5 }
        parts.append("atempo=\(s)")
        return parts.joined(separator: ",")
    }

    // MARK: Face blur (Vision per frame)

    private static func blurFacesInVideo(_ url: URL, hasAudio: Bool) throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { throw WorkError("No video track") }
        let composition = AVMutableVideoComposition(propertiesOf: asset) // applies rotation → upright frames
        let size = composition.renderSize
        let w = Int(size.width) / 2 * 2, h = Int(size.height) / 2 * 2

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.videoComposition = composition
        output.alwaysCopiesSampleData = false
        reader.add(output)

        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let videoOnly = tmp.appendingPathComponent("video.mp4")
        let writer = try AVAssetWriter(outputURL: videoOnly, fileType: .mp4)
        let bitrate = max(Int(track.estimatedDataRate), 6_000_000)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        guard writer.startWriting(), reader.startReading() else {
            throw WorkError(writer.error?.localizedDescription ?? reader.error?.localizedDescription ?? "Couldn't read video")
        }
        writer.startSession(atSourceTime: .zero)

        let ci = CIContext()
        var boxes: [CGRect] = []
        var frame = 0, framesWithFaces = 0
        let totalFrames = max(1, CMTimeGetSeconds(asset.duration) * Double(track.nominalFrameRate))
        while let sample = output.copyNextSampleBuffer() {
            if Job.current?.isCancelled == true { reader.cancelReading(); writer.cancelWriting(); throw CancelledError() }
            Job.current?.report(Double(frame) / totalFrames)
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            let image = CIImage(cvPixelBuffer: buffer)
            if frame % 3 == 0 { // detect on every 3rd frame, reuse boxes in between
                let request = VNDetectFaceRectanglesRequest()
                try? VNImageRequestHandler(cvPixelBuffer: buffer).perform([request])
                boxes = (request.results ?? []).map {
                    VNImageRectForNormalizedRect($0.boundingBox, Int(image.extent.width), Int(image.extent.height))
                }
            }
            if !boxes.isEmpty { framesWithFaces += 1 }
            let redacted = ImageWorker.pixelate(image, regions: boxes)

            while !input.isReadyForMoreMediaData { usleep(2_000) }
            var outBuffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outBuffer) == kCVReturnSuccess, let outBuffer
            else { throw WorkError("Out of memory") }
            ci.render(redacted, to: outBuffer)
            adaptor.append(outBuffer, withPresentationTime: time)
            frame += 1
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        guard writer.status == .completed else { throw WorkError(writer.error?.localizedDescription ?? "Couldn't write video") }
        guard framesWithFaces > 0 else { throw WorkError("No faces found") }

        let out = FileOps.sibling(url, suffix: "faces blurred", ext: "mp4")
        if hasAudio {
            try ffmpeg(["-i", videoOnly.path, "-i", url.path, "-map", "0:v:0", "-map", "1:a:0", "-c:v", "copy",
                        "-c:a", "aac", "-b:a", "192k", "-shortest", "-movflags", "+faststart"], out: out)
        } else {
            try FileManager.default.moveItem(at: videoOnly, to: out)
        }
        return out
    }

    // MARK: Audio tools

    static func run(_ tool: AudioTool, files: [URL], options: ActionOptions) throws -> WorkResult {
        if tool == .compress { return try compressAudio(files) }
        var outputs: [URL] = []
        var notes: [String] = []
        for url in files {
            let p = try probe(url)
            guard p.hasAudio else { throw WorkError("“\(url.lastPathComponent)” has no audio") }
            let (out, note) = try runAudio(tool, url: url, probe: p, options: options)
            outputs.append(out)
            if let note { notes.append(note) }
        }
        let name = files.count == 1 ? "“\(files[0].deletingPathExtension().lastPathComponent)”" : "\(files.count) files"
        let verb: String
        switch tool {
        case .metadata:  verb = "Removed metadata from"
        case .normalize: verb = "Normalized"
        case .visualize: verb = "Drew waveform of"
        case .trim:      verb = "Trimmed"
        case .channels:  verb = "Remixed"
        case .bleep:     verb = notes.first ?? "Bleeped"
        case .compress:  verb = "Compressed"
        }
        return WorkResult(message: tool == .bleep && files.count == 1 ? verb : "\(verb) \(name)", outputs: outputs)
    }

    /// Format to write when processing `url` "in place" (unknown containers become M4A).
    private static func sameFormat(_ url: URL) -> MediaFormat {
        let f = MediaFormat(ext: url.pathExtension) ?? .m4a
        return f.isAudio ? f : .m4a
    }

    private static func compressAudio(_ files: [URL]) throws -> WorkResult {
        var before: Int64 = 0, after: Int64 = 0
        var outputs: [URL] = []
        for url in files {
            var f = sameFormat(url)
            var bitrate = "\(Prefs.audioBitrate)k"
            switch f {
            case .wav, .aiff, .flac: f = .m4a; bitrate = "160k" // lossless → good AAC
            case .opus: bitrate = "\(max(Prefs.audioBitrate * 2 / 3, 32))k" // Opus sounds as good at ~⅔ the bitrate
            default: break
            }
            let out = FileOps.sibling(url, suffix: "compressed", ext: f.ext)
            try ffmpeg(["-i", url.path, "-vn", "-map_metadata", "0"] + f.audioArgs(bitrate: bitrate), out: out)
            let b = FileOps.size(url), a = FileOps.size(out)
            if a >= b { try? FileManager.default.removeItem(at: out); continue }
            before += b; after += a; outputs.append(out)
        }
        return sizeReport(before, after, outputs)
    }

    private static func runAudio(_ tool: AudioTool, url: URL, probe p: Probe, options: ActionOptions) throws -> (URL, String?) {
        let f = sameFormat(url)
        let input = ["-i", url.path]
        switch tool {
        case .metadata:
            let out = FileOps.sibling(url, suffix: "no metadata")
            try ffmpeg(input + ["-map", "0:a", "-map_metadata", "-1", "-c", "copy"], out: out)
            return (out, nil)

        case .normalize:
            let out = FileOps.sibling(url, suffix: "normalized", ext: f.ext)
            try ffmpeg(input + ["-vn", "-af", "loudnorm=I=-16:TP=-1.5:LRA=11", "-ar", "48000"] + f.audioArgs(), out: out)
            return (out, nil)

        case .visualize:
            let out = FileOps.sibling(url, suffix: "waveform", ext: "png")
            try ffmpeg(input + ["-filter_complex",
                                "aformat=channel_layouts=mono,showwavespic=s=2400x600:colors=\(accentHex)",
                                "-frames:v", "1"], out: out)
            return (out, nil)

        case .trim:
            guard case .range(let s, let e) = options else { throw WorkError("No range given") }
            let out = FileOps.sibling(url, suffix: "trimmed", ext: f.ext)
            try ffmpeg(["-ss", String(s), "-i", url.path, "-t", String(e - s), "-vn"] + f.audioArgs(), out: out)
            return (out, nil)

        case .channels:
            guard case .choice(let c) = options else { throw WorkError("No option chosen") }
            let (filter, suffix): (String, String) = [
                ("pan=mono|c0=0.5*c0+0.5*c1", "mono"),
                ("pan=stereo|c0=c0|c1=c0", "stereo"),
                ("pan=stereo|c0=c1|c1=c0", "swapped"),
                ("pan=mono|c0=c0", "left"),
                ("pan=mono|c0=c1", "right"),
            ][c]
            if p.audioCodec != nil, c != 1, try channelCount(url) < 2 { throw WorkError("That file is already mono") }
            let out = FileOps.sibling(url, suffix: suffix, ext: f.ext)
            var enc = f.audioArgs()
            if let i = enc.firstIndex(of: "-ac") { enc.removeSubrange(i...i + 1) } // the filter sets the layout
            try ffmpeg(input + ["-vn", "-af", filter] + enc, out: out)
            return (out, nil)

        case .bleep:
            return try bleep(url, format: f, duration: p.duration)

        case .compress:
            fatalError("handled in compressAudio")
        }
    }

    private static func channelCount(_ url: URL) throws -> Int {
        let out = try Shell.run(try ExternalTool.ffprobe.require(), [
            "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=channels", "-of", "csv=p=0", url.path,
        ])
        return Int(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 2
    }

    // MARK: Bleep (on-device speech recognition)

    private static let profanity: Set<String> = [
        "fuck", "fucking", "fucked", "fucker", "motherfucker", "shit", "shitty", "bullshit", "bitch", "bitches",
        "asshole", "ass", "bastard", "cunt", "dick", "dickhead", "cock", "pussy", "piss", "pissed", "slut",
        "whore", "damn", "goddamn", "crap", "prick", "twat", "wanker", "bollocks",
    ]

    private static func isProfane(_ word: String) -> Bool {
        let w = word.lowercased().trimmingCharacters(in: .punctuationCharacters.subtracting(CharacterSet(charactersIn: "*")))
        if w.contains("*") { return true } // the recognizer masks profanity as "f***"
        if profanity.contains(w) { return true }
        return ["fuck", "shit", "cunt"].contains { w.contains($0) }
    }

    /// On-device speech-to-text for any audio/video file. Asks for Speech Recognition permission once.
    static func transcribe(_ url: URL, duration: Double? = nil) throws -> [SFTranscriptionSegment] {
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            let s = DispatchSemaphore(value: 0)
            SFSpeechRecognizer.requestAuthorization { status = $0; s.signal() }
            s.wait()
        }
        guard status == .authorized else {
            throw WorkError("Allow Speech Recognition for Rondel in Privacy settings")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            throw WorkError("Speech recognition isn't available")
        }
        recognizer.queue = OperationQueue()
        let length = try duration ?? probe(url).duration

        // Recognizer reads what AVFoundation reads; hand it a temp M4A to be safe.
        let tmp = FileOps.tempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let speech = tmp.appendingPathComponent("speech.m4a")
        try ffmpeg(["-i", url.path, "-vn", "-ac", "1", "-ar", "16000", "-c:a", "aac", "-b:a", "64k"], out: speech)

        let request = SFSpeechURLRecognitionRequest(url: speech)
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        Log.write("speech: on-device=\(recognizer.supportsOnDeviceRecognition)")
        request.addsPunctuation = true

        var segments: [SFTranscriptionSegment] = []
        var failure: Error?
        let done = DispatchSemaphore(value: 0)
        let job = Job.current
        let task = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                if let last = result.bestTranscription.segments.last, length > 0 {
                    job?.report((last.timestamp + last.duration) / length)
                }
                if result.isFinal { segments = result.bestTranscription.segments; done.signal() }
            } else if let error { failure = error; done.signal() }
        }
        let deadline = Date().addingTimeInterval(max(120, length * 2))
        while done.wait(timeout: .now() + 0.25) == .timedOut {
            if job?.isCancelled == true { task.cancel(); throw CancelledError() }
            if Date() > deadline { task.cancel(); throw WorkError("Speech recognition timed out") }
        }
        if let failure, segments.isEmpty { throw WorkError("Couldn't transcribe: \(failure.localizedDescription)") }
        return segments
    }

    private static func bleep(_ url: URL, format: MediaFormat, duration: Double) throws -> (URL, String?) {
        let segments = try transcribe(url, duration: duration)
        let hits = segments.filter { isProfane($0.substring) }
        guard !hits.isEmpty else { throw WorkError("No profanity found") }

        let windows = hits.map { "between(t,\(max(0, $0.timestamp - 0.05)),\($0.timestamp + max($0.duration, 0.25) + 0.05))" }
            .joined(separator: "+")
        let filter = "[0:a]volume=0:enable='\(windows)'[m];"
            + "sine=frequency=1000:sample_rate=48000:duration=\(duration + 1),volume=0.3,volume=0:enable='not(\(windows))'[s];"
            + "[m][s]amix=inputs=2:duration=first:normalize=0[out]"
        let out = FileOps.sibling(url, suffix: "bleeped", ext: format.ext)
        try ffmpeg(["-i", url.path, "-filter_complex", filter, "-map", "[out]"] + format.audioArgs(), out: out)
        return (out, "Bleeped \(hits.count) word\(hits.count == 1 ? "" : "s")")
    }

    // MARK: Helpers

    private static func sizeReport(_ before: Int64, _ after: Int64, _ outputs: [URL]) -> WorkResult {
        guard !outputs.isEmpty else { return WorkResult(message: "Already as small as it gets") }
        let fmt = ByteCountFormatter()
        let pct = Int((1 - Double(after) / Double(max(before, 1))) * 100)
        return WorkResult(message: "\(fmt.string(fromByteCount: before)) → \(fmt.string(fromByteCount: after))  (−\(pct)%)",
                          outputs: outputs)
    }
}
