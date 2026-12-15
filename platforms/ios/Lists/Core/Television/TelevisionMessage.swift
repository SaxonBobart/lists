import Foundation

/// The payload is the preview approved on the sending device. Row numbers
/// are only meaningful in this snapshot. No document IDs or bodies cross.
struct TelevisionList: Codable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable { case task, event, note }

    struct Row: Codable, Sendable, Identifiable, Equatable {
        let id: Int
        let title: String
        let kind: Kind
        let group: String?
        let flagged: Bool
        let schedule: String?

        var symbol: String {
            switch kind {
            case .task: "circle"
            case .note: "note.text"
            case .event: "calendar"
            }
        }
    }

    static let rowLimit = 50
    let title: String
    let rows: [Row]
    let omitted: Int

    var valid: Bool {
        !title.isEmpty && title.utf8.count <= 200 && !rows.isEmpty && rows.count <= Self.rowLimit
            && omitted >= 0 && omitted <= Int.max - rows.count
            && rows.enumerated().allSatisfy { index, item in
                item.id == index && !item.title.isEmpty && item.title.utf8.count <= 480
                    && (item.group?.utf8.count ?? 0) <= 120 && (item.schedule?.utf8.count ?? 0) <= 160
            }
    }
}

enum TelevisionMessage: Codable, Equatable, Sendable {
    case request(String)
    case show(TelevisionList)
    case shown
    case keepAlive
    case stop

    static let service = "Lists-Room-Display"
    static let maximumBytes = 96 * 1_024

    enum Failure: Error { case invalid, oversize }

    private struct Packet: Codable {
        let version: Int
        let message: TelevisionMessage
    }

    var valid: Bool {
        switch self {
        case .request(let code): code.utf8.count == 4 && code.utf8.allSatisfy { (48...57).contains($0) }
        case .show(let list): list.valid
        case .shown, .keepAlive, .stop: true
        }
    }

    func framed() throws -> Data {
        guard valid else { throw Failure.invalid }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(Packet(version: 1, message: self))
        guard bytes.count <= Self.maximumBytes else { throw Failure.oversize }
        var count = UInt32(bytes.count).bigEndian
        var result = withUnsafeBytes(of: &count) { Data($0) }
        result.append(bytes)
        return result
    }

    /// Network streams can fragment a header or deliver several frames at once.
    /// Reject an invalid length before reserving any space for its payload.
    struct Decoder {
        private var pending = Data()

        mutating func append(_ bytes: Data) throws -> [TelevisionMessage] {
            guard bytes.count <= TelevisionMessage.maximumBytes + 4 else { throw Failure.oversize }
            pending.append(bytes)
            var result: [TelevisionMessage] = []
            while pending.count >= 4 {
                let length = pending.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
                guard length > 0, length <= TelevisionMessage.maximumBytes else { throw Failure.oversize }
                guard pending.count >= length + 4 else { break }
                let frame = pending.dropFirst(4).prefix(length)
                let packet = try PropertyListDecoder().decode(Packet.self, from: Data(frame))
                guard packet.version == 1 && packet.message.valid else { throw Failure.invalid }
                result.append(packet.message)
                pending.removeFirst(length + 4)
            }
            return result
        }
    }
}

/// Only the phone's local approval of a specific preview can produce .show.
struct TelevisionApproval {
    enum State: Equatable {
        case waiting, reviewing(String), sending, showing, ended
    }

    private(set) var state: State = .waiting

    @discardableResult
    mutating func receive(_ message: TelevisionMessage) -> Bool {
        guard message.valid else { state = .ended; return false }
        switch (state, message) {
        case (.waiting, .request(let code)): state = .reviewing(code)
        case (.sending, .shown): state = .showing
        case (.reviewing, .keepAlive), (.sending, .keepAlive), (.showing, .keepAlive): break
        default: state = .ended
        }
        return state != .ended
    }

    mutating func approve(_ preview: TelevisionList, matching code: String) -> TelevisionMessage? {
        guard state == .reviewing(code), preview.valid else { return nil }
        state = .sending
        return .show(preview)
    }
}

struct TelevisionScreen {
    private(set) var list: TelevisionList?
    private(set) var ended = false

    mutating func receive(_ message: TelevisionMessage) {
        guard !ended else { return }
        switch message {
        case .show(let list) where self.list == nil && list.valid: self.list = list
        case .keepAlive: break
        default:
            list = nil
            ended = true
        }
    }
}
