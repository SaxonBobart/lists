import Foundation
import Testing
@testable import Lists

struct MarkdownSourceIndexTests {
    private func document(_ text: String = "") throws -> MarkdownFolder.Document {
        .init(folderID: UUID(), directory: ["Travel"], name: "Trip.md", source: try MarkdownSource(Data(text.utf8)))
    }

    @Test func indexUsesCurrentSourceRangesIncludingFrontmatterAndNonBMPText() async throws {
        let source = """
        ---
        # Private comment
        links: "[not a link](Hidden.md)"
        tags: [🚆]
        ---

        # Weekend 🛳

        > ### **Stop** 1

        Two lines of
        heading
        -------

        ## Stop 1

        <pre>
        ## Not a heading
        [Example](Example.md)
        </pre>

        ~~~
        # Example
        [More](More.md)
        ~~~
        """
        let file = try document("\u{feff}" + source.replacingOccurrences(of: "\n", with: "\r\n"))
        let text = file.source.text + "\n\n## New in draft"
        let index = await MarkdownSourceIndex.build(text, file: file)
        #expect(index.headings.map(\.level) == [1, 3, 2, 2, 2])
        #expect(index.headings.map(\.title) == ["Weekend 🛳", "Stop 1", "Two lines of heading", "Stop 1", "New in draft"])
        #expect(index.links.isEmpty)
        let string = text as NSString
        #expect(index.heading("stop-1") == string.range(of: "> ### **Stop** 1\n"))
        #expect(index.heading("stop-1-1") == string.range(of: "## Stop 1\n"))
        #expect(index.heading("Two Lines Of Heading") == string.range(of: "Two lines of\nheading\n-------\n"))
        #expect(index.heading("new-in-draft") == string.range(of: "## New in draft"))
        #expect(index.heading("Not a heading") == nil)
        #expect(!file.source.text.contains("New in draft"))
    }

