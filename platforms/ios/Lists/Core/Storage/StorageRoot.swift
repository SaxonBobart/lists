import Foundation

/// Resolves the on-disk root for the Lists library.
///
/// On iOS this is `<app sandbox>/Documents/Lists/` — app-private (NOT in
/// Files.app, NOT iCloud Drive). See `AGENTS.md` for the storage policy.
public enum StorageRoot {
    public static func defaultListsDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        #if DEBUG
        if let name = sampleDirectory(in: ProcessInfo.processInfo.arguments) {
            return docs.appendingPathComponent(name, isDirectory: true)
        }
        #endif
        return docs.appendingPathComponent("Lists", isDirectory: true)
    }

    #if DEBUG
    /// Only recognized development fixtures get an isolated directory.
    static func sampleDirectory(in arguments: [String]) -> String? {
        if arguments.contains("--reminder-sample-data") {
            return "Lists-Reminder-Samples-V1"
        }
        if arguments.contains("--linked-document-sample-data") {
            return "Lists-Linked-Samples-V1"
        }
        if arguments.contains("--top-reveal-property-sample-data") {
            return "Lists-Top-Reveal-Properties-V1"
        }
        if arguments.contains("--document-first-sample-data") {
            return "Lists-Document-First-Samples-V1"
        }
        if arguments.contains("--collection-navigation-sample-data") {
            return "Lists-Collection-Navigation-Samples-V1"
        }
        if arguments.contains("--note-property-sample-data") {
            return "Lists-Note-Property-Samples-V1"
        }
        if arguments.contains("--attachment-sample-data") {
            return "Lists-Attachment-Samples-V2"
        }
        return nil
    }
    #endif
}
