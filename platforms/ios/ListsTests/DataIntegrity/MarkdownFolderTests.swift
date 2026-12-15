import Foundation
import Testing
@testable import Lists

struct MarkdownFolderTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Notes-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    @Test func createsOneOrdinaryFolderAtATimeAndLeavesExistingDataAlone() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = MarkdownFolder(url: root)
        let top = try await folder.createFolder(in: [], proposedName: "  Trips  ")
        let nested = try await folder.createFolder(in: top, proposedName: "2027.01 🌏")
        #expect(top == ["Trips"] && nested == ["Trips", "2027.01 🌏"])
        let empty = try await folder.contents(of: nested)
        #expect(empty.isEmpty)
        let page = try await folder.create(in: nested, proposedName: "Plan", bytes: Data("Private".utf8))
        let contents = try await folder.contents(of: top)
        #expect(contents.map(\.name) == ["2027.01 🌏"] && contents.allSatisfy(\.isDirectory))
        await #expect(throws: MarkdownFolder.Failure.nameInUse) {
            try await folder.createFolder(in: top, proposedName: "2027.01 🌏")
        }
        await #expect(throws: MarkdownFolder.Failure.nameInUse) {
            try await folder.createFolder(in: nested, proposedName: "Plan.md")
        }
        let reopened = try await folder.read(in: nested, name: page.name)
        #expect(reopened.source.bytes == page.source.bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Trips"])
    }

    @Test func directoryCreationRejectsHiddenOrPackageNamesAndMissingOrLinkedParents() async throws {
        let root = try directory()
        let other = try directory()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: other)
        }
        let folder = MarkdownFolder(url: root)
        for name in ["", " ", ".", "..", ".files", "a/b", "a\\b", "a:b", "a\nb",
                     "\0", "Test.app", "Library.bundle", String(repeating: "🌻", count: 65)] {
            #expect(throws: MarkdownFolder.Failure.invalidFolderName) { try MarkdownFolder.folderName(name) }
        }
        let fm = FileManager.default
        try fm.createSymbolicLink(at: root.appendingPathComponent("Alias"), withDestinationURL: other)
        for path in [["Missing"], ["Alias"], [".."], ["/"]] {
            await #expect(throws: (any Error).self) { try await folder.createFolder(in: path, proposedName: "Plans") }
        }
        #expect(try fm.contentsOfDirectory(atPath: root.path) == ["Alias"])
        #expect(try fm.contentsOfDirectory(atPath: other.path).isEmpty)
    }

    @Test func navigatingOneLevelAtATimeFiltersHiddenAndLinkedEntries() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = FileManager.default
        let child = root.appendingPathComponent("Archive 2025", isDirectory: true)
        try manager.createDirectory(at: child, withIntermediateDirectories: false)
        for file in ["Read 12.MD", ".staging.md", "Read 2.markdown", "Data.json", "Trip.md.bak"] {
            try Data("## \(file)".utf8).write(to: root.appendingPathComponent(file))
        }
        try Data("私のノート\n".utf8).write(to: child.appendingPathComponent("Meeting 🛠.md"))
        try manager.createSymbolicLink(at: root.appendingPathComponent("Link.md"),
                                       withDestinationURL: root.appendingPathComponent("Read 12.MD"))
        try manager.createSymbolicLink(at: root.appendingPathComponent("Shortcut"), withDestinationURL: child)
        let folder = MarkdownFolder(url: root)
        let entries = try await folder.contents(of: [])
        #expect(entries.map(\.name) == ["Archive 2025", "Read 2.markdown", "Read 12.MD"])
        let nested = try await folder.contents(of: ["Archive 2025"])
        #expect(nested.map(\.name) == ["Meeting 🛠.md"])
        let page = try await folder.read(in: ["Archive 2025"], name: "Meeting 🛠.md")
        #expect(page.source.text == "私のノート\n")
        await #expect(throws: (any Error).self) { try await folder.read(in: [], name: "Link.md") }
        await #expect(throws: (any Error).self) { try await folder.contents(of: ["Shortcut"]) }
        await #expect(throws: (any Error).self) { try await folder.contents(of: [".."]) }
        await #expect(throws: (any Error).self) { try await folder.read(in: [], name: "Archive 2025/Meeting 🛠.md") }
        #expect(try manager.contentsOfDirectory(atPath: root.path).count == 8)
    }

    @Test func nativeSourceEditsPreserveForeignMetadataLineEndingsAndOriginalName() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Ferry.markdown")
        let yaml = "\u{feff}---\r\ncustom: &alias [a, b]\r\nunused: *alias # quoted\r\n---\r\n"
        let body = "# Trip 🛳\r\n\r\n![[Route.png]]\r\n- [ ] Pack\r\n"
        try Data((yaml + body).utf8).write(to: url)
        let folder = MarkdownFolder(url: root)
        let first = try await folder.read(in: [], name: url.lastPathComponent)
        #expect(first.source.text.hasPrefix("---\ncustom: &alias"))
        #expect(try first.source.encoding(first.source.text) == Data((yaml + body).utf8))
        let draft = first.source.text.replacingOccurrences(of: "[ ] Pack", with: "[x] Pack\n- [ ] Call")
        let saved = try await folder.save(draft, over: first)
        let expected = yaml + body.replacingOccurrences(of: "[ ] Pack", with: "[x] Pack\r\n- [ ] Call")
        #expect(try Data(contentsOf: url) == Data(expected.utf8))
        #expect(saved.source.bytes == Data(expected.utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [url.lastPathComponent])
        let second = try await folder.save(first.source.text, over: saved)
        #expect(second.source.bytes == first.source.bytes)
        #expect(try Data(contentsOf: url) == first.source.bytes)
    }

    @Test func anotherEditorChangingOnlyInvisibleBytesStopsTheSaveAndAllowsACopy() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = MarkdownFolder(url: root)
        let original = try await folder.create(in: [], proposedName: "  Cars  ", bytes: Data("Cafe\u{301}\n".utf8))
        #expect(original.name == "Cars.md")
        let url = root.appendingPathComponent(original.name)
        let external = Data("Café\n".utf8)
        try external.write(to: url, options: .atomic)
        #expect(original.source.hasChanges("Café\n"))
        await #expect(throws: MarkdownFolder.Failure.changed) {
            try await folder.save("List\n", over: original)
        }
        await #expect(throws: MarkdownFolder.Failure.nameInUse) {
            try await folder.create(in: [], proposedName: "Cars.md", bytes: Data())
        }
        let copy = try await folder.create(in: [], proposedName: "Cars copy.md", bytes: Data("List\n".utf8))
        #expect(copy.source.text == "List\n")
        #expect(try Data(contentsOf: url) == external)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["Cars copy.md", "Cars.md"])
    }

    @Test func anExternalMoveOrLinkSwapNeverRecreatesOrReplacesThePath() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = MarkdownFolder(url: root)
        let page = try await folder.create(in: [], proposedName: "Note", bytes: Data("Original".utf8))
        let path = root.appendingPathComponent(page.name)
        let moved = root.appendingPathComponent("Moved.md")
        let manager = FileManager.default
        try manager.moveItem(at: path, to: moved)
        await #expect(throws: (any Error).self) { try await folder.save("My notes", over: page) }
        #expect(!manager.fileExists(atPath: path.path))
        try manager.createSymbolicLink(at: path, withDestinationURL: moved)
        await #expect(throws: (any Error).self) { try await folder.save("My notes", over: page) }
        await #expect(throws: (any Error).self) {
            try await folder.create(in: [], proposedName: page.name, bytes: Data("Wrong".utf8))
        }
        #expect(try manager.destinationOfSymbolicLink(atPath: path.path) == moved.path)
        #expect(try Data(contentsOf: moved) == page.source.bytes)
    }

    @Test(arguments: ["", "  ", ".private", "../Outside.md", "Folder/File", "Back\\slash",
                      "key:field", "abc\ndef", "Nul\0Char", String(repeating: "🌱", count: 80)])
    func namesStayInsideTheChosenFolder(name: String) {
        #expect(throws: MarkdownFolder.Failure.invalidName) { try MarkdownFolder.filename(name) }
    }

    @Test func concurrentSavesToTheSamePageDoNotSilentlyReplaceEachOther() async throws {
        let root = try directory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = MarkdownFolder(url: root)
        let second = MarkdownFolder(url: root)
        let page = try await first.create(in: [], proposedName: "Trip", bytes: Data("Start".utf8))
        let other = try await second.read(in: [], name: page.name)
        await #expect(throws: MarkdownFolder.Failure.unavailable) {
            try await second.save("Wrong session", over: page)
        }
        let successful = try await withThrowingTaskGroup(of: String?.self) { group in
            for (folder, loaded, draft) in [(first, page, "Train"), (second, other, "Ferry")] {
                group.addTask {
                    do { return try await folder.save(draft, over: loaded).source.text }
                    catch MarkdownFolder.Failure.changed { return nil }
                }
            }
            var saved: [String] = []
            for try await value in group { if let value { saved.append(value) } }
            return saved
        }
        let current = try await second.read(in: [], name: page.name)
        #expect(successful == [current.source.text])
        #expect(["Train", "Ferry"].contains(current.source.text))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [page.name])
    }

    @Test func replacingAnOpenDirectoryWithASymlinkIsRejected() async throws {
        let root = try directory()
        let outside = try directory()
        let manager = FileManager.default
        defer {
            try? manager.removeItem(at: root)
            try? manager.removeItem(at: outside)
        }
        let nested = root.appendingPathComponent("Drafts")
        try manager.createDirectory(at: nested, withIntermediateDirectories: false)
        let folder = MarkdownFolder(url: root)
        let page = try await folder.create(in: ["Drafts"], proposedName: "Cars", bytes: Data("Today".utf8))
        let untouched = outside.appendingPathComponent(page.name)
        try page.source.bytes.write(to: untouched)
        try manager.moveItem(at: nested, to: root.appendingPathComponent("History"))
        try manager.createSymbolicLink(at: nested, withDestinationURL: outside)
        await #expect(throws: (any Error).self) { try await folder.save("New text", over: page) }
        await #expect(throws: (any Error).self) {
            try await folder.create(in: ["Drafts"], proposedName: "New", bytes: Data())
        }
        #expect(try Data(contentsOf: untouched) == page.source.bytes)
        #expect(try manager.contentsOfDirectory(atPath: outside.path) == [page.name])
    }

    @Test func sourcePreservesMixedBreaksAndRejectsBinaryOrOversizeEdits() throws {
        let raw = "One\r\nTwo\nThree\rFour"
        let source = try MarkdownSource(Data(raw.utf8))
        #expect(try source.encoding("New\nOne\nTwo\nThree\nFour") == Data(("New\r\n" + raw).utf8))
        #expect(try source.encoding("One\nThree\nFour") == Data("One\r\nThree\rFour".utf8))
        #expect(try source.encoding("One\nTwo!\nThree\nFour") == Data("One\r\nTwo!\nThree\rFour".utf8))
        #expect(throws: PortableMarkdown.Failure.notText) { try MarkdownSource(Data([0xff, 0x01])) }
        #expect(throws: PortableMarkdown.Failure.notText) { try MarkdownSource(Data([0x61, 0, 0x62])) }
        #expect(throws: PortableMarkdown.Failure.tooLarge) {
            try MarkdownSource(Data(repeating: 0x61, count: PortableMarkdown.byteLimit + 1))
        }
        let windows = try MarkdownSource(Data("\r\n".utf8))
        #expect(throws: PortableMarkdown.Failure.tooLarge) {
            try windows.encoding(String(repeating: "\n", count: PortableMarkdown.byteLimit / 2 + 1))
        }
    }
}