    @Test func onlyExplicitLocalMarkdownLinksAreIndexedOnceInReadingOrder() async throws {
        let file = try document()
        let text = """
        [**City** map](../Notes/City%20map.md#train)
        [Same destination](../Notes/City%20map.md#train)
        [Ferry](../Notes/City%20map.md#ferry)
        [Checklist][items]
        [](./Empty.md "lists:item:00000000-0000-0000-0000-000000000001")
        [Reference to a heading](#weekend)
        [Remote](https://example.com/Plan.md) [Email](mailto:example.md)
        ![Image](Secret.md) ![Alt [ignored](Nested.md)](other.jpg) [File](file:///private/Plan.md)
        [Parent](../.list.yml)
        `[Inline](Snippet.md)`

        [items]: Plans/Pack.markdown "bring this"
        """
        let index = await MarkdownSourceIndex.build(text, file: file)
        #expect(index.headings.isEmpty)
        #expect(index.links.map(\.label) == ["City map", "Ferry", "Checklist", "Empty.md"])
        #expect(index.links.map(\.target.displayPath) == [
            "Notes/City map.md#train", "Notes/City map.md#ferry", "Travel/Plans/Pack.markdown", "Travel/Empty.md"
        ])
        #expect(Set(index.links.map(\.id)).count == 4)
    }

    @Test func resolvingRelativeComponentsStaysWithinThePickedFolder() throws {
        let file = try document()
        let target = try #require(MarkdownFolder.resolve("../Maps/./East/../City%23one.MD#Train%20Station", relativeTo: file))
        #expect(target.directory == ["Maps"])
        #expect(target.name == "City#one.MD")
        #expect(target.fragment == "Train Station")
        let blocked = [
            "", "#trip", "Trip.md", "./Trip.md", "../Travel/Trip.md", "//server/map.md", "/map.md",
            "https://example.com/map.md", "file:///map.md", "lists:map.md", "custom%3Amap.md",
            "Map.md?download", "Map.md#bad%ZZ", "Map.md#%0A", "index.html", "Map.md/", "two//map.md", "Bad%ZZ.md",
            "Map%2Fpart.md", "Map%5Cpart.md", "Map%00.md", "Map%0A.md", "%2Froot.md",
            "folder/.private.md", ".hidden/info.md", "folder/%2Ehidden/info.md",
            "../../map.md", "%2E%2E/%2e%2e/map.md", "one/../../../map.md",
            String(repeating: "d", count: 4_096) + ".md"
        ]
        for path in blocked {
            #expect(MarkdownFolder.resolve(path, relativeTo: file) == nil, "Unexpected reference to \(path.prefix(64))")
        }
    }

    @Test func indexingDoesNotReadTargetsAndOpeningRevalidatesThePath() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let directory = root.appendingPathComponent("Notes")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let folder = MarkdownFolder(url: directory)
        let page = try await folder.create(in: [], proposedName: "Trip", bytes: Data("[Packing](Plans/Pack.md)".utf8))
        let index = await MarkdownSourceIndex.build(page.source.text, file: page)
        let target = try #require(index.links.first?.target)
        let outside = root.appendingPathComponent("Elsewhere")
        try manager.createDirectory(at: outside, withIntermediateDirectories: false)
        try Data("Different folder".utf8).write(to: outside.appendingPathComponent("Pack.md"))
        try manager.createSymbolicLink(at: directory.appendingPathComponent("Plans"), withDestinationURL: outside)
        await #expect(throws: (any Error).self) { try await folder.read(in: target.directory, name: target.name) }
        let same = try await folder.read(in: [], name: page.name)
        #expect(same.source.bytes == page.source.bytes)
    }

    @Test func markdownLinesCountOnlyRealLineEndings() throws {
        let text = "One\u{2028}paragraph\u{0085}continues\u{2029}here\r\n# Rail 🚊\r## Coast\n# End"
        let headings = DocumentMarkdownIndex.outline(title: "Trip", body: text).dropFirst()
        let lines = try headings.map { entry in
            guard case .body(let range) = entry.target else { throw MarkdownFolder.Failure.unavailable }
            return (text as NSString).substring(with: range)
        }
        #expect(lines == ["# Rail 🚊\r", "## Coast\n", "# End"])
    }

    @Test func underlinedHeadingsLeaveTheFollowingLineAlone() async throws {
        let file = try document()
        for (heading, after) in [("Station\n===\n", "Next paragraph"), ("Station\n---\n", "# Later"),
                                 ("> Station\n> ===\n", "> Another line"), ("Via\nStation\n---", ""),
                                 ("Via\nStation\n---\n", "---\n")] {
            let index = await MarkdownSourceIndex.build(heading + after, file: file)
            let first = try #require(index.headings.first)
            #expect(first.target == .body(NSRange(location: 0, length: heading.utf16.count)))
        }
    }

    #if DEBUG
    @Test func sampleFolderRequiresTheIsolatedLibraryAndAnExplicitRequest() async throws {
        let control = try await SampleData.sampleMarkdownFolder(arguments: ["--open-sample-folder"])
        let library = try await SampleData.sampleMarkdownFolder(arguments: ["--linked-document-sample-data"])
        #expect(control == nil && library == nil)
        let opened = try await SampleData.sampleMarkdownFolder(arguments: ["--linked-document-sample-data", "--open-sample-folder"])
        let folder = try #require(opened)
        defer { try? FileManager.default.removeItem(at: folder.url.deletingLastPathComponent()) }
        let page = try await folder.read(in: [], name: "Itinerary.md")
        let source = await MarkdownSourceIndex.build(page.source.text, file: page)
        let target = try #require(source.links.first?.target)
        let linked = try await folder.read(in: target.directory, name: target.name)
        let second = await MarkdownSourceIndex.build(linked.source.text, file: linked)
        let fragment = try #require(target.fragment)
        #expect(second.heading(fragment) != nil)
        #expect(second.links.first?.target.name == "Itinerary.md")
    }

    #endif

    @Test func repeatedHeadingsKeepTheirExistingAnchorRules() {
        let text = "# Foo\n# Foo\n# Foo-1\n# Foo\n" + String(repeating: "# Foo\n", count: 1_000)
        let headings = DocumentMarkdownIndex.outline(title: "Repeated", body: text).dropFirst()
        #expect(headings.prefix(4).map(\.anchor) == ["foo", "foo-1", "foo-1-1", "foo-2"])
        #expect(headings.last?.anchor == "foo-1002")
        #expect(Set(headings.map(\.anchor)).count == headings.count)
    }
}
