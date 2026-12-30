import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Item: Identifiable {
    let id = UUID()
    let url: URL
    var state = "Ready"
    var issue: String?
    var entry: Entry?
    init(url: URL) { self.url = url }
}
final class Studio: ObservableObject {
    static let shared = Studio()
    @Published var exporting = false
    @Published var analyzing = false
    lazy var index = SearchIndex(defaults.support.appendingPathComponent("search.sqlite"))
    @Published var queue = [Item]()
    @Published var history = [Entry]()
    @Published var focus: UUID?
    @Published var current: Entry?
    @Published var mode = Mode.both
    @Published var preset = "Enhanced"
    @Published var dakhni = UserDefaults.standard.object(forKey: "dakhni") as? Bool ?? false { didSet { UserDefaults.standard.set(dakhni, forKey: "dakhni") } }
    @Published var original = false
    @Published var reviewing = false
    @Published var language = "auto"
    @Published var model = Model.large
    @Published var busy = false
    @Published var event = ProgressEvent(label: "Ready")
    @Published var working: UUID?
    @Published var timestamps = false
    @Published var diagnostics = false
    @Published var details = ""
    @Published var alert = ""
    @Published var lastError = ""
    @Published var search = ""
    @Published var dragOver = false
    @Published var dragPoint: CGPoint?
    var dropFrame = CGRect.zero
    var stop = Stop()
    var quitAfterStop = false
    let defaults = Options()
    init() {
        reload()
        current = history.first
    }
    func reload() {
        history = indexEntries(defaults)
        index.sync(history)
    }
    var selected: Item? { queue.first { $0.id == focus } }
    var waiting: [Item] { queue.filter { $0.state == "Ready" } }
    func select(_ item: Item) {
        focus = item.id
        current = item.entry
        lastError = item.issue ?? ""
    }
    func show(_ row: Entry) {
        focus = nil
        current = row
        lastError = ""
    }
    func add(_ urls: [URL]) {
        let valid = urls.filter { $0.isFileURL && accepted.contains($0.pathExtension.lowercased()) }
        guard !valid.isEmpty else {
            alert = "Choose audio or video files such as M4A, MP3, OPUS, WAV, OGG, MOV or MP4."
            return
        }
        var first: Item?
        for u in valid {
            if let old = queue.first(where: { $0.url == u && ($0.state == "Ready" || $0.state == "Running") }) {
                if first == nil { first = old }
                continue
            }
            let item = Item(url: u)
            queue.append(item)
            if first == nil { first = item }
        }
        if let first = first, !busy { select(first) }
        if valid.count < urls.count { alert = "Added \(valid.count) files. Skipped \(urls.count-valid.count) unsupported items." }
        search = ""
    }
    func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.prompt = "Add recordings"
        p.allowedContentTypes = [.audio, .movie, .video] + accepted.compactMap { UTType(filenameExtension: $0) }
        p.begin { if $0 == .OK { self.add(p.urls) } }
    }
    func reveal(_ path: URL) {
        do {
            try folder(path)
            NSWorkspace.shared.open(path)
        } catch { alert = "Couldn’t open the folder. " + error.localizedDescription }
    }
    func retry(_ item: Item) {
        guard !busy, let idx = queue.firstIndex(where: { $0.id == item.id }) else { return }
        queue[idx].state = "Ready"
        queue[idx].issue = nil
        lastError = ""
        start(items: [queue[idx]])
    }
    func start(items: [Item]? = nil) {
        guard !busy else { return }
        let batch = items ?? waiting
        guard !batch.isEmpty else { return }
        var options = defaults
        options.model = model
        options.mode = mode
        options.language = language
        options.preset = preset
        options.dakhni = dakhni
        options.original = original
        let config = options
        let token = Stop()
        stop = token
        busy = true
        event = ProgressEvent(label: "Preparing…")
        lastError = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let engine = Engine(
                config, token, progress: { e in DispatchQueue.main.async { self.event = e } },
                complete: { row in
                    DispatchQueue.main.async {
                        self.reload()
                        if let idx = self.queue.firstIndex(where: { $0.id == self.working }) { self.queue[idx].entry = row }
                        if self.focus == self.working { self.current = row }
                    }
                })
            for item in batch {
                if token.isCancelled { break }
                DispatchQueue.main.async {
                    self.working = item.id
                    if let idx = self.queue.firstIndex(where: { $0.id == item.id }) {
                        self.queue[idx].state = "Running"
                        self.select(self.queue[idx])
                    }
                }
                do {
                    let row = try engine.process(item.url)
                    DispatchQueue.main.async { self.finish(item, "Done", row, nil) }
                } catch is CancellationError {
                    DispatchQueue.main.async { self.finish(item, "Cancelled", nil, "Cancelled. Your recording and completed passes are safe.") }
                    break
                } catch {
                    let msg = error.localizedDescription
                    DispatchQueue.main.async { self.finish(item, "Failed", nil, msg) }
                }
            }
            DispatchQueue.main.async { self.standby() }
        }
    }
    func finish(_ item: Item, _ state: String, _ row: Entry?, _ issue: String?) {
        if let i = queue.firstIndex(where: { $0.id == item.id }) {
            queue[i].state = state
            queue[i].issue = issue
            if let row = row { queue[i].entry = row }
            if focus == item.id { select(queue[i]) }
        }
        reload()
    }
    func standby() {
        busy = false
        working = nil
        event = ProgressEvent(label: "Ready")
        if quitAfterStop { NSApp.reply(toApplicationShouldTerminate: true) }
    }
    func inspect(_ repair: Bool) {
        if busy { return }
        diagnostics = true
        busy = true
        details = ""
        stop = Stop()
        event = ProgressEvent(label: "Checking your Mac…")
        let token = stop
        DispatchQueue.global(qos: .userInitiated).async {
            let runner = Engine(self.defaults, token, progress: { e in DispatchQueue.main.async { self.event = e } })
            let message: String
            do { message = try runner.diagnostics(repair: repair) } catch is CancellationError {
                message = "Cancelled. Partial model downloads can resume."
            } catch { message = error.localizedDescription }
            DispatchQueue.main.async {
                self.details = message
                self.reload()
                self.standby()
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.global(qos: .utility).async {
            let e = Engine(Options(), Stop(), progress: { _ in })
            do {
                try e.withLock {}
                DispatchQueue.main.async { Studio.shared.reload() }
            } catch {
                let msg = error.localizedDescription
                DispatchQueue.main.async { if !Studio.shared.busy { Studio.shared.alert = msg } }
            }
        }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        Studio.shared.add(urls)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let studio = Studio.shared
        if studio.busy {
            studio.quitAfterStop = true
            studio.stop.cancel()
            return .terminateLater
        }
        return .terminateNow
    }
}
let ink = Color(red: 0.11, green: 0.36, blue: 0.98)
let sea = Color(red: 0.0, green: 0.58, blue: 0.51)
let field = Color(nsColor: .textBackgroundColor)
let line = Color.primary.opacity(0.105)

struct DropArea: View {
    @ObservedObject var studio: Studio
    @State var finderOver = false
    var over: Bool { finderOver || studio.dragOver }
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: over ? "arrow.down.circle.fill" : "waveform.badge.plus").font(.system(size: 34, weight: .medium)).foregroundStyle(ink)
            VStack(alignment: .leading, spacing: 5) {
                Text(over ? "Release to add files" : "Drop audio or video here").font(.system(size: 19, weight: .semibold))
                Text("WhatsApp, M4A, MP3, WAV, OPUS, MP4 and more").foregroundStyle(.secondary).font(.callout)
            }
            Spacer()
            Button("Choose Files…") { studio.choose() }.controlSize(.large).keyboardShortcut("o")
        }.padding(.horizontal, 24).frame(maxWidth: .infinity, minHeight: 112)
            .background(ink.opacity(over ? 0.14 : 0.045), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(ink.opacity(over ? 1 : 0.46), style: StrokeStyle(lineWidth: 1.4, dash: [6, 4])))
            .contentShape(Rectangle())
            .background(
                GeometryReader { proxy in
                    let box = proxy.frame(in: .named("studio-window"))
                    Color.clear.onAppear { studio.dropFrame = box }.onChange(of: box) { _, new in studio.dropFrame = new }
                }
            )
            .onDrop(of: [UTType.fileURL, UTType.url], isTargeted: $finderOver) { providers in studio.acceptFiles(providers) }
    }
}
struct SideRow: View {
    var name: String, detail: String, icon: String, active: Bool, color: Color
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.system(size: 13, weight: .medium)).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 1)
        }.padding(9).background(active ? ink.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8)).contentShape(Rectangle())
    }
}
struct Sidebar: View {
    @ObservedObject var s: Studio
    var queueRows: some View {
        ForEach(s.queue.filter { s.search.isEmpty || $0.url.lastPathComponent.localizedCaseInsensitiveContains(s.search) }) { item in
            Button {
                s.select(item)
            } label: {
                SideRow(
                    name: item.url.lastPathComponent, detail: item.state,
                    icon: item.state == "Done" ? "checkmark.circle.fill" : (item.issue != nil ? "exclamationmark.circle" : "waveform"),
                    active: s.focus == item.id, color: item.issue != nil ? .orange : (item.state == "Done" ? sea : ink))
            }.buttonStyle(.plain).help(item.url.lastPathComponent)
                .contextMenu {
                    Button("Remove from Queue") {
                        s.queue.removeAll { $0.id == item.id }
                        if s.focus == item.id {
                            s.focus = nil
                            s.current = s.history.first
                            s.lastError = ""
                        }
                    }.disabled(s.busy)
                }
        }
    }
    var matching: [Entry] {
        s.matches
    }
    func historyLine(_ row: Entry) -> some View {
        let path = URL(fileURLWithPath: row.source)
        let detail = langName(row.language) + " · " + interval(row.durationSeconds) + " · " + row.model + " · " + (row.profile ?? "Classic")
        let isCurrent = s.focus == nil && s.current?.id == row.id
        let tooltip = row.name + " · " + row.requestedLanguage + " · " + String(row.updated.prefix(10))
        return SideRow(name: row.name, detail: detail, icon: "doc.text", active: isCurrent, color: ink)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .onTapGesture { s.show(row) }
            .accessibilityAction { s.show(row) }
            .simultaneousGesture(s.historyDrag(path))
            .contextMenu {
                Button("Move Result to Trash…") { s.removeResult(row) }.disabled(s.busy)
                Button("Add to Queue") { s.add([path]) }
                Button("Open Result Folder") { s.reveal(row.dir) }
                Button("Show Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([path]) }
            }.help(tooltip)
    }
    var historyRows: some View {
        ForEach(matching) { row in historyLine(row) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").font(.title2.bold()).foregroundStyle(.white).frame(width: 35, height: 35).background(
                    ink.gradient, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local Audio Transcriber").font(.headline)
                    Label("On this Mac", systemImage: "lock.fill").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 8).padding(.top, 6)
            TextField("Search files and transcripts", text: $s.search).textFieldStyle(.roundedBorder).padding(.horizontal, 5)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Queue · \(s.queue.count)").font(.headline)
                        Spacer()
                        if !s.queue.isEmpty {
                            Button("Clear") {
                                s.queue.removeAll()
                                s.focus = nil
                                s.lastError = ""
                                s.current = s.history.first
                            }.buttonStyle(.link).disabled(s.busy).help("Clear the queue. Saved files stay in History.")
                        }
                    }.padding(.horizontal, 8).padding(.bottom, 4)
                    if s.queue.isEmpty { Text("Add files to get started.").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 8) }
                    queueRows
                    Divider().padding(.vertical, 10)
                    HStack {
                        Text("History").font(.headline)
                        Spacer()
                        Button {
                            s.reload()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }.buttonStyle(.plain).help("Refresh history")
                    }.padding(.horizontal, 8).padding(.bottom, 3)
                    if s.history.isEmpty { Text("Completed recordings appear here.").font(.callout).foregroundStyle(.secondary).padding(.horizontal, 8) }
                    historyRows
                }
            }
            Divider()
            Button {
                s.reveal(s.defaults.root)
            } label: {
                Label("Open Output Folder", systemImage: "folder")
            }.buttonStyle(.plain).padding(.horizontal, 8)
            Button {
                s.inspect(false)
            } label: {
                Label("Diagnostics & Repair", systemImage: "stethoscope")
            }.buttonStyle(.plain).padding(.horizontal, 8).disabled(s.busy)
        }.padding(14).frame(width: 240).background(.bar)
    }
}

