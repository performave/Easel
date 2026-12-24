import Foundation
import AppKit

/// Canvas files on this Mac: a cache for reading, and Downloads for keeping.
@MainActor
final class FileStore {
    static let shared = FileStore()
    private var working: [Int: Task<URL, Error>] = [:]

    func local(_ file: CanvasFile) async throws -> URL {
        let stamp = Int(file.updatedAt?.timeIntervalSince1970 ?? 0)
        let name = file.label.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let place = DiskCache.folder.appending(path: "files/\(file.id)-\(stamp)").appending(path: name)
        if FileManager.default.fileExists(atPath: place.path) { return place }
        if let going = working[file.id] { return try await going.value }
        guard let address = file.url, !address.isEmpty else { throw CanvasError.refused }
        let task = Task { try await CanvasClient.shared.download(address, to: place); return place }
        working[file.id] = task
        defer { working[file.id] = nil }
        return try await task.value
    }

    func save(_ file: CanvasFile, reveal: Bool = true) async throws {
        let from = try await local(file)
        let folder = URL.downloadsDirectory
        var to = folder.appending(path: from.lastPathComponent), n = 2
        while FileManager.default.fileExists(atPath: to.path) {
            to = folder.appending(path: "\(from.deletingPathExtension().lastPathComponent) \(n)" + (from.pathExtension.isEmpty ? "" : ".\(from.pathExtension)")); n += 1
        }
        try FileManager.default.copyItem(at: from, to: to)
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([to]) }
    }

    func forget() { working.values.forEach { $0.cancel() }; working = [:] }
}
