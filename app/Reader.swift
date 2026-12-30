import Foundation

extension Engine {
    // whisper.cpp 1.7 may emit malformed UTF-8 for a token split across scripts,
    // or raw control characters in JSON strings. Preserve readable text and mark gaps.
    func readRaw(_ base: URL, _ diagnostics: String) throws -> RawDecode {
        let json = base.appendingPathExtension("json")
        if let data = try? Data(contentsOf: json) {
            if let raw = try? JSONDecoder().decode(RawDecode.self, from: data), !raw.transcription.isEmpty { return raw }
            log("Checking engine output encoding · \(data.count) bytes")
            var fixed = [UInt8]()
            var quoted = false
            var escaped = false
            var badControls = 0
            for byte in data {
                if quoted && byte < 32 {
                    fixed.append(32)
                    badControls += 1
                } else {
                    fixed.append(byte)
                }
                if escaped {
                    escaped = false
                    continue
                }
                if byte == 34 { quoted.toggle() }
                if byte == 92 && quoted { escaped = true }
            }
            let str = String(decoding: fixed, as: UTF8.self)
            let count = str.unicodeScalars.filter { $0.value == 65533 }.count
            if let raw = try? JSONDecoder().decode(RawDecode.self, from: Data(str.replacingOccurrences(of: "\u{FFFD}", with: "[unclear]").utf8)),
                !raw.transcription.isEmpty
            {
                log("Recovered JSON · \(badControls) control characters · \(count) invalid UTF-8 units marked unclear")
                return raw
            }
        }
        let file = base.appendingPathExtension("srt")
        if let bytes = try? Data(contentsOf: file), !bytes.isEmpty {
            let body = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "\u{FFFD}", with: "[unclear]").replacingOccurrences(of: "\r", with: "")
            let lines = body.components(separatedBy: "\n")
            func ms(_ time: String) -> Int? {
                let v = time.split(whereSeparator: { $0 == ":" || $0 == "," }).compactMap { Int($0) }
                return v.count == 4 ? ((v[0] * 60 + v[1]) * 60 + v[2]) * 1000 + v[3] : nil
            }
            var spans = [RawDecode.Span]()
            for (i, line) in lines.enumerated() where line.contains(" --> ") {
                let times = line.components(separatedBy: " --> ")
                guard times.count == 2, let t = ms(times[0]), let end = ms(times[1]) else { continue }
                let text = lines.dropFirst(i + 1).prefix { !$0.isEmpty }.joined(separator: " ")
                spans.append(.init(offsets: .init(from: t, to: end), text: text))
            }
            var lang = ["auto", "mixed"].contains(o.language) ? "und" : o.language
            if let range = diagnostics.range(of: "auto-detected language: ") {
                lang = String(diagnostics[range.upperBound...].prefix(while: { $0.isLetter }))
            }
            if !spans.isEmpty {
                log("Recovered \(spans.count) segments from local subtitle backup")
                return RawDecode(result: .init(language: lang), transcription: spans)
            }
        }
        if length(json) > 0, let raw: RawDecode = readJSON(json), raw.transcription.isEmpty {
            throw Failure("No speech segments were detected. Check playback or try a manual language.")
        }
        log("Output unreadable · JSON \(length(json)) bytes · SRT \(length(file)) bytes")
        throw Failure("Whisper’s result could not be read. Check free space and retry. Your original is safe.")
    }
}
