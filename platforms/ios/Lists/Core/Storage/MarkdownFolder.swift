import Foundation
import UniformTypeIdentifiers

/// A picker grant lives only in the open browser. Nothing below this URL
/// becomes part of the private library without a separate import review.
struct MarkdownFolder: Identifiable, Sendable {
    let id = UUID()
    let url: URL

    struct Entry: Identifiable, Sendable, Hashable {
        let name: String
        let isDirectory: Bool
        var id: String { name }
    }

    struct Document: Identifiable, Sendable, Hashable {
        let id = UUID()
        let folderID: UUID
        let directory: [String]
        let name: String
        let source: MarkdownSource

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    /// Resolve names only. A file in the folder cannot grant permission to
    /// open a URL, traverse a link on disk or reach above the chosen folder.
    /// The normal coordinated read rechecks every component at selection.
    struct Reference: Sendable, Hashable {
        let directory: [String]
        let name: String
        let fragment: String?

        var displayPath: String {
            let path = (directory + [name]).joined(separator: "/")
            return fragment.map { path + "#" + $0 } ?? path
        }
    }

    static func resolve(_ destination: String, relativeTo file: Document) -> Reference? {
        guard destination.utf8.count <= 4_096 else { return nil }
        let parts = destination.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let path = parts.first, !path.isEmpty, !path.hasPrefix("/"), !path.contains("?") else { return nil }
        let names = path.split(separator: "/", omittingEmptySubsequences: false)
        guard let last = names.last, let name = last.removingPercentEncoding,
              allowedName(name), isMarkdown(name) else { return nil }
        var directory = file.directory
        for part in names.dropLast() {
            guard let decoded = part.removingPercentEncoding else { return nil }
            switch decoded {
            case ".": continue
            case "..":
                guard directory.popLast() != nil else { return nil }
            default:
                guard allowedName(decoded) else { return nil }
                directory.append(decoded)
            }
        }
        guard directory != file.directory || name != file.name else { return nil }
        var fragment: String?
        if parts.count == 2 && !parts[1].isEmpty {
            guard let decoded = parts[1].removingPercentEncoding,
                  decoded.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            fragment = decoded
        }
        return .init(directory: directory, name: name, fragment: fragment)
    }

    enum Failure: LocalizedError, Equatable {
        case unavailable, invalidName, invalidFolderName, nameInUse, changed, writeFailed

        var errorDescription: String? {
            switch self {
            case .unavailable:
                "This file or folder isn’t available. Check that it’s downloaded, then open the folder again."
            case .invalidName:
                "Use a file name without slashes, a leading period or a line break."
            case .invalidFolderName:
                "Choose a folder name without a leading period, slashes, line breaks or a package extension."
            case .nameInUse:
                "A file or folder already has this name. Choose another name."
            case .changed:
                "This file has changed since you opened it. Save a copy to keep both versions."
            case .writeFailed:
                "Lists couldn’t save in this folder. Check that you can write to it or save a copy elsewhere."
            }
        }
    }

