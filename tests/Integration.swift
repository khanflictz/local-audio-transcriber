import AppKit
import Darwin
import Foundation
import PDFKit

// Runs the real engine on synthetic speech in a temporary library. Started by tests/integration.sh.
// Steps that need a Whisper model are skipped, and counted as skipped, when the model is not on this Mac.
var passed = 0
var skipped = 0
func check(_ condition: Bool, _ name: String) throws {
    if !condition { throw Failure("FAIL   " + name) }
    passed += 1
    print("PASS   \(name)")
}
func fails(_ body: () throws -> Void) -> Bool {
    do { try body() } catch { return true }
    return false
}

@main struct Integration {
    static let media = URL(fileURLWithPath: CommandLine.arguments[1])
    static let models = URL(fileURLWithPath: CommandLine.arguments[2])
    static let library = media.deletingLastPathComponent().appendingPathComponent("library-" + UUID().uuidString)

    static func main() {
        umask(0o077)
        Options.data = library
        defer { try? fm.removeItem(at: library) }
        do {
            try textAndSearch()
            try recovery()
            try audio()
            try inference()
        } catch {
            print(error.localizedDescription)
            try? fm.removeItem(at: library)
            exit(1)
        }
        print("\(passed) passed, \(skipped) skipped")
    }
    static func engine(_ o: Options, _ stop: Stop = Stop()) -> Engine { Engine(o, stop, progress: { _ in }) }

