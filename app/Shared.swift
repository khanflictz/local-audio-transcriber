import AVFoundation
import CryptoKit
import Darwin
import Foundation
import Metal

let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser
let resources = Bundle.main.resourceURL ?? URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let worker = resources.appendingPathComponent("whisper-cli")
let appVersion = "1.6.0"
let langs = [
    ("auto", "Automatic"), ("mixed", "Mixed languages"), ("ur", "Urdu"), ("hi", "Hindi"), ("ar", "Arabic"), ("en", "English"), ("id", "Indonesian"),
    ("pa", "Punjabi"), ("bn", "Bengali"), ("fa", "Persian"), ("fr", "French"), ("de", "German"), ("es", "Spanish"), ("it", "Italian"), ("zh", "Chinese"),
    ("ja", "Japanese"), ("ko", "Korean"), ("pt", "Portuguese"), ("ru", "Russian"), ("tr", "Turkish"), ("ta", "Tamil"), ("te", "Telugu"), ("gu", "Gujarati"),
    ("mr", "Marathi"), ("ms", "Malay"),
]
let accepted = Set(
    "mp3 m4a wav aac opus ogg oga mp4 m4v webm mkv avi mov flac aiff aif wma amr caf m4b mpeg mpg 3gp 3gpp ogv alac aifc mts m2ts ts wv mp2 ac3 mka".split(
        separator: " "
    ).map(String.init))
func langName(_ code: String) -> String { langs.first { $0.0 == code }?.1 ?? Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code }
enum Model: String, CaseIterable, Codable {
    case large = "large-v3"
    case small = "small"
    var label: String { self == .large ? "Large V3" : "Small" }
    var filename: String { "ggml-\(rawValue).bin" }
    var bytes: Int { self == .large ? 3_095_033_483 : 487_601_967 }
    var sha: String {
        self == .large ? "64d182b440b98d5203c4f9bd541544d84c605196c4f7b845dfa11fb23594d1e2" : "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b"
    }
}
enum Mode: String, CaseIterable {
    case transcribe, translate, both
    var tasks: [String] { self == .both ? ["original", "english"] : [self == .translate ? "english" : "original"] }
}
struct Options {
    /// Set by `--data DIR`: keeps everything in one folder, away from the normal library. Used for demos and tests.
    static var data: URL?
    var preset = "Enhanced", dakhni = false, original = false
    var profile: String {
        preset + "-v16" + (dakhni ? "-Dakhni" : "") + (original && preset != "Standard" ? "-Original" : "")
    }
    var workspace: URL?

