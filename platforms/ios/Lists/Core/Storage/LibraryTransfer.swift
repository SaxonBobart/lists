import Foundation
import Yams

/// A one-time transfer to an untouched installation. This snapshot has no
/// file-provider URL, and can't be reconstructed from just the counts.
struct LibraryTransfer: Identifiable, Sendable {
    typealias Failure = LibraryArchive.Failure
    let id = UUID()
    let name: String
    let archive: LibraryArchive
    let summary: Summary
    let listIDs: Set<String>
    let itemIDs: Set<UUID>

    struct Summary: Equatable, Sendable {
        var lists = 0, tasks = 0, events = 0, notes = 0
        var files = 0, attachments = 0, deleted = 0
        var alerts = 0, connected = 0
        var roots: [String] = []
    }

    @concurrent static func review(_ url: URL) async throws -> Self {
        let archive: LibraryArchive
        do { archive = try await LibraryArchive.read(url) }
        catch let failure as Failure { throw failure }
        catch is CancellationError { throw CancellationError() }
        catch { throw Failure.unavailable }
        return try Self(archive: archive, name: url.lastPathComponent)
    }

    init(archive: LibraryArchive, name: String) throws {
        var result = Summary()
        var paths: [String: String] = [:]
        var lists: [String: ItemList] = [:]
        var documents: [UUID: Item] = [:]
        var locations: [UUID: String] = [:]
        var textSize = 0
        var filePaths = Set<String>()
        var deletedPaths = Set<String>()
        for (path, data) in archive.files {
            try Task.checkCancellation()
            let folder = (path as NSString).deletingLastPathComponent
            let leaf = (path as NSString).lastPathComponent
            if folder == "Attachments" || folder == ".attachments-trash" {
                guard !leaf.hasPrefix(".") else { throw Failure.incomplete }
                if folder == "Attachments" { result.attachments += 1 }
                continue
            }
            if folder.hasSuffix("/.files") || folder.hasPrefix(".files-trash/") {
                guard !leaf.hasPrefix(".") else { throw Failure.incomplete }
                if folder.hasSuffix("/.files") {
                    filePaths.insert(path)
                    result.files += 1
                } else {
                    deletedPaths.insert(path)
                    result.deleted += 1
                }
                continue
            }

            textSize += data.count
            guard textSize <= LibraryArchive.textLimit else { throw Failure.tooLarge }
            guard data.count <= PortableMarkdown.byteLimit else { throw Failure.incomplete }
            if path == ".standalone-files.json" { continue }
            if leaf == ".list.yml", !folder.isEmpty {
                guard let text = String(data: data, encoding: .utf8),
                      PortableMarkdown.hasSafeStructure(text),
                      let list = try? YAMLDecoder().decode(ItemList.self, from: text),
                      !list.id.isEmpty, list.id.utf8.count <= 512,
                      !list.id.contains("/"), !list.id.contains("\\"),
                      !list.id.contains("\0"), list.id != ".", list.id != "..",
                      list.position.isFinite, list.lamport < Int64.max - 1_000_000,
                      Set(list.sections.map(\.id)).count == list.sections.count,
                      list.sections.allSatisfy({ $0.position.isFinite }),
                      list.databaseViews.allSatisfy({ view in
                          Set(view.filters.map(\.id)).count == view.filters.count &&
                          Set(view.sorts.map(\.id)).count == view.sorts.count
                      }),
                      paths.updateValue(folder, forKey: list.id) == nil else { throw Failure.incomplete }
                lists[folder] = list
            } else if leaf.hasSuffix(".md"), !folder.isEmpty {
                guard let file = try? PortableMarkdown.read(data, named: leaf), let id = file.originalID, locations.updateValue(folder, forKey: id) == nil,
                      Self.validScheduleAndOrdering(file.item),
                      documents.updateValue(file.item, forKey: id) == nil
                else { throw Failure.incomplete }
            } else {
                // In particular, never run someone else's recovery journals.
                throw Failure.incomplete
            }
        }

        guard let inbox = paths[ItemList.inboxId], let root = lists[inbox],
              root.parentId == nil, root.deletedAt == nil else { throw Failure.incomplete }
        for folder in archive.directories {
            if ["Attachments", ".attachments-trash", ".files-trash"].contains(folder) { continue }
            if folder.hasPrefix(".files-trash/"),
               UUID(uuidString: String(folder.dropFirst(".files-trash/".count))) != nil { continue }
            if folder.hasSuffix("/.files"), lists[String(folder.dropLast("/.files".count))] != nil { continue }
            guard let list = lists[folder], !((folder as NSString).lastPathComponent.hasPrefix(".")) else {
                throw Failure.incomplete
            }
            let parent = (folder as NSString).deletingLastPathComponent
            if parent.isEmpty {
                guard list.parentId == nil else { throw Failure.incomplete }
                if list.deletedAt == nil { result.roots.append(list.name) }
            } else {
                guard let containing = lists[parent], containing.id == list.parentId,
                      containing.deletedAt == nil || list.deletedAt != nil else { throw Failure.incomplete }
            }
            if list.deletedAt == nil { result.lists += 1 } else { result.deleted += 1 }
        }
        result.roots.sort { $0.localizedStandardCompare($1) == .orderedAscending }

        for item in documents.values {
            guard let path = paths[item.listId], path == locations[item.id], let owner = lists[path],
                  owner.deletedAt == nil || item.deletedAt != nil else { throw Failure.incomplete }
            var seen = Set<UUID>([item.id])
            var parentID = item.parentId
            while let id = parentID {
                guard seen.count < 128, seen.insert(id).inserted, let parent = documents[id],
                      parent.listId == item.listId, parent.deletedAt == nil || item.deletedAt != nil
                else { throw Failure.incomplete }
                parentID = parent.parentId
            }
            if item.deletedAt != nil { result.deleted += 1; continue }
            switch item.type {
            case .task: result.tasks += 1
            case .note: result.notes += 1
            case .event: result.events += 1
            }
            if item.calendarImport != nil { result.connected += 1 }
            if item.reminder?.enabled == true || item.triggers?.alarm?.enabled == true ||
                item.triggers?.location?.enabled == true { result.alerts += 1 }
        }
        if let index = archive.files[".standalone-files.json"] {
            guard let records = try? JSONDecoder().decode([StandaloneFile].self, from: index),
                  Set(records.map(\.id)).count == records.count else { throw Failure.incomplete }
            for record in records {
                guard record.recordID == nil || UUID(uuidString: record.id) != nil,
                      record.byteCount >= 0, !record.fileName.contains("/"), !record.fileName.contains("\\"),
                      !record.fileName.hasPrefix("."), (-1_000_000_000...1_000_000_000).contains(record.sortIndex)
                else { throw Failure.incomplete }
                if record.deletedAt == nil {
                    guard let folder = paths[record.listID],
                          filePaths.remove(folder + "/.files/" + record.fileName) != nil else { throw Failure.incomplete }
                } else {
                    guard let id = UUID(uuidString: record.id),
                          deletedPaths.remove(".files-trash/" + id.uuidString.lowercased() + "/" + record.fileName) != nil
                    else { throw Failure.incomplete }
                }
            }
        }
        guard deletedPaths.isEmpty else { throw Failure.incomplete }
        self.name = name
        self.archive = archive
        self.summary = result
        self.listIDs = Set(paths.keys)
        self.itemIDs = Set(documents.keys)
    }