    static func textAndSearch() throws {
        try check(timestamp(3_723_004) == "01:02:03.004" && timestamp(3_723_004, srt: true) == "01:02:03,004", "timestamps")
        try check(cleanName(URL(fileURLWithPath: "/x/a:b.wav")) == "a b", "file names are cleaned")
        try check(cleanName(URL(fileURLWithPath: "/x/" + String(repeating: "س", count: 90) + ".wav")).utf8.count <= 116, "long names stay whole characters")
        func raw(_ lines: [String]) -> RawDecode {
            RawDecode(
                result: .init(language: "en"),
                transcription: lines.enumerated().map {
                    .init(offsets: .init(from: $0.offset * 2000, to: $0.offset * 2000 + 1500), text: $0.element, tokens: [.init(p: 0.9, id: 5)])
                })
        }
        try check(raw(["A plain sentence."]).flags(0).isEmpty, "a plain line has no flag")
        try check(raw(["go on go on go on go on"]).flags(0).contains("possible loop"), "loops are flagged")
        try check(raw(["Yes.", "Yes."]).flags(1) == ["repeated line"], "repeated lines are flagged")
        try check(raw(["Thanks for watching"]).flags(0) == ["check wording"], "well-known Whisper inventions are flagged")

        // A result written by the engine's own publisher, then searched and exported.
        var o = Options()
        o.offline = true
        let e = engine(o)
        try e.withLock {
            try check(indexEntries(o).isEmpty, "first launch creates an empty history")
            let dir = o.records.appendingPathComponent("Demo · 0000/large-v3-auto-Enhanced-v16")
            try folder(dir)
            var row = Entry(
                id: "demo-1", name: "Demo.wav", sha256: "0", sizeBytes: 1, durationSeconds: 5, source: "/tmp/Demo.wav", folder: dir.path, model: "large-v3",
                modelSHA256: "", requestedLanguage: "auto", language: "ur", created: now(), updated: now(), outputs: [:], aliases: ["Demo.wav"])
            row.outputs["original"] = try e.publish(
                raw(["السلام علیکم", "The harbour opens at ten & <closes> at six"]), device: "CPU", task: "original", row: row)
            row.outputs["english"] = try e.publish(raw(["Peace be upon you", "The harbour opens at ten"]), device: "CPU", task: "english", row: row)
            try e.commit(row)
            try check(e.usable(row.outputs["original"]), "published files match their checksums")
            let index = SearchIndex(o.support.appendingPathComponent("search.sqlite"))
            index.sync(indexEntries(o))
            try check(index.find("harbour opens").count == 2 && index.find("السلام").count == 1, "search finds English and Urdu")
            try check(index.find("\" OR 1=1 --").isEmpty && index.find("harbour \"").count == 2, "quotes in a search are only text")
            index.sync([])
            try check(index.find("harbour").isEmpty, "removed results leave the search")
            for format in ["txt", "srt", "vtt", "docx", "pdf"] {
                let data = try row.render("Bilingual", format)
                let text: String
                switch format {
                case "pdf": text = PDFDocument(data: data)?.string ?? ""
                case "docx":
                    text = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML], documentAttributes: nil)
                        .string
                default: text = String(decoding: data, as: UTF8.self)
                }
                try check(text.contains("The harbour opens at ten") && text.contains("Peace be upon you"), "bilingual \(format) export")
                if format == "vtt" { try check(text.hasPrefix("WEBVTT") && text.contains("&amp; &lt;closes&gt;"), "subtitle markup is escaped") }
            }
            row.outputs["english"] = nil
            try check(fails { _ = try row.render("Bilingual", "txt") }, "a bilingual export needs both passes")
            try fm.removeItem(at: o.index)
        }
        try e.withLock { try check(indexEntries(o).first?.id == "demo-1", "history is rebuilt from the saved files") }
        try fm.removeItem(at: library)
    }

    /// whisper.cpp can write JSON with broken characters.
    static func recovery() throws {
        let e = engine(Options())
        try folder(library)
        let base = library.appendingPathComponent("raw")
        func json(_ text: [UInt8]) -> Data {
            Data("{\"result\":{\"language\":\"ur\"},\"transcription\":[{\"offsets\":{\"from\":0,\"to\":900},\"text\":\"good ".utf8) + Data(text)
                + Data("\"}]}".utf8)
        }
        try json([0xD9, 0x01]).write(to: base.appendingPathExtension("json"))
        try check(try e.readRaw(base, "").transcription[0].text.contains("[unclear]"), "a broken character is marked, the rest is kept")
        try Data("{".utf8).write(to: base.appendingPathExtension("json"))
        try save("1\n00:00:01,000 --> 00:00:02,500\nfrom subtitles\n\n", base.appendingPathExtension("srt"))
        let r = try e.readRaw(base, "auto-detected language: fr (p = 0.9)")
        try check(r.transcription[0].offsets.to == 2500 && r.result.language == "fr", "unreadable JSON falls back to the subtitles")
        try fm.removeItem(at: base.appendingPathExtension("srt"))
        try check(fails { _ = try e.readRaw(base, "") }, "nothing readable is an error, not an empty transcript")
    }

    static func audio() throws {
        var o = Options()
        o.offline = true
        let e = engine(o)
        let wav = library.appendingPathComponent("decoded.wav")
        let files = try fm.contentsOfDirectory(at: media, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
        let speech = files.filter { $0.lastPathComponent.hasPrefix("Voice note") }
        try check(fm.isExecutableFile(atPath: worker.path) && speech.count == 9, "engine and test media are in place")
        try e.withLock {
            try check(fails { try e.withLock {} }, "a second writer is refused")
            let length = try e.decode(speech.first { $0.pathExtension == "wav" }!, wav)
            for file in speech { try check(abs(try e.decode(file, wav) - length) < 0.3, "decode \(file.pathExtension)") }
            let broken = library.appendingPathComponent("unreadable.m4a")
            try save("invalid", broken)
            try check(fails { _ = try e.decode(broken, wav) }, "unreadable media fails cleanly")
            for name in ["Long.wav", "Silence.wav"] { try check(files.contains { $0.lastPathComponent == name }, "\(name) is in place") }
            _ = try e.decode(media.appendingPathComponent("Silence.wav"), wav)
            try check(fails { _ = try e.prepare(wav, library) }, "digital silence never reaches Whisper")
            let total = Int(try e.decode(media.appendingPathComponent("Long.wav"), wav) * 1000)
            let plan = try e.prepare(wav, library)
            try check(plan.report.contains("speech windows") && plan.report.contains("enhanced"), "speech detector and enhancement ran")
            try check(plan.windows.count > 1 && plan.windows.allSatisfy { $0.count <= 28800 }, "\(plan.windows.count) windows of at most 28.8 s")
            try check(plan.windows.first!.lowerBound == 0 && plan.windows.last!.upperBound >= total - 1, "windows reach both ends")
        }
        let token = Stop()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { token.cancel() }
        var cancelled = false
        let began = Date()
        do {
            _ = try engine(o, token).execute(ffmpegPath()!, ["-nostdin", "-re", "-i", media.appendingPathComponent("Long.wav").path, "-f", "null", "-"])
        } catch is CancellationError { cancelled = true }
        try check(cancelled && Date().timeIntervalSince(began) < 3, "Cancel stops a running program")
    }

    static func inference() throws {
        let file = Model.small.filename
        guard exists(models.appendingPathComponent(file)) else {
            skipped += 9
            print("SKIP   9 transcription checks: \(file) is not in \(models.lastPathComponent)")
            return
        }
        var o = Options()
        o.offline = true
        o.model = .small
        o.mode = .transcribe
        try folder(o.models)
        try fm.createSymbolicLink(at: o.models.appendingPathComponent(file), withDestinationURL: models.appendingPathComponent(file))
        let note = media.appendingPathComponent("Voice note (sample) – 1.opus")
        let copy = library.appendingPathComponent("Same recording under a new name.opus")
        try fm.copyItem(at: note, to: copy)
        let first = try engine(o).process(note)
        let original = first.outputs["original"]!
        let text = readText(URL(fileURLWithPath: original.text)).lowercased()
        try check(first.outputs.count == 1 && (text.contains("harbour") || text.contains("harbor")), "OPUS file is transcribed (\(original.device))")
        o.mode = .both
        let both = try engine(o).process(copy)
        let english = both.outputs["english"]!
        try check(both.outputs.count == 2 && both.outputs["original"]?.completed == original.completed, "only the missing translation is added")
        let again = try engine(o).process(note)
        try check(
            again.outputs["english"]?.completed == english.completed && again.aliases.count == 2 && indexEntries(o).count == 1,
            "a renamed copy reuses both results")
        try fm.removeItem(at: URL(fileURLWithPath: english.srt))
        let repaired = try engine(o).process(note)
        try check(
            repaired.outputs["english"]?.completed != english.completed && repaired.outputs["original"]?.completed == original.completed,
            "a missing subtitle file is made again, the other pass is kept")
        o.preset = "Standard"
        try check(try engine(o).process(note).outputs.count == 2 && indexEntries(o).count == 2, "Standard keeps its own result")
        o.preset = "Maximum"
        o.mode = .transcribe
        o.language = "mixed"
        let long = try engine(o).process(media.appendingPathComponent("Long.wav"))
        let review = readText(long.dir.appendingPathComponent("original.review.txt"))
        try check(long.durationSeconds > 40 && review.contains("speech windows"), "Maximum on several windows, with a review report")
        let segments = try long.segments("original")
        try check(zip(segments, segments.dropFirst()).allSatisfy { $0.startMs <= $1.startMs }, "timestamps stay in order across windows")
        o.preset = "Enhanced"
        o.cpu = true
        o.language = "en"
        try check(try engine(o).process(note).outputs["original"]?.device == "CPU", "the CPU path works")
        let modes = [o.records, o.support].map { (try? fm.attributesOfItem(atPath: $0.path)[.posixPermissions] as? Int) ?? 0 }
        try check(modes == [0o700, 0o700], "folders are private to this user")
    }
}
