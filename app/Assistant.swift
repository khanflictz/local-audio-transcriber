import AppKit
import Foundation
import SwiftUI

final class LocalSession: ObservableObject {
    @Published var output = ""
    @Published var busy = false
    private var proc: Process?
    func cancel() { if let p = proc, p.isRunning { p.terminate() } }
    func run(_ mode: String, _ question: String, _ lines: [String], _ key: String) {
        guard !busy else { return }
        guard let python = pythonPath() else {
            output = "Python 3.12 is missing. In Terminal run: brew install python@3.12"
            return
        }
        let p = Process()
        let input = Pipe()
        let result = Pipe()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["-I", "-B", resources.appendingPathComponent("engine/assistant.py").path, Options().support.path]
        p.standardInput = input
        p.standardOutput = result
        p.standardError = result
        do {
            let data = try JSONSerialization.data(withJSONObject: [
                "mode": mode, "question": question, "lines": lines, "key": key,
            ])
            try p.run()
            busy = true
            proc = p
            DispatchQueue.global().async {
                try? input.fileHandleForWriting.write(contentsOf: data)
                try? input.fileHandleForWriting.close()
                let bytes = result.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let answer = String(decoding: bytes, as: UTF8.self)
                DispatchQueue.main.async {
                    self.output += (answer.isEmpty ? "Stopped." : answer) + (p.terminationStatus == 0 ? "" : "\nIncomplete.") + "\n"
                    self.busy = false
                    self.proc = nil
                }
            }
        } catch { output = error.localizedDescription }
    }
}
struct LocalPanel: View {
    static let tasks = [
        "Short summary", "Full English translation", "Detailed summary", "Important statements", "Extract names, dates and amounts", "Chronological timeline",
        "Possible contradictions", "Suggest possible transcription errors separately", "Question about this transcript", "Question across matching history",
    ]
    @StateObject var session = LocalSession()
    @State var input = ""
    @State var mode = LocalPanel.tasks[0]
    @Environment(\.dismiss) var dismiss
    /// Gives the transcript lines and the cache key for a task.
    let source: (String) -> ([String], String)
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Transcript analysis").font(.title2.bold())
                Spacer()
                Picker("Task", selection: $mode) { ForEach(LocalPanel.tasks, id: \.self) { Text($0) } }.frame(width: 345).disabled(session.busy)
                Button("Done") { dismiss() }.disabled(session.busy)
            }
            Text("The AI runs on this Mac and may be wrong. Verify claims.").foregroundStyle(.secondary)
            if mode.hasSuffix("history") { Text("Uses up to 40 matching passages from the sidebar search.").font(.caption) }
            ScrollView {
                Text(session.output.isEmpty ? "Results appear here." : session.output).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }.background(.background).cornerRadius(8)
            Text("Optional instructions or question").font(.caption)
            TextEditor(text: $input).font(.body).frame(height: 85).disabled(session.busy)
            HStack {
                Button("Clear") {
                    session.output = ""
                    input = ""
                }.disabled(session.busy)
                Button("Save result…") {
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "Local AI result.txt"
                    if panel.runModal() == .OK, let url = panel.url {
                        do { try session.output.write(to: url, atomically: true, encoding: .utf8) } catch {
                            session.output += "\nSave failed: " + error.localizedDescription
                        }
                    }
                }.disabled(session.busy || session.output.isEmpty)
                Spacer()
                if session.busy {
                    ProgressView().controlSize(.small)
                    Text("Processing locally…")
                    Button("Stop") { session.cancel() }
                } else {
                    Button("Analyze") {
                        let (lines, key) = source(mode)
                        session.output = "AI interpretation · " + mode + "\n\n"
                        session.run(mode, input.trimmingCharacters(in: .whitespacesAndNewlines), lines, key)
                        input = ""
                    }.keyboardShortcut(.defaultAction).disabled(mode.hasPrefix("Question") && input.isEmpty)
                }
            }
        }.padding(20).frame(minWidth: 700, minHeight: 510).interactiveDismissDisabled(session.busy).onDisappear { session.cancel() }
    }
}
