import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Keep the original order when Finder supplies several files asynchronously.
final class FileBatch {
    private var incoming: [URL?]
    private var remaining: Int
    private let finish: ([URL]) -> Void
    init(count: Int, completion: @escaping ([URL]) -> Void) {
        incoming = Array(repeating: nil, count: count)
        remaining = count
        finish = completion
    }
    func receive(_ url: URL?, index: Int) {
        DispatchQueue.main.async {
            self.incoming[index] = url
            self.remaining -= 1
            if self.remaining == 0 { self.finish(self.incoming.compactMap { $0 }) }
        }
    }
}
extension Studio {
    @discardableResult
    func acceptFiles(_ providers: [NSItemProvider]) -> Bool {
        let fileType = UTType.fileURL.identifier
        let valid = providers.filter { $0.hasItemConformingToTypeIdentifier(fileType) || $0.canLoadObject(ofClass: NSURL.self) }
        if valid.isEmpty { return false }
        let batch = FileBatch(count: valid.count) { urls in
            self.add(urls)
            if !urls.isEmpty && urls.count < providers.count { self.alert = "Some files couldn’t be read. Try Choose Files for those items." }
        }
        for (index, item) in valid.enumerated() {
            if item.hasItemConformingToTypeIdentifier(fileType) {
                item.loadDataRepresentation(forTypeIdentifier: fileType) { data, _ in
                    if let data = data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL {
                        batch.receive(url, index: index)
                    } else {
                        item.loadObject(ofClass: NSURL.self) { object, _ in batch.receive(object as? URL, index: index) }
                    }
                }
            } else {
                item.loadObject(ofClass: NSURL.self) { object, _ in batch.receive(object as? URL, index: index) }
            }
        }
        return true
    }
    func historyDrag(_ path: URL) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named("studio-window"))
            .onChanged { v in
                self.dragPoint = v.location
                self.dragOver = self.dropFrame.contains(v.location)
            }.onEnded { v in
                self.dragPoint = nil
                self.dragOver = false
                if self.dropFrame.contains(v.location) { self.acceptFiles([NSItemProvider(object: path as NSURL)]) }
            }
    }
}