    private static func validScheduleAndOrdering(_ item: Item) -> Bool {
        guard (-1_000_000_000...1_000_000_000).contains(item.sortIndex),
              Set(item.recurrenceOccurrences.map(\.id)).count == item.recurrenceOccurrences.count,
              Set(item.customProperties.map(\.id)).count == item.customProperties.count
        else { return false }
        if let early = item.reminder?.early, !(0...1_000_000).contains(early.value) { return false }
        if let location = item.triggers?.location {
            if let latitude = location.latitude, !(-90.0...90.0).contains(latitude) { return false }
            if let longitude = location.longitude, !(-180.0...180.0).contains(longitude) { return false }
            if let radius = location.radius, !(0.0...50_000_000.0).contains(radius) { return false }
        }
        if let series = item.recurrence {
            let fields = RRuleParts.parse(series.rrule)
            guard let interval = Int(fields["INTERVAL"] ?? "1"), (1...100_000).contains(interval),
                  series.rrule.utf8.count <= 4096, fields["FREQ"] != nil else { return false }
            for key in ["BYMONTH", "BYMONTHDAY", "BYSETPOS", "BYDAY"] {
                for part in (fields[key] ?? "").split(separator: ",") {
                    let number = key == "BYDAY" ? part.dropLast(2) : part
                    if !number.isEmpty && number.count > 4 { return false }
                }
            }
        }
        return true
    }
}

extension ItemList {
    var isFreshInbox: Bool {
        var original = Self.makeInbox()
        original.createdAt = createdAt
        original.modifiedAt = modifiedAt
        return self == original && abs(modifiedAt.timeIntervalSince(createdAt)) < 1
    }
}