    var root = data?.appendingPathComponent("Results", isDirectory: true) ?? home.appendingPathComponent("Documents/LocalAudioTranscriber", isDirectory: true)
    var support =
        data?.appendingPathComponent("Support", isDirectory: true)
        ?? home.appendingPathComponent("Library/Application Support/LocalAudioTranscriber", isDirectory: true)
    var model = Model.large, mode = Mode.both, language = "auto", force = false, cpu = false, offline = false
    var models: URL { support.appendingPathComponent("Models") }
    var index: URL { root.appendingPathComponent("master-index.json") }
    var latest: URL { root.appendingPathComponent("latest-results.json") }
    var log: URL { root.appendingPathComponent("Logs/processing.log") }
    var records: URL { root.appendingPathComponent("Recordings") }
    var scratch: URL { (workspace ?? support).appendingPathComponent("Working") }
}
struct Failure: LocalizedError {
    var message: String
    init(_ text: String) { message = text }
    var errorDescription: String? { message }
}
func exists(_ path: URL) -> Bool { fm.fileExists(atPath: path.path) }
// NSURL resource values cache file sizes on background threads. Transfers need a fresh stat.
func length(_ url: URL) -> Int {
    var info = stat()
    return stat(url.path, &info) == 0 ? Int(info.st_size) : 0
}
func folder(_ path: URL) throws { try fm.createDirectory(at: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
func save(_ s: String, _ url: URL) throws { try Data(s.utf8).write(to: url, options: .atomic) }
func encoded<T: Encodable>(_ value: T) throws -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try e.encode(value)
}
func saveJSON<T: Encodable>(_ value: T, _ url: URL) throws { try encoded(value).write(to: url, options: .atomic) }
func readJSON<T: Decodable>(_ url: URL) -> T? { try? JSONDecoder().decode(T.self, from: Data(contentsOf: url)) }
func now() -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.string(from: Date())
}
func readText(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
func timestamp(_ ms: Int, srt: Bool = false) -> String {
    String(format: "%02d:%02d:%02d%@%03d", ms / 3_600_000, ms / 60000 % 60, ms / 1000 % 60, srt ? "," : ".", ms % 1000)
}
func interval(_ s: Double) -> String {
    let t = Int(max(0, s.rounded()))
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}
func hex(_ d: SHA256.Digest) -> String { d.map { String(format: "%02x", $0) }.joined() }
func sha256(_ file: URL, check: () throws -> Void = {}) throws -> String {
    let f = try FileHandle(forReadingFrom: file)
    defer { try? f.close() }
    var h = SHA256()
    while let d = try f.read(upToCount: 4 * 1024 * 1024), !d.isEmpty {
        try check()
        h.update(data: d)
    }
    return hex(h.finalize())
}
func cleanName(_ url: URL) -> String {
    let name = url.deletingPathExtension().lastPathComponent.components(separatedBy: CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:")))
        .joined(separator: " ").trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
    var result = ""
    for ch in name {
        if (result + String(ch)).utf8.count > 116 { break }
        result.append(ch)
    }
    return result.isEmpty ? "Recording" : result
}
struct OutputFiles: Codable {
    var text: String, timestamped: String, srt: String, json: String, sha256: [String: String], device: String, completed: String, language: String
}
struct Entry: Codable, Identifiable {
    var id: String, name: String, sha256: String, sizeBytes: Int, durationSeconds: Double, source: String, folder: String
    var model: String, modelSHA256: String, requestedLanguage: String, language: String, created: String, updated: String
    var outputs: [String: OutputFiles], aliases: [String], engine = "whisper.cpp 1.7.5 · Local Audio Transcriber \(appVersion)", sampleRate = 16000
    var profile: String?
    var dir: URL { URL(fileURLWithPath: folder, isDirectory: true) }
    var metadata: URL { dir.appendingPathComponent("metadata.json") }
}
struct Segment: Codable {
    var startMs: Int, endMs: Int, text: String
    var confidence: Double?, flags: [String]?
}
struct Document: Codable {
    var recording: String, sourceSHA256: String, task: String, language: String, requestedLanguage: String, model: String, segments: [Segment]
}
struct RawDecode: Decodable {
    struct Result: Decodable { var language: String }
    struct Span: Decodable {
        struct Offsets: Decodable { var from: Int, to: Int }
        struct Token: Decodable {
            var p: Double?
            var id: Int?
        }
        var offsets: Offsets, text: String
        var tokens: [Token]?
    }
    var result: Result, transcription: [Span]
}
struct ProgressEvent {
    var label: String
    var fraction: Double?
    var eta: String = ""
}
final class Stop {
    private let lock = NSLock()
    private var stopped = false
    func cancel() {
        lock.lock()
        stopped = true
        lock.unlock()
    }
    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }
    func check() throws { if isCancelled { throw CancellationError() } }
}
let ffmpegPaths = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/opt/homebrew/opt/ffmpeg/bin/ffmpeg", "/opt/local/bin/ffmpeg"]
func ffmpegPath() -> String? { ffmpegPaths.first { fm.isExecutableFile(atPath: $0) } }
/// Homebrew's Python 3.12. NumPy is inside the app, built for exactly this version.
func pythonPath() -> String? { ["/opt/homebrew/bin/python3.12", "/usr/local/bin/python3.12"].first { fm.isExecutableFile(atPath: $0) } }
func indexEntries(_ opt: Options) -> [Entry] { readJSON(opt.index) ?? [] }

final class Engine {
    var o: Options
    let stop: Stop
    let progress: (ProgressEvent) -> Void
    let complete: (Entry) -> Void
    var logFile: URL?
    var metal: Bool
    var retrying = false
    var verified = Set<String>()
    init(_ options: Options, _ stop: Stop, progress: @escaping (ProgressEvent) -> Void, complete: @escaping (Entry) -> Void = { _ in }) {
        self.o = options
        self.stop = stop
        self.progress = progress
        self.complete = complete
        metal = !options.cpu && MTLCreateSystemDefaultDevice() != nil
    }
    func report(_ message: String, _ fraction: Double? = nil, _ eta: String = "") { progress(ProgressEvent(label: message, fraction: fraction, eta: eta)) }
    func log(_ message: String) {
        for file in [o.log, logFile].compactMap({ $0 }) {
            if !exists(file) { fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
            if let h = try? FileHandle(forWritingTo: file) {
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: Data("\(now())  \(message.replacingOccurrences(of:"\n",with:" "))\n".utf8))
                try? h.close()
            }
        }
    }
    func withLock<T>(_ body: () throws -> T) throws -> T {
        try folder(o.workspace ?? o.support)
        let fd = open((o.workspace ?? o.support).appendingPathComponent("processing.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw Failure("Cannot access Application Support. Check your Mac’s folder permissions.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure("Another transcription or repair is running. Let it finish and retry.") }
        defer { flock(fd, LOCK_UN) }
        do { for d in [o.models, o.scratch, o.root, o.records, o.log.deletingLastPathComponent()] { try folder(d) } } catch {
            throw Failure("Allow access to Documents in System Settings → Privacy & Security → Files and Folders, then retry. \(error.localizedDescription)")
        }
        // Only remove interrupted temporary work under our private, locked support directory.
        for f in (try? fm.contentsOfDirectory(at: o.scratch, includingPropertiesForKeys: nil)) ?? [] where UUID(uuidString: f.lastPathComponent) != nil {
            try? fm.removeItem(at: f)
        }
        let guide = resources.appendingPathComponent("About these files.md")
        if exists(guide) {
            let dest = o.root.appendingPathComponent("About these files.md")
            if !exists(dest) { try fm.copyItem(at: guide, to: dest) }
        }
        if !exists(o.index) || (readJSON(o.index) as [Entry]?) == nil { try rebuild() }
        if !exists(o.latest) { try saveJSON(Array(indexEntries(o).prefix(1)), o.latest) }
        return try body()
    }
    func rebuild() throws {
        var rows = [Entry]()
        for group in try fm.contentsOfDirectory(at: o.records, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles) {
            for run in (try? fm.contentsOfDirectory(at: group, includingPropertiesForKeys: [], options: .skipsHiddenFiles)) ?? [] {
                if let row: Entry = readJSON(run.appendingPathComponent("metadata.json")), row.dir.standardizedFileURL.path == run.standardizedFileURL.path,
                    !row.outputs.isEmpty
                {
                    rows.append(row)
                }
            }
        }
        try saveJSON(rows.sorted { $0.updated > $1.updated }, o.index)
    }
    // Drain stderr incrementally. Speech printed to stdout by whisper-cli is discarded.
    func execute(_ exe: String, _ args: [String], mixed: Bool = false, tick: ((String) -> Void)? = nil) throws -> (Int32, String) {
        try stop.check()
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: exe)
        proc.arguments = args
        var env = ["HOME": home.path, "PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin", "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory()]
        if o.dakhni && o.preset != "Standard" && !retrying { env["LAT_HINDI_AS_URDU"] = "1" }
        if mixed { env["LAT_REDETECT_LANGUAGE"] = "1" }
        proc.environment = env
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = pipe
        proc.standardInput = FileHandle.nullDevice
        try proc.run()
        let fh = pipe.fileHandleForReading
        let fd = fh.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var tail = ""
        var buf = [UInt8](repeating: 0, count: 16384)
        func drain() {
            while true {
                let n = read(fd, &buf, buf.count)
                if n <= 0 { break }
                tail += String(decoding: buf.prefix(n), as: UTF8.self)
                if tail.utf8.count > 32000 { tail = String(tail.suffix(14000)) }
            }
        }
        while proc.isRunning {
            if stop.isCancelled {
                proc.terminate()
                for _ in 0..<15 {
                    if !proc.isRunning { break }
                    usleep(30000)
                }
                if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
                proc.waitUntilExit()
                throw CancellationError()
            }
            drain()
            tick?(tail)
            usleep(130000)
        }
        proc.waitUntilExit()
        drain()
        try stop.check()
        if exe == worker.path {
            var usage = rusage()
            if getrusage(RUSAGE_CHILDREN, &usage) == 0 { log("Peak child RSS so far (bytes) " + String(usage.ru_maxrss)) }
        }
        return (proc.terminationStatus, tail)
    }
    func isValid(_ m: Model, _ path: URL) throws -> Bool {
        guard exists(path), length(path) > 100_000_000 else { return false }
        return try sha256(path, check: stop.check) == m.sha
    }
    func modelFile(_ m: Model) throws -> URL {
        let target = o.models.appendingPathComponent(m.filename)
        if verified.contains(m.rawValue) && exists(target) { return target }
        report("Verifying Whisper \(m.label)…")
        if try isValid(m, target) {
            verified.insert(m.rawValue)
            return target
        }
        let partial = o.models.appendingPathComponent(m.filename + ".part")
        let downloads = home.appendingPathComponent("Downloads").appendingPathComponent(m.filename)
        if exists(downloads), try isValid(m, downloads) {
            if exists(partial) { try fm.removeItem(at: partial) }
            try fm.copyItem(at: downloads, to: partial)
        } else if try !isValid(m, partial) {
            if o.offline { throw Failure("Whisper \(m.label) is missing or damaged. Run Repair while online.") }
            let address = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/" + m.filename
            var lastPercent = -1
            var lastBytes = -1
            let started = Date()
            let initial = length(partial)
            log("Downloading public model \(m.filename)")
            for attempt in 0...1 {
                try stop.check()
                if attempt == 1 && exists(partial) { try fm.removeItem(at: partial) }
                let args = [
                    "-q", "--proto", "=https", "--proto-redir", "=https", "--fail", "--location", "--silent", "--show-error", "--retry", "2",
                    "--connect-timeout", "20", "--speed-limit", "1024", "--speed-time", "75", "--continue-at", "-", "--output", partial.path, address,
                ]
                let (code, _) = try execute("/usr/bin/curl", args) { _ in
                    let bytes = length(partial)
                    let pct = min(99, 100 * bytes / m.bytes)
                    if pct != lastPercent || bytes - lastBytes > 4_000_000 {
                        lastPercent = pct
                        lastBytes = bytes
                        let elapsed = Date().timeIntervalSince(started)
                        let rate = Double(bytes - initial) / max(0.1, elapsed)
                        let eta = rate > 0 && elapsed > 8 ? "About " + interval(Double(m.bytes - bytes) / rate) + " left" : ""
                        self.report("Downloading \(m.label) · \(bytes/1_000_000) of \(m.bytes/1_000_000) MB", Double(pct) / 100, eta)
                    }
                }
                if code != 0 {
                    log("Model transfer stopped, curl code \(code)")
                    if [18, 33, 36, 22].contains(code) && attempt == 0 && length(partial) > 0 { continue }
                    throw Failure(
                        code == 23
                            ? "Insufficient disk space for the Whisper model."
                            : "Whisper \(m.label) couldn’t download. Check your connection and retry. Only public model files are downloaded. (Code \(code))")
                }
                report("Checking the \(m.label) download…")
                if try isValid(m, partial) { break }
                if attempt == 1 { throw Failure("The model failed its SHA-256 check. Use Repair to download it again.") }
            }
        }
        try stop.check()
        if exists(target) { try fm.moveItem(at: target, to: o.models.appendingPathComponent(m.filename + ".damaged-" + UUID().uuidString)) }
        try fm.moveItem(at: partial, to: target)
        verified.insert(m.rawValue)
        log("Verified SHA-256 for \(m.filename)")
        return target
    }

    func diagnostics(repair: Bool) throws -> String {
        var lines = [String]()
        try withLock {
            report("Checking the engine and audio decoder…")
            let (status, _) = try execute(worker.path, ["--help"])
            guard status == 0 else { throw Failure("The bundled engine could not start. Build and install the app again.") }
            lines.append("Whisper engine   •   Ready")
            lines.append("Processor   •   " + (MTLCreateSystemDefaultDevice()?.name ?? "CPU fallback"))
            if let ff = ffmpegPath(), try execute(ff, ["-version"]).0 == 0 {
                lines.append("FFmpeg   •   \(ff)")
            } else {
                lines.append("FFmpeg unavailable. macOS audio fallback enabled. Install FFmpeg with Homebrew for all formats.")
            }
            lines.append("Python 3.12   •   " + (pythonPath() ?? "Missing. Speech detection and Local AI need it: brew install python@3.12"))
            for model in Model.allCases {
                if repair { _ = try modelFile(model) }
                report("Checking \(model.label)…")
                let valid = try isValid(model, o.models.appendingPathComponent(model.filename))
                lines.append("\(model.label)   •   " + (valid ? "Verified with SHA-256" : "Missing or damaged. Choose Repair."))
            }
            if repair {
                try rebuild()
                try saveJSON(Array(indexEntries(o).prefix(1)), o.latest)
                log("Models and indexes repaired")
            }
            lines.append("Saved results   •   \(indexEntries(o).count)")
            lines.append(o.root.path)
            lines.append(o.models.path)
        }
        return lines.joined(separator: "\n")
    }
    func decode(_ input: URL, _ wav: URL) throws -> Double {
        report("Preparing local audio…")
        var success = false
        if let ff = ffmpegPath() {
            let args = [
                "-nostdin", "-hide_banner", "-v", "error", "-protocol_whitelist", "file", "-i", input.path, "-map", "0:a:0", "-vn", "-sn", "-dn",
                "-map_metadata", "-1", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", "-f", "wav", "-y", wav.path,
            ]
            do {
                let (code, err) = try execute(ff, args)
                success = code == 0 && length(wav) > 44
                if !success { log("FFmpeg error \(code): \(err.prefix(450))") }
            } catch is CancellationError { throw CancellationError() } catch { log("FFmpeg unavailable") }
        }
        if !success {
            if exists(wav) { try fm.removeItem(at: wav) }
            log("Trying macOS audio converter")
            let (code, _) = try execute("/usr/bin/afconvert", ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", input.path, wav.path])
            guard code == 0 else { throw Failure("No readable audio track. Check the recording plays, and run Diagnostics to check FFmpeg.") }
        }
        let file = try AVAudioFile(forReading: wav)
        let duration = Double(file.length) / file.fileFormat.sampleRate
        guard duration > 0.1 else { throw Failure("This recording is too short to transcribe.") }
        return duration
    }
    func infer(_ wav: URL, _ model: URL, _ task: String, _ base: URL, _ i: Int, _ n: Int, _ duration: Double) throws -> (RawDecode, String) {
        let action = task == "english" ? "Translating to English" : "Transcribing"
        func run(_ gpu: Bool) throws -> (Int32, String) {
            let start = Date()
            var args = [
                "-m", model.path, "-f", wav.path, "-l", o.language == "mixed" ? "auto" : o.language, "-ojf", "-osrt", "-of", base.path, "-pp", "-t", "6", "-bs",
                o.model == .large ? "5" : "2", "-bo", o.model == .large ? "5" : "2",
            ]
            if o.preset != "Standard" { args += ["-mc", "0"] }
            if o.preset == "Standard" && o.dakhni && task == "original" && !retrying {
                args += ["--prompt", "دکنی اردو، حیدرآبادی، English. نکو، کائیکو، ہاؤ، میرے کو، تیرے کو، ان کو، ابھیچ، اپن، اچ، کیا تو بھی"]
            }
            if task == "english" { args.append("-tr") }
            if gpu { args.append("-fa") }
            if !gpu { args.append("-ng") }
            let label = action + " · " + (gpu ? "Metal" : "CPU")
            report(label, Double(i) / Double(n))
            log("\(label) · \(o.model.rawValue) · \(o.language)")
            var last = 0
            return try execute(worker.path, args, mixed: o.language == "mixed" || (o.dakhni && o.language == "auto")) { s in
                guard let pos = s.range(of: "progress = ", options: .backwards), let end = s[pos.upperBound...].firstIndex(of: "%"),
                    let p = Int(s[pos.upperBound..<end].trimmingCharacters(in: .whitespaces)), p > last
                else { return }
                last = p
                let f = min(1, Double(p) / 100)
                let overall = (Double(i) + f) / Double(n)
                let remaining = Date().timeIntervalSince(start) / f * (Double(n - i) - f)
                self.report(label, overall, remaining > 1 ? "About " + interval(remaining) + " left" : "")
            }
        }
        var (code, err) = try run(metal)
        if code != 0 && metal {
            log("Metal unavailable (code \(code)). Retrying on CPU.")
            metal = false
            (code, err) = try run(false)
        }
        guard code == 0 else {
            log("Engine error \(code): \(err.suffix(600))")
            throw Failure("Whisper stopped (code \(code)). Close other large apps, run Repair, then retry.")
        }
        let device = metal && (err.contains("using Metal") || err.contains("ggml_metal") || err.contains("Metal backend")) ? "Metal" : "CPU"
        for line in err.split(separator: "\n")
        where line.contains("using Metal") || line.contains("found device") || line.contains("auto-detected language") || line.contains("language shift")
            || line.contains("total time") || line.contains("using CPU")
        { log(String(line)) }
        let raw = try readRaw(base, err)
        guard raw.transcription.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw Failure("Whisper found no usable speech. Check the recording or select a spoken language and retry.")
        }
        return (raw, device)
    }
    func publish(_ raw: RawDecode, device: String, task: String, row: Entry) throws -> OutputFiles {
        let label = task == "original" ? "Original" : "English"
        let base = cleanName(URL(fileURLWithPath: row.source)) + " — " + label
        let text = row.dir.appendingPathComponent(base + ".txt")
        let timed = row.dir.appendingPathComponent(base + " (timestamps).txt")
        let srt = row.dir.appendingPathComponent(base + ".srt")
        let json = row.dir.appendingPathComponent(base + ".json")
        let duration = max(1, Int((row.durationSeconds * 1000).rounded()))
        var segments = [Segment]()
        for (idx, item) in raw.transcription.enumerated() {
            let line = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let start = min(duration - 1, max(0, item.offsets.from))
            let end = max(start + 1, min(duration, item.offsets.to))
            segments.append(Segment(startMs: start, endMs: end, text: line, confidence: item.score, flags: raw.flags(idx)))
        }
        let doc = Document(
            recording: row.name, sourceSHA256: row.sha256, task: task, language: task == "english" ? "en" : raw.result.language,
            requestedLanguage: row.requestedLanguage, model: row.model, segments: segments)
        try save(segments.map { $0.text }.joined(separator: "\n") + "\n", text)
        try save(segments.map { "[\(timestamp($0.startMs)) – \(timestamp($0.endMs))]  \($0.text)" }.joined(separator: "\n") + "\n", timed)
        try save(
            segments.enumerated().map {
                "\($0.offset+1)\n\(timestamp($0.element.startMs,srt:true)) --> \(timestamp($0.element.endMs,srt:true))\n\($0.element.text)\n"
            }.joined(separator: "\n"), srt)
        try saveJSON(doc, json)
        var sums = [String: String]()
        for file in [text, timed, srt, json] { sums[file.lastPathComponent] = try sha256(file) }
        return OutputFiles(
            text: text.path, timestamped: timed.path, srt: srt.path, json: json.path, sha256: sums, device: device, completed: now(),
            language: raw.result.language)
    }
    func usable(_ pub: OutputFiles?) -> Bool {
        guard let pub = pub else { return false }
        for file in [pub.text, pub.timestamped, pub.srt, pub.json] {
            let url = URL(fileURLWithPath: file)
            guard length(url) > 0, let expected = pub.sha256[url.lastPathComponent], (try? sha256(url)) == expected else { return false }
        }
        return true
    }
    func commit(_ row: Entry) throws {
        try saveJSON(row, row.metadata)
        var all = indexEntries(o)
        all.removeAll { $0.id == row.id }
        all.insert(row, at: 0)
        try saveJSON(all, o.index)
        try saveJSON([row], o.latest)
        complete(row)
    }
    func process(_ input: URL) throws -> Entry {
        try withLock {
            logFile = nil
            do {
                let result = try processLocked(input)
                log("Complete · " + result.id)
                return result
            } catch is CancellationError {
                log("Cancelled")
                throw CancellationError()
            } catch {
                log("Error · " + error.localizedDescription)
                throw error
            }
        }
    }
    private func processLocked(_ input: URL) throws -> Entry {
        try stop.check()
        guard input.isFileURL, accepted.contains(input.pathExtension.lowercased()),
            (try? input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, length(input) > 0
        else { throw Failure("Choose a nonempty audio or video file saved on this Mac.") }
        report("Checking for previous results…")
        let hash = try sha256(input, check: stop.check)
        let key = hash + "-" + o.model.rawValue + "-" + o.language + "-" + o.profile
        let items = indexEntries(o)
        let saved = items.first { $0.id == key }
        let previous = saved ?? items.first { $0.sha256 == hash }
        let existing = try fm.contentsOfDirectory(at: o.records, includingPropertiesForKeys: nil).first {
            $0.lastPathComponent.hasSuffix(" · " + hash.prefix(16))
        }
        let group = previous?.dir.deletingLastPathComponent() ?? existing ?? o.records.appendingPathComponent(cleanName(input) + " · " + hash.prefix(16))
        let run = group.appendingPathComponent(o.model.rawValue + "-" + o.language + "-" + o.profile)
        try folder(run)
        logFile = run.appendingPathComponent("processing.log")
        let copy = input
        var row =
            saved
            ?? Entry(
                id: key, name: copy.lastPathComponent, sha256: hash, sizeBytes: length(copy), durationSeconds: 0, source: copy.path, folder: run.path,
                model: o.model.rawValue, modelSHA256: o.model.sha, requestedLanguage: o.language, language: o.language, created: now(), updated: now(),
                outputs: [:], aliases: [])
        row.profile = o.profile
        row.source = input.path
        if !row.aliases.contains(input.lastPathComponent) { row.aliases.append(input.lastPathComponent) }
        let needs = o.mode.tasks.filter { o.force || !usable(row.outputs[$0]) }
        if needs.isEmpty {
            report("Reusing verified results", 1)
            log("Cache hit · no inference")
            row.updated = now()
            try commit(row)
            return row
        }
        let model = try modelFile(o.model)
        let tmp = o.scratch.appendingPathComponent(UUID().uuidString)
        try folder(tmp)
        defer { try? fm.removeItem(at: tmp) }
        let wav = tmp.appendingPathComponent("audio.wav")
        row.durationSeconds = try decode(copy, wav)
        let prepared = try prepare(wav, tmp)
        for (i, task) in needs.enumerated() {
            let (raw, device) = try pipeline(prepared, wav, model, task, tmp, i, needs.count, row)
            try stop.check()
            row.outputs[task] = try publish(raw, device: device, task: task, row: row)
            row.language = raw.result.language
            row.updated = now()
            try commit(row)
            log("Saved \(task) · \(device) · \(raw.transcription.count) segments")
        }
        return row
    }
}
