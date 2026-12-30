import AVFoundation
import Foundation

extension RawDecode.Span {
    var score: Double? {
        let p = (tokens ?? []).filter { ($0.id ?? 0) < 50257 }.compactMap { $0.p }
        return p.isEmpty ? nil : p.reduce(0, +) / Double(p.count)
    }
}
extension RawDecode {
    func flags(_ i: Int) -> [String] {
        let s = transcription[i]
        let line = s.text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        var issues = [String]()
        if (s.score ?? 1) < 0.58 { issues.append("weak token scores") }
        if s.offsets.to - s.offsets.from > 20000 || s.offsets.to <= s.offsets.from { issues.append("timing") }
        if ["subscribe", "thanks for watching", "[unclear]", "�", "سبسکرائب", "سبسکرایب", "सब्सक्राइब", "सब्सक्राईब"].contains(where: line.contains) {
            issues.append("check wording")
        }
        let words = line.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation })
        if (max(0, i - 3)..<i).contains(where: { transcription[$0].text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == line }) {
            issues.append("repeated line")
        }
        for n in 1...12 where words.count >= 3 * n {
            if (0...words.count - 3 * n).contains(where: { j in
                words[j..<j + 2 * n].elementsEqual(words[j + n..<j + 3 * n])
            }) {
                issues.append("possible loop")
                break
            }
        }
        if words.count >= 6 && (0...words.count - 6).contains(where: { j in words[j..<j + 3].elementsEqual(words[j + 3..<j + 6]) }) {
            issues.append("repeated phrase")
        }
        if line.contains("کائیکو") && line.contains("نکو") { issues.append("possible prompt echo") }
        return issues
    }
}
struct AudioPlan {
    var audio: URL
    var windows: [Range<Int>]
    var report: String
}
extension Engine {
    func transform(_ file: URL, _ output: URL, _ options: [String]) throws {
        guard let ff = ffmpegPath() else { throw Failure("FFmpeg required for this operation") }
        let (code, error) = try execute(ff, ["-v", "error", "-nostdin", "-i", file.path] + options + ["-ar", "16000", "-ac", "1", "-y", output.path])
        if code != 0 { throw Failure(String(error.suffix(300))) }
    }
    func prepare(_ wav: URL, _ tmp: URL) throws -> AudioPlan {
        let file = try AVAudioFile(forReading: wav)
        let duration = Int((Double(file.length) / 16).rounded(.up))
        var plan = AudioPlan(audio: wav, windows: [0..<duration], report: "Original waveform")
        guard o.preset != "Standard" else { return plan }
        report("Checking levels and silence…")
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1600) else { return plan }
        var first = 0
        var zeros = 0
        var clipped = 0
        var peak: Float = 0
        var levels = [Float]()
        var windows = [Range<Int>]()
        while file.framePosition < file.length {
            try stop.check()
            try file.read(into: buf, frameCount: 1600)
            guard let ptr = buf.floatChannelData?[0], buf.frameLength > 0 else { break }
            var p: Float = 0
            for k in 0..<Int(buf.frameLength) {
                let v = abs(ptr[k])
                p = max(p, v)
                if v > 0.999 { clipped += 1 }
            }
            peak = max(peak, p)
            levels.append(p)
            zeros = p == 0 ? zeros + 1 : 0
            let end = levels.count * 100
            if zeros == 40 && end - 4000 > first { windows.append(first..<end - 3500) }
            if zeros >= 40 { first = end - 500 }
            if end - first >= 600000 {
                let k = levels.count
                let cut = (k - 100..<k).min { levels[$0] < levels[$1] }! * 100 + 50
                windows.append(first..<cut)
                first = cut
            }
        }
        if peak == 0 { throw Failure("Digital silence only. No transcript generated.") }
        if first < duration && zeros < 40 { windows.append(first..<duration) }
        plan.report =
            "Input peak \(Int(20*log10(peak))) dBFS · \(clipped) near-clipped samples · \(windows.count) windows" + (peak < 0.05 ? " · very quiet" : "")
        guard ffmpegPath() != nil else {
            plan.report += " · FFmpeg missing"
            return plan
        }
        plan.windows = windows
        if !o.original {
            let enhanced = tmp.appendingPathComponent("enhanced.wav")
            do {
                try transform(wav, enhanced, ["-af", "highpass=f=70,afftdn=nr=6:nf=-45:tn=1,dynaudnorm=f=250:g=9:p=0.9:m=6:r=0.15:b=1"])
                let rendered = try AVAudioFile(forReading: enhanced)
                if abs(rendered.length - file.length) <= 1600 {
                    plan.audio = enhanced
                    plan.report += " · enhanced"
                } else {
                    plan.report += " · duration mismatch, used original"
                }
            } catch is CancellationError { throw CancellationError() } catch { plan.report += " · enhancement failed, used original" }
        }
        let voice = resources.appendingPathComponent("engine/windows.py")
        let dest = tmp.appendingPathComponent("windows.json")
        report("Locating speech with Silero…")
        do {
            guard let python = pythonPath() else { throw Failure("VAD unavailable") }
            let (code, _) = try execute(python, ["-I", "-B", voice.path, wav.path, dest.path])
            guard code == 0, let data: [[Double]] = readJSON(dest), !data.isEmpty,
                data.allSatisfy({ $0.count == 3 && $0[0] >= 0 && $0[1] > $0[0] && $0[1] <= Double(duration + 1) })
            else { throw Failure("VAD unavailable") }
            plan.windows = data.map { Int($0[0])..<Int($0[1]) }
            plan.report += " · Silero " + String(data.count) + " speech windows"
            for r in data where r[2] < 0.25 { plan.report += "\n" + timestamp(Int(r[0])) + " low speech probability, retained" }
        } catch is CancellationError { throw CancellationError() } catch { plan.report += " · Silero unavailable, conservative fallback" }
        log(plan.report)
        return plan
    }
    func pipeline(_ plan: AudioPlan, _ wav: URL, _ model: URL, _ task: String, _ tmp: URL, _ i: Int, _ n: Int, _ row: Entry) throws -> (RawDecode, String) {
        var all = RawDecode(result: .init(language: "und"), transcription: [])
        var device = "CPU"
        var review = [
            task.uppercased() + " · " + o.profile, plan.report, "Token means are model scores, not probabilities of correctness. Verify against audio.",
        ]
        let base = tmp.appendingPathComponent(task)
        let clip = tmp.appendingPathComponent("slice.wav")
        let total = Int((row.durationSeconds * 1000).rounded(.up))
        func slice(_ url: URL, _ r: Range<Int>) throws -> URL {
            if r.lowerBound == 0 && r.upperBound >= total - 1 { return url }
            try transform(url, clip, ["-ss", String(Double(r.lowerBound) / 1000), "-t", String(Double(r.count) / 1000)])
            return clip
        }
        let count = plan.windows.count
        var results = [Int: (RawDecode, String)]()
        if plan.report.contains("Silero ") {
            results = try batches(plan, tmp, model, task, i, n)
        }
        var languages = [Range<Int>: String]()
        for (j, r) in plan.windows.enumerated() {

            do {
                let (raw, d) = try results[j] ?? infer(slice(plan.audio, r), model, task, base, i * count + j, n * count, Double(r.count) / 1000)
                if raw.transcription.isEmpty { throw Failure("No speech decoded") }
                languages[r] = raw.result.language
                if let end = raw.transcription.last?.offsets.to, r.count - end > 2500 {
                    review.append(timestamp(r.lowerBound + max(0, end)) + " – " + timestamp(r.upperBound) + " · untranscribed tail, check audio")
                }
                if all.transcription.isEmpty { all.result = raw.result }
                device = d
                for var s in raw.transcription {
                    s.offsets.from = min(r.upperBound - 1, r.lowerBound + max(0, s.offsets.from))
                    s.offsets.to = min(r.upperBound, max(s.offsets.from + 1, r.lowerBound + s.offsets.to))
                    all.transcription.append(s)
                }
            } catch let e as Failure where count > 1 && (e.message.hasPrefix("No speech") || e.message.hasPrefix("Whisper found no")) {
                review.append(timestamp(r.lowerBound) + " – " + timestamp(r.upperBound) + " · no speech decoded, check audio")
            }
        }
        guard !all.transcription.isEmpty else { throw Failure("No speech decoded. Try Standard.") }
        var retries = 0
        var lastEnd = -1
        let reasons = all.transcription.indices.map { all.flags($0) }
        let risk = reasons.map { f in
            f.reduce(0) { $0 + (["check wording": 10, "possible loop": 8, "repeated phrase": 6, "repeated line": 4, "timing": 3][$1] ?? 1) }
        }
        let ranked = risk.indices.filter { risk[$0] > 0 }.sorted { a, b in
            risk[a] == risk[b] ? a < b : risk[a] > risk[b]
        }
        var candidates = Set<Int>()
        let spans = all.transcription
        for k in ranked {
            let start = spans[k].offsets.from
            guard !candidates.contains(where: { abs(spans[$0].offsets.from - start) < 10000 }) else { continue }
            candidates.insert(k)
            if candidates.count == 3 { break }
        }
        for (idx, s) in all.transcription.enumerated() {
            let flags = reasons[idx]
            guard !flags.isEmpty else { continue }
            let a = s.offsets.from
            let b = s.offsets.to
            review.append(
                "\n\(timestamp(a)) – \(timestamp(b)) · " + flags.joined(separator: ", ") + (s.score.map { String(format: " · %.2f", $0) } ?? "") + "\nRaw: "
                    + s.text)
            if o.preset == "Maximum" && retries < 3 && candidates.contains(idx) && a >= lastEnd && ffmpegPath() != nil {
                let padding = min(4500, max(800, (9000 - (b - a)) / 2))
                let r = max(0, a - padding)..<min(total, min(a + 28000, b + padding))
                guard r.count > 500 && r.count < total || (total <= 28000 && retries == 0) else { continue }
                retries += 1
                lastEnd = b
                let language = o.language
                retrying = true
                defer {
                    retrying = false
                    o.language = language
                }
                let source = languages.first { $0.key.contains(a) }?.value
                if (o.dakhni || ((language == "auto" || language == "mixed") && risk[idx] >= 8)) && source == "hi" {
                    o.language = "ur"
                } else if o.dakhni && source == "ur" {
                    o.language = "hi"
                } else if let l = source, l != "und" {
                    o.language = l
                }
                do {
                    report("Checking suspicious passage \(retries)/3")
                    let (alt, _) = try infer(slice(wav, r), model, task, tmp.appendingPathComponent("alternate"), 0, 1, Double(r.count) / 1000)
                    let text = alt.transcription.map { $0.text }.joined(separator: " ")
                    let scores = alt.transcription.compactMap { $0.score }
                    let score = scores.isEmpty ? "unknown" : String(format: "%.2f", scores.reduce(0, +) / Double(scores.count))
                    review.append(
                        "Original audio retry \(timestamp(r.lowerBound)) – \(timestamp(r.upperBound)) · \(alt.result.language) · score \(score) · unverified: "
                            + text)
                } catch is CancellationError { throw CancellationError() } catch { review.append("Retry unavailable: " + error.localizedDescription) }
            }
        }
        try save(
            languages.keys.sorted { $0.lowerBound < $1.lowerBound }.map {
                timestamp($0.lowerBound) + " – " + timestamp($0.upperBound) + " " + (languages[$0] ?? "und")
            }.joined(separator: "\n"), row.dir.appendingPathComponent(task + ".languages.txt"))
        if review.count == 3 { review.append("No automated flags. Accuracy still requires listening.") }
        try save(review.joined(separator: "\n"), row.dir.appendingPathComponent(task + ".review.txt"))
        return (all, device)
    }
}
