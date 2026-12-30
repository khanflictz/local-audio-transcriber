import Darwin
import Foundation

func errLine(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
let usage = """
    Local Audio Transcriber \(appVersion) • macOS
      LocalAudioTranscriber [--data DIR] run [--mode both|transcribe|translate] [--model large-v3|small]
                            [--language auto|mixed|ur|hi|ar|en|...] [--preset Standard|Enhanced|Maximum]
                            [--dakhni] [--original] [--cpu] [--offline] [--force] [--] FILE ...
      LocalAudioTranscriber [--data DIR] latest | list | diagnose | repair
    --data DIR keeps results, models and settings in one separate folder. Without a command it opens the window.
    --root PATH selects another results folder. --isolated PATH moves only the lock and temporary files.
    --offline never downloads models. Models are stored in ~/Library/Application Support/LocalAudioTranscriber/Models.
    """
func runCLI(_ args: [String]) throws -> Int32 {
    guard let command = args.first else {
        print(usage)
        return 0
    }
    if ["-h", "help", "--help"].contains(command) {
        print(usage)
        return 0
    }
    var o = Options()
    var paths = [URL]()
    var pos = 1
    var filesOnly = false
    func val() throws -> String {
        guard pos < args.count else { throw Failure("Missing value\n" + usage) }
        defer { pos += 1 }
        return args[pos]
    }
    while pos < args.count {
        let a = try val()
        if filesOnly {
            paths.append(URL(fileURLWithPath: a))
            continue
        }
        switch a {
        case "--": filesOnly = true
        case "--root": o.root = URL(fileURLWithPath: try val(), isDirectory: true)
        case "--isolated": o.workspace = URL(fileURLWithPath: try val())
        case "--preset":
            o.preset = try val()
            guard ["Standard", "Enhanced", "Maximum"].contains(o.preset) else { throw Failure(usage) }
        case "--dakhni": o.dakhni = true
        case "--original": o.original = true
        case "--cpu": o.cpu = true
        case "--force": o.force = true
        case "--offline": o.offline = true
        case "--mode":
            guard let mode = Mode(rawValue: try val()) else { throw Failure(usage) }
            o.mode = mode
        case "--model":
            guard let model = Model(rawValue: try val()) else { throw Failure(usage) }
            o.model = model
        case "--language":
            o.language = try val()
            guard langs.contains(where: { $0.0 == o.language }) else { throw Failure("Choose " + langs.map { $0.0 }.joined(separator: ", ")) }
        default:
            if a.hasPrefix("-") { throw Failure(usage) }
            paths.append(URL(fileURLWithPath: a))
        }
    }
    let stop = Stop()
    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    let signals = [SIGINT, SIGTERM].map { s -> DispatchSourceSignal in
        let source = DispatchSource.makeSignalSource(signal: s, queue: .global())
        source.setEventHandler { stop.cancel() }
        source.resume()
        return source
    }
    defer { for s in signals { s.cancel() } }
    let engine = Engine(o, stop, progress: { e in errLine(e.label + (e.fraction.map { " \(Int($0*100))%" } ?? "") + " " + e.eta) })
    switch command {
    case "list", "latest":
        let url = command == "latest" ? o.latest : o.index
        if exists(url) {
            FileHandle.standardOutput.write(try Data(contentsOf: url))
            print("")
        } else {
            print("[]")
        }
    case "diagnose", "repair": print(try engine.diagnostics(repair: command == "repair"))
    case "run":
        guard !paths.isEmpty else { throw Failure(usage) }
        var failed = false
        for p in paths {
            do {
                let row = try engine.process(p)
                let e = JSONEncoder()
                e.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
                FileHandle.standardOutput.write(try e.encode(row) + Data([10]))
            } catch is CancellationError { return 130 } catch {
                errLine("\(p.lastPathComponent) · \(error.localizedDescription)")
                failed = true
            }
        }
        if failed { return 1 }
    default: throw Failure(usage)
    }
    return 0
}
