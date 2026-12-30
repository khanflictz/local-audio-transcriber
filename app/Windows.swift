import Foundation

extension Engine {
    // One model load per bounded batch. Each file gets an independent decode.
    func batches(_ plan: AudioPlan, _ tmp: URL, _ model: URL, _ task: String, _ pass: Int, _ passes: Int) throws -> [Int: (RawDecode, String)] {
        let total = plan.windows.count
        let lang = o.language == "mixed" ? "auto" : o.language
        let label = task == "original" ? "Transcribing" : "Translating"
        var results = [Int: (RawDecode, String)]()
        for start in stride(from: 0, to: total, by: 32) {
            let ids = start..<min(total, start + 32)
            let folderURL = tmp.appendingPathComponent(UUID().uuidString)
            try folder(folderURL)
            defer { try? fm.removeItem(at: folderURL) }
            var args = ["-m", model.path, "-l", lang, "-mc", "0", "-t", "6", "-bs", "3", "-bo", "3", "-ojf", "-osrt", "-pp"]
            if task == "english" { args.append("-tr") }
            for id in ids {
                let r = plan.windows[id]
                let base = folderURL.appendingPathComponent("window_\(id)_end")
                let clip = base.appendingPathExtension("wav")
                try transform(plan.audio, clip, ["-ss", String(Double(r.lowerBound) / 1000), "-t", String(Double(r.count) / 1000)])
                args += ["-f", clip.path, "-of", base.path]
            }
            func run() throws -> (Int32, String) {
                var current = start - 1
                let mode = metal ? "Metal" : "CPU"
                log(label + " · " + mode + " · " + lang + " · beam 3 · context 0")
                return try execute(worker.path, args + [metal ? "-fa" : "-ng"]) { tail in
                    guard let pos = tail.range(of: "window_", options: .backwards),
                        let idx = Int(tail[pos.upperBound...].prefix(while: { $0.isNumber })), idx > current
                    else { return }
                    current = idx
                    self.report("\(label) · \(mode) · \(idx+1)/\(total)", (Double(pass) + Double(idx) / Double(total)) / Double(passes))
                }
            }
            var (rc, logText) = try run()
            if rc != 0 && metal {
                metal = false
                (rc, logText) = try run()
            }
            guard rc == 0 else { throw Failure("Speech window decoding failed. Try Standard.") }
            let device = metal && (logText.contains("ggml_metal") || logText.contains("using Metal")) ? "Metal" : "CPU"
            for line in logText.split(separator: "\n")
            where line.contains("total time") || line.contains("auto-detected") || line.contains("Dakhni:") || line.contains("found device") {
                log(String(line))
            }
            for id in ids {
                let base = folderURL.appendingPathComponent("window_\(id)_end")
                do { results[id] = (try readRaw(base, ""), device) } catch let e as Failure where e.message.hasPrefix("No speech") {
                    results[id] = (RawDecode(result: .init(language: "und"), transcription: []), device)
                }
            }
        }
        return results
    }
}