    @concurrent func contents(of directory: [String]) async throws -> [Entry] {
        try coordinate(in: directory) { location in
            let urls = try FileManager.default.contentsOfDirectory(
                at: location, includingPropertiesForKeys: Array(Self.keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
            var result: [Entry] = []
            for child in urls {
                try Task.checkCancellation()
                let name = child.lastPathComponent
                guard Self.allowedName(name), let type = try? Self.directoryType(at: child),
                      type || Self.isMarkdown(name) else { continue }
                result.append(Entry(name: name, isDirectory: type))
            }
            return result.sorted { left, right in
                if left.isDirectory != right.isDirectory { return left.isDirectory }
                return left.name.localizedStandardCompare(right.name) == .orderedAscending
            }
        }
    }

    @concurrent func read(in directory: [String], name: String) async throws -> Document {
        try coordinate(in: directory, name: name) { location in
            guard try !Self.directoryType(at: location) else { throw Failure.unavailable }
            let bytes = try PortableMarkdown.regularFileBytes(at: location)
            try Task.checkCancellation()
            return Document(folderID: id, directory: directory, name: name, source: try MarkdownSource(bytes))
        }
    }

    static func folderName(_ proposed: String) throws -> String {
        let name = proposed.trimmingCharacters(in: .whitespaces)
        guard allowedName(name), name.utf8.count <= 255 else { throw Failure.invalidFolderName }
        let suffix = (name as NSString).pathExtension
        if !suffix.isEmpty, let type = UTType(filenameExtension: suffix, conformingTo: .directory),
           type.conforms(to: .package) || type.conforms(to: .bundle) {
            throw Failure.invalidFolderName
        }
        return name
    }

    /// Coordinate a change to the parent. Never create missing ancestors,
    /// reuse an existing folder or replace a file with a matching name.
    @concurrent func createFolder(in directory: [String], proposedName: String) async throws -> [String] {
        let name = try Self.folderName(proposedName)
        return try coordinate(in: directory, writing: true) { parent in
            let destination = parent.appendingPathComponent(name, isDirectory: true)
            let manager = FileManager.default
            let path = destination.path
            guard !manager.fileExists(atPath: path) else { throw Failure.nameInUse }
            do {
                try manager.createDirectory(at: destination, withIntermediateDirectories: false)
            } catch {
                if (error as? CocoaError)?.code == .fileWriteFileExists || manager.fileExists(atPath: path) {
                    throw Failure.nameInUse
                }
                throw Failure.writeFailed
            }
            return directory + [name]
        }
    }

    static func filename(_ proposed: String) throws -> String {
        let trimmed = proposed.trimmingCharacters(in: .whitespaces)
        guard allowedName(trimmed) else { throw Failure.invalidName }
        let name = isMarkdown(trimmed) ? trimmed : trimmed + ".md"
        guard name.utf8.count <= 255 else { throw Failure.invalidName }
        return name
    }

    /// This path is used for new files and for retaining a conflicting draft.
    /// A collision is never permission to replace an existing file.
    @concurrent func create(in directory: [String], proposedName: String, bytes: Data) async throws -> Document {
        let name = try Self.filename(proposedName)
        let source = try MarkdownSource(bytes)
        return try coordinate(in: directory, name: name, writing: true) { location in
            do {
                try bytes.write(to: location, options: .withoutOverwriting)
            } catch {
                if (error as? CocoaError)?.code == .fileWriteFileExists
                    || FileManager.default.fileExists(atPath: location.path) {
                    throw Failure.nameInUse
                }
                throw Failure.writeFailed
            }
            return Document(folderID: id, directory: directory, name: name, source: source)
        }
    }

    /// Compare raw bytes inside the same coordinated write as replacement.
    /// Unknown frontmatter, comments, line endings and invisible edits count.
    @concurrent func save(_ draft: String, over document: Document) async throws -> Document {
        guard document.folderID == id else { throw Failure.unavailable }
        let bytes = try document.source.encoding(draft)
        let next = try MarkdownSource(bytes)
        return try coordinate(in: document.directory, name: document.name, writing: true) { location in
            guard try !Self.directoryType(at: location) else { throw Failure.changed }
            let manager = FileManager.default
            let staging = location.deletingLastPathComponent().appendingPathComponent(".lists-\(UUID()).tmp")
            do {
                try bytes.write(to: staging, options: .withoutOverwriting)
            } catch { throw Failure.writeFailed }
            defer { try? manager.removeItem(at: staging) }
            guard try PortableMarkdown.regularFileBytes(at: location) == document.source.bytes else {
                throw Failure.changed
            }
            try Task.checkCancellation()
            do {
                _ = try manager.replaceItemAt(location, withItemAt: staging)
            } catch { throw Failure.writeFailed }
            return Document(folderID: id, directory: document.directory, name: document.name, source: next)
        }
    }

    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isRegularFileKey, .isAliasFileKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey
    ]

    private static func allowedName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".")
            && name.rangeOfCharacter(from: .controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "/\\:"))) == nil
    }

    private static func isMarkdown(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".md") || lower.hasSuffix(".markdown")
    }

    private static func directoryType(at url: URL) throws -> Bool {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try fresh.resourceValues(forKeys: keys)
        guard values.isSymbolicLink != true, values.isAliasFile != true,
              values.isPackage != true, values.isHidden != true,
              values.isDirectory == true || values.isRegularFile == true else { throw Failure.unavailable }
        return values.isDirectory == true
    }

    private func directoryURL(_ components: [String]) throws -> URL {
        guard url.isFileURL, try Self.directoryType(at: url) else { throw Failure.unavailable }
        var current = url
        for part in components {
            guard Self.allowedName(part) else { throw Failure.unavailable }
            current.appendPathComponent(part, isDirectory: true)
            guard try Self.directoryType(at: current) else { throw Failure.unavailable }
        }
        let library = StorageRoot.defaultListsDirectory().resolvingSymlinksInPath().standardizedFileURL.path
        let path = current.resolvingSymlinksInPath().standardizedFileURL.path
        guard path != library, !path.hasPrefix(library + "/") else { throw Failure.unavailable }
        return current
    }

    private func coordinate<Value>(
        in directory: [String], name: String? = nil, writing: Bool = false,
        _ action: (URL) throws -> Value
    ) throws -> Value {
        guard url.isFileURL else { throw Failure.unavailable }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let parent = try directoryURL(directory)
        var proposed = parent
        if let name {
            guard Self.allowedName(name), Self.isMarkdown(name) else { throw Failure.invalidName }
            proposed.appendPathComponent(name, isDirectory: false)
        }
        try Task.checkCancellation()
        var error: NSError?
        var outcome: Result<Value, Error>?
        func access(_ coordinated: URL) {
            outcome = Result {
                try Task.checkCancellation()
                let checked = try directoryURL(directory)
                let actual = name == nil ? coordinated : coordinated.deletingLastPathComponent()
                guard actual.standardizedFileURL.path == checked.standardizedFileURL.path,
                      name == nil || coordinated.lastPathComponent == name else { throw Failure.unavailable }
                return try action(coordinated)
            }
        }
        let coordinator = NSFileCoordinator()
        if writing {
            coordinator.coordinate(writingItemAt: proposed, options: name == nil ? [] : .forReplacing, error: &error, byAccessor: access)
        } else {
            coordinator.coordinate(readingItemAt: proposed, options: [], error: &error, byAccessor: access)
        }
        guard error == nil, let outcome else { throw Failure.unavailable }
        return try outcome.get()
    }
}
