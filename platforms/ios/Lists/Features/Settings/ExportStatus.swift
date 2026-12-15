import Foundation

struct LibraryExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

enum ExportStatus: Equatable {
    case idle, preparing, checking, saved(String), imported(String)

    var isBusy: Bool {
        self == .preparing || self == .checking
    }

    var message: String? {
        switch self {
        case .idle: nil
        case .preparing: "Preparing ZIP…"
        case .checking: "Checking Library…"
        case .saved(let name): "Saved \(name)"
        case .imported(let name): "Imported \(name)"
        }
    }
}