struct TranscriptPane: View {
    @ObservedObject var s: Studio
    let english: Bool
    @State private var copied = false
    var output: OutputFiles? { s.current?.outputs[english ? "english" : "original"] }
    var path: String? { s.timestamps ? output?.timestamped : output?.text }
    func exportFile(_ path: String) {
        let source = URL(fileURLWithPath: path)
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = source.lastPathComponent
        savePanel.begin { res in
            guard res == .OK, let dest = savePanel.url, dest.standardizedFileURL != source.standardizedFileURL else { return }
            do { try Data(contentsOf: source).write(to: dest, options: .atomic) } catch { s.alert = "Export failed. " + error.localizedDescription }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: english ? "globe" : "text.alignleft").foregroundStyle(english ? sea : ink)
                Text(english ? "English" : "Original").font(.headline)
                Spacer()
                Button {
                    guard let path = path else { return }
                    let text = readText(URL(fileURLWithPath: path))
                    guard !text.isEmpty else {
                        s.alert = "This file is missing. Add the recording again and process to recover it."
                        return
                    }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                }.disabled(output == nil)
                Menu("Export") {
                    if let f = output {
                        Button("Plain text") { exportFile(f.text) }
                        Button("Timestamped text") { exportFile(f.timestamped) }
                        Button("Subtitles (.srt)") { exportFile(f.srt) }
                        Button("Segments (.json)") { exportFile(f.json) }
                    }
                }.fixedSize().disabled(output == nil)
            }.padding(13)
            Divider()
            if let path = path {
                ScrollView {
                    Text(readText(URL(fileURLWithPath: path))).font(.system(size: 16)).lineSpacing(6).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }.id(path).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: english ? "character.bubble" : "text.quote").font(.system(size: 25))
                    Text(english ? "English translation" : "Original-language transcript").font(.body)
                }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.background(field, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(line))
    }
}
struct Status: View {
    @ObservedObject var s: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(s.event.label).font(.callout.weight(.medium)).lineLimit(1)
                Spacer()
                if let f = s.event.fraction { Text("\(Int(f*100))%").monospacedDigit().font(.callout) }
                if !s.event.eta.isEmpty { Text(s.event.eta).font(.callout).foregroundStyle(.secondary) }
                Button("Cancel") { s.stop.cancel() }.keyboardShortcut(.cancelAction)
            }
            if let f = s.event.fraction { ProgressView(value: f).tint(ink) } else { ProgressView().progressViewStyle(.linear) }
        }
    }
}
struct Health: View {
    @ObservedObject var s: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Label("Diagnostics & Repair", systemImage: "stethoscope").font(.title2.bold())
            if s.busy {
                Status(s: s)
            } else {
                Text(s.details).lineSpacing(6).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text(
                    "Repair verifies both models, resumes missing downloads and rebuilds history from saved metadata. It keeps your recordings. The two public models take about 3.6 GB."
                ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Repair") { s.inspect(true) }
                    Spacer()
                    Button("Done") { s.diagnostics = false }.keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width: 520).interactiveDismissDisabled(s.busy)
    }
}
struct MainView: View {
    @ObservedObject var s = Studio.shared
    var body: some View {
        HStack(spacing: 0) {
            Sidebar(s: s)
            Divider()
            VStack(alignment: .leading, spacing: 17) {
                DropArea(studio: s)
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Output").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Picker("Output", selection: $s.mode) {
                            Text("Transcribe").tag(Mode.transcribe)
                            Text("To English").tag(Mode.translate)
                            Text("Both").tag(Mode.both)
                        }.labelsHidden().pickerStyle(.segmented).frame(minWidth: 210)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Spoken language").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Picker("Spoken language", selection: $s.language) {
                            ForEach(langs, id: \.0) { l in Text(l.1).tag(l.0) }
                        }.labelsHidden().frame(minWidth: 130).help("Choose Mixed languages to check for language switches throughout the recording.")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Whisper model").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Picker("Whisper model", selection: $s.model) {
                            Text("Large V3 · Accurate").tag(Model.large)
                            Text("Small · Faster").tag(Model.small)
                        }.labelsHidden().frame(minWidth: 140)
                    }
                    Button(s.waiting.count > 1 ? "Process \(s.waiting.count)" : "Process") { s.start() }.buttonStyle(.borderedProminent).tint(ink)
                        .keyboardShortcut(.defaultAction).disabled(s.waiting.isEmpty).frame(minWidth: 80)
                }.disabled(s.busy)
                HStack {
                    Picker("Processing", selection: $s.preset) {
                        Text("Standard").tag("Standard")
                        Text("Enhanced").tag("Enhanced")
                        Text("Maximum Accuracy").tag("Maximum")
                    }.frame(width: 235)
                    Toggle("Use original audio", isOn: $s.original).disabled(s.preset == "Standard")
                    Toggle("Dakhni + English", isOn: $s.dakhni).help(
                        "For Dakhni (Hyderabadi Urdu) mixed with English. Speech heard as Hindi is written in Urdu script.")
                    Spacer()
                    Button("Review") { s.reviewing = true }.disabled(s.current == nil)
                }.disabled(s.busy)
                    .sheet(isPresented: $s.reviewing) {
                        VStack {
                            ScrollView {
                                Text(
                                    s.current?.profile == nil
                                        ? "Classic result. Process with Enhanced or Maximum Accuracy for a review report."
                                        : ["original", "english"].map { t in readText((s.current?.dir ?? home).appendingPathComponent(t + ".review.txt")) }
                                            .joined(separator: "\n")
                                ).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Button("Done") { s.reviewing = false }
                        }.padding().frame(width: 650, height: 440)
                    }
                if s.busy && !s.diagnostics { Status(s: s) }
                if !s.lastError.isEmpty, let item = s.selected {
                    HStack {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                        Text(s.lastError).textSelection(.enabled).lineLimit(4)
                        Spacer()
                        Button("Retry") { s.retry(item) }.disabled(s.busy)
                    }.padding(10).background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(s.current?.name ?? s.selected?.url.lastPathComponent ?? "Results").font(.system(size: 17, weight: .semibold)).lineLimit(1)
                            .truncationMode(.middle)
                        if let row = s.current {
                            Text(
                                "\(langName(row.language)) · \(interval(row.durationSeconds)) · \(row.model) · \(row.outputs["original"]?.device ?? row.outputs["english"]?.device ?? "Local")"
                            ).font(.callout).foregroundStyle(.secondary)
                        } else {
                            Text(
                                s.busy
                                    ? "Your results will appear as each pass finishes."
                                    : (s.waiting.isEmpty
                                        ? "Add recordings or select a result from History." : "Press Process to start. Completed work is reused.")
                            ).foregroundStyle(.secondary).font(.callout)
                        }
                    }
                    Spacer()
                    Button("Local AI") { s.analyzing = true }.disabled(s.busy || s.current == nil)
                    Button("Export…") { s.exporting = true }.disabled(s.busy)
                    Toggle("Timestamps", isOn: $s.timestamps).toggleStyle(.switch).controlSize(.small)
                    if let row = s.current {
                        Button {
                            s.reveal(row.dir)
                        } label: {
                            Image(systemName: "folder")
                        }.help("Open this result folder")
                    }
                }
                HStack(spacing: 14) {
                    TranscriptPane(s: s, english: false)
                    TranscriptPane(s: s, english: true)
                }.frame(minHeight: 150)
                HStack {
                    Label("Recordings stay on your Mac", systemImage: "lock").foregroundStyle(.secondary)
                    Spacer()
                    Text("Use Review to check flagged passages before relying on results.").foregroundStyle(.secondary)
                }.font(.caption)
            }.padding(23)
        }.frame(minWidth: 1010, minHeight: 690)
            .coordinateSpace(name: "studio-window")
            .overlay(alignment: .topLeading) {
                if let pt = s.dragPoint {
                    Image(systemName: "doc.badge.plus").font(.title).foregroundStyle(.white).padding(10)
                        .background(ink.gradient, in: RoundedRectangle(cornerRadius: 10))
                        .position(x: pt.x + 15, y: pt.y + 15).allowsHitTesting(false)
                }
            }
            .sheet(isPresented: $s.analyzing) { LocalPanel(source: s.context) }
            .sheet(isPresented: $s.exporting) { ExportSheet(s: s) }
            .sheet(isPresented: $s.diagnostics) { Health(s: s) }
            .alert("Local Audio Transcriber", isPresented: Binding(get: { !s.alert.isEmpty }, set: { if !$0 { s.alert = "" } })) {
                Button("OK") { s.alert = "" }
            } message: {
                Text(s.alert)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in s.reload() }
    }
}
struct AudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    var body: some Scene {
        Window("Local Audio Transcriber", id: "studio") { MainView() }
            .defaultSize(width: 1130, height: 755)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("Add Recordings…") { Studio.shared.choose() }.keyboardShortcut("o")
                    Button("Open Output Folder") { Studio.shared.reveal(Studio.shared.defaults.root) }.keyboardShortcut("o", modifiers: [.command, .shift])
                }
            }
    }
}
