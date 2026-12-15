import Foundation

/// A frozen copy of a Lists export. Accept only the store-only, single-disk
/// ZIP layout emitted by LibraryExporter. No general-purpose unarchiving,
/// expansion, permissions, links, extra fields or filename interpretation.
struct LibraryArchive: Sendable {
    enum Failure: LocalizedError, Equatable {
        case unavailable, tooLarge, invalidArchive, incomplete, notEmpty, laterWrite, failed

        var errorDescription: String? {
            switch self {
            case .unavailable:
                "Couldn’t read that file. Download it to this device and try again."
            case .tooLarge:
                "Choose a Lists export up to 128 MiB with at most 32 MiB of document text."
            case .invalidArchive:
                "Choose the original ZIP made by Export Library. It may be damaged or have been repacked."
            case .incomplete:
                "Some documents or files couldn’t be verified. Keep the original and check the library on the other device."
            case .notEmpty:
                "Import needs a new library with only its original empty Inbox. Your current library is unchanged."
            case .laterWrite:
                "The library was imported. A later change still needs saving. Review the save warning in Lists."
            case .failed:
                "Couldn’t install the library. Keep your ZIP, check available space and try again."
            }
        }
    }

    static let byteLimit = 128 * 1_024 * 1_024
    static let textLimit = 32 * 1_024 * 1_024

    let files: [String: Data]
    let directories: Set<String>
    let size: Int

    /// The provider grant is needed only for this read. Installing later
    /// uses the exact reviewed bytes, even if a sync service edits the ZIP.
    @concurrent static func read(_ url: URL) async throws -> Self {
        guard url.isFileURL else { throw Failure.unavailable }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
        else { throw Failure.unavailable }
        var error: NSError?
        var copy: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { file in
            copy = Result {
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { throw Failure.unavailable }
                guard let size = info.fileSize, size <= byteLimit else { throw Failure.tooLarge }
                let source = try FileHandle(forReadingFrom: file)
                defer { try? source.close() }
                var data = Data()
                data.reserveCapacity(size)
                while let block = try source.read(upToCount: 256 * 1_024), !block.isEmpty {
                    try Task.checkCancellation()
                    guard data.count + block.count <= byteLimit else { throw Failure.tooLarge }
                    data.append(block)
                }
                guard data.count == size else { throw Failure.unavailable }
                return data
            }
        }
        guard error == nil, let copy else { throw Failure.unavailable }
        return try Self(copy.get())
    }

    init(_ bytes: Data) throws {
        guard bytes.count <= Self.byteLimit else { throw Failure.tooLarge }
        let last = bytes.count - 22
        guard bytes.startIndex == 0, last >= 0 else { throw Failure.invalidArchive }
        // Every fixed header is bounds checked before accessing its fields.
        func word(_ offset: Int) -> Int { Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 }
        func long(_ offset: Int) -> Int { word(offset) | word(offset + 2) << 16 }

        let count = word(last + 10)
        let central = long(last + 16)
        guard long(last) == 0x0605_4B50, long(last + 4) == 0,
              word(last + 8) == count, count > 1, central + long(last + 12) == last,
              word(last + 20) == 0 else { throw Failure.invalidArchive }

        var seen = Set<String>()
        var files = [String: Data](), directories = Set<String>()
        var record = central, local = 0
        for i in 0..<count {
            try Task.checkCancellation()
            guard record + 46 <= last, local + 30 <= central,
                  long(record) == 0x0201_4B50, word(record + 4) == 20,
                  word(record + 6) == 20, word(record + 8) == 0x0800, word(record + 10) == 0,
                  long(record + 20) == long(record + 24), long(record + 30) == 0, long(record + 34) == 0,
                  long(record + 42) == local, long(local) == 0x0403_4B50,
                  bytes[(local + 4)..<(local + 30)] == bytes[(record + 6)..<(record + 32)]
            else { throw Failure.invalidArchive }

            let length = word(record + 28)
            let start = local + 30 + length
            let end = start + long(record + 24)
            let next = record + 46 + length
            guard next <= last, end <= central, length <= 1_024,
                  bytes[(local + 30)..<start] == bytes[(record + 46)..<next],
                  let raw = String(data: bytes[(record + 46)..<next], encoding: .utf8),
                  raw.hasPrefix("Lists/"), (i == 0) == (raw == "Lists/") else { throw Failure.invalidArchive }
            let folder = raw.hasSuffix("/")
            let path = String(raw.dropFirst(6).dropLast(folder && i > 0 ? 1 : 0))
            guard long(record + 38) == (folder ? 0x10 : 0), !folder || end == start,
                  Int(LibraryCRC32.checksum(bytes[start..<end])) == long(record + 16)
            else { throw Failure.invalidArchive }

            if i > 0 {
                let parts = path.split(separator: "/", omittingEmptySubsequences: false)
                guard !path.isEmpty, parts.count <= 64,
                      parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 }),
                      !path.contains("\\"), !path.contains(":"),
                      !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }),
                      seen.insert(path.lowercased()).inserted,
                      parts.count == 1 || directories.contains(parts.dropLast().joined(separator: "/"))
                else { throw Failure.invalidArchive }
                if folder { directories.insert(path) }
                else { files[path] = bytes[start..<end] }
            }
            record = next
            local = end
        }
        guard local == central, record == last else { throw Failure.invalidArchive }
        self.files = files
        self.directories = directories
        size = bytes.count
    }
}
