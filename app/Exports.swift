import AppKit
import CoreText
import SwiftUI

extension Entry {
    func segments(_ task: String) throws -> [Segment] {
        guard let output = outputs[task], let doc: Document = readJSON(URL(fileURLWithPath: output.json)), !doc.segments.isEmpty else {
            throw Failure(name + " · missing " + task + " pass")
        }
        return doc.segments
    }
    func render(_ kind: String, _ format: String) throws -> Data {
        let tasks = kind == "Bilingual" ? ["original", "english"] : [kind.lowercased()]
        var lines = [Segment]()
        for task in tasks {
            for var s in try segments(task) {
                if tasks.count > 1 { s.text = (task == "original" ? "Original · " : "English · ") + s.text }
                lines.append(s)
            }
        }
        lines.sort { $0.startMs < $1.startMs }
        if format == "vtt" || format == "srt" {
            let srt = format == "srt"
            var body = srt ? "" : "WEBVTT\n\n"
            for (i, s) in lines.enumerated() {
                let start = timestamp(s.startMs, srt: srt)
                let end = timestamp(s.endMs, srt: srt)
                let line = s.text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(
                    of: ">", with: "&gt;")
                body += "\(i+1)\n\(start) --> \(end)\n\(line)\n\n"
            }
            return Data(body.utf8)
        }
        let title = name + "\n" + kind + " · " + model + " · " + (profile ?? "Classic") + "\n\n"
        let body = lines.map { "[" + timestamp($0.startMs) + "]  " + $0.text }.joined(separator: "\n\n")
        if format == "txt" { return Data((title + body).utf8) }
        let rich = NSMutableAttributedString(string: title, attributes: [.font: NSFont.boldSystemFont(ofSize: 15)])
        rich.append(NSAttributedString(string: body, attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        if format == "docx" {
            return try rich.data(
                from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        }
        var bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: &bounds, nil) else {
            throw Failure("PDF creation failed")
        }
        let setter = CTFramesetterCreateWithAttributedString(rich)
        let path = CGPath(rect: bounds.insetBy(dx: 44, dy: 48), transform: nil)
        var at = 0
        while at < rich.length {
            ctx.beginPDFPage(nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: at, length: 0), path, nil)
            CTFrameDraw(frame, ctx)
            ctx.endPDFPage()
            let count = CTFrameGetVisibleStringRange(frame).length
            guard count > 0 else { throw Failure("Unable to lay out PDF") }
            at += count
        }
        ctx.closePDF()
        return data as Data
    }
}
struct ExportSheet: View {
    @ObservedObject var s: Studio
    @Environment(\.dismiss) var dismiss
    @State var kind = "Bilingual"
    @State var format = "pdf"
    @State var scope = "Selected"
    @State var result = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export transcripts").font(.title2.bold())
            Picker("Source", selection: $scope) { ForEach(["Selected", "Completed queue", "Matching history"], id: \.self) { Text($0) } }
            Picker("Content", selection: $kind) { ForEach(["Original", "English", "Bilingual"], id: \.self) { Text($0) } }
            Picker("Format", selection: $format) { ForEach(["pdf", "docx", "txt", "srt", "vtt"], id: \.self) { Text($0.uppercased()) } }
            Text("Bilingual exports keep each pass’s timestamps. Subtitle cues may overlap.").font(.caption)
            Text(result).textSelection(.enabled)
            HStack {
                Button("Done") { dismiss() }
                Spacer()
                Button("Choose folder…") {
                    performExport()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(26).frame(width: 475)
    }
    func performExport() {
        let rows: [Entry] = scope == "Selected" ? [s.current].compactMap { $0 } : scope == "Completed queue" ? s.queue.compactMap { $0.entry } : s.matches
        guard !rows.isEmpty else {
            result = "No results selected"
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var count = 0
        var errors = [String]()
        for row in rows {
            do {
                let data = try row.render(kind, format)
                let base = [String(row.name.prefix(65)), kind, String(row.id.prefix(7)), row.requestedLanguage, row.profile ?? "Classic", row.model].joined(
                    separator: " ")
                var path = url.appendingPathComponent(base + "." + format)
                var i = 1
                while exists(path) {
                    i += 1
                    path = url.appendingPathComponent(base + " (\(i))." + format)
                }
                try data.write(to: path, options: .withoutOverwriting)
                count += 1
            } catch { errors.append(error.localizedDescription) }
        }
        result = "Exported \(count) of \(rows.count). " + errors.prefix(2).joined(separator: "\n")
    }
}
