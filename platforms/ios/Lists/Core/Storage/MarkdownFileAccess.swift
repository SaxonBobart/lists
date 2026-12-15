import Foundation

extension PortableMarkdown {
    /// Hold the file provider's grant only while copying the selected bytes.
    /// Neither the URL nor a bookmark becomes part of the library.
    @concurrent static func readFile(at url: URL) async throws -> File {
        guard url.isFileURL else { throw Failure.unreadable }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            throw Failure.unreadable
        }
        var error: NSError?
        var data: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { file in
            data = Result {
                try regularFileBytes(at: file)
            }
        }
        guard error == nil, let data else { throw Failure.unreadable }
        try Task.checkCancellation()
        return try read(data.get(), named: url.lastPathComponent)
    }

    /// Call within the coordinated accessor, including for the final save check.
    static func regularFileBytes(at file: URL) throws -> Data {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw Failure.unreadable }
        guard (info.fileSize ?? 0) <= byteLimit else { throw Failure.tooLarge }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var bytes = Data()
        while let chunk = try handle.read(upToCount: min(65_536, byteLimit + 1 - bytes.count)), !chunk.isEmpty {
            bytes.append(chunk)
            guard bytes.count <= byteLimit else { throw Failure.tooLarge }
        }
        return bytes
    }

    @concurrent static func compareInBackground(_ file: File, to local: Item?,
                                               fields: [DatabaseField]) async throws -> Match {
        try compare(file, to: local, fields: fields)
    }

    @concurrent static func exportInBackground(_ item: Item, as format: Format) async throws -> Data {
        try export(item, as: format)
    }
}
