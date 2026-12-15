#if os(tvOS) || (os(iOS) && !targetEnvironment(macCatalyst))
import Foundation
import Network

/// A short-lived DeviceDiscoveryUI application service. End the presentation
/// if the other app disappears before delivering the final stop message.
@MainActor final class TelevisionConnection {
    private let connection: NWConnection
    private let receive: (TelevisionMessage) -> Void
    private let onClose: () -> Void
    private var decoder = TelevisionMessage.Decoder()
    private var heartbeat: Task<Void, Never>?
    private var live = false
    private var closed = false
    private var lastHeard = ContinuousClock.now

    init(_ connection: NWConnection, receive: @escaping (TelevisionMessage) -> Void, onClose: @escaping () -> Void) {
        self.connection = connection
        self.receive = receive
        self.onClose = onClose
    }

    func start(request: TelevisionMessage? = nil) {
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                switch state {
                case .ready:
                    guard !self.live else { return }
                    self.live = true
                    self.lastHeard = .now
                    if let request { self.send(request) }
                    self.readNext()
                case .cancelled, .failed: self.close()
                case .waiting where self.live: self.close()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(4)) }
                catch { break }
                guard let self, !self.closed else { break }
                if self.lastHeard.duration(to: .now) >= .seconds(12) {
                    self.close()
                    break
                }
                if self.live { self.send(.keepAlive) }
            }
        }
    }

    func send(_ message: TelevisionMessage) {
        guard !closed else { return }
        guard live, let bytes = try? message.framed() else { close(); return }
        connection.send(content: bytes, completion: .contentProcessed { [weak self] error in
            if error != nil { Task { @MainActor [weak self] in self?.close() } }
        })
    }

    private func readNext() {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] bytes, _, complete, error in
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                do {
                    if let bytes {
                        for message in try self.decoder.append(bytes) {
                            guard !self.closed else { return }
                            self.lastHeard = .now
                            if case .stop = message { self.close(); return }
                            self.receive(message)
                        }
                    }
                    if error != nil || complete { self.close() }
                    else { self.readNext() }
                } catch { self.close() }
            }
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        heartbeat?.cancel()
        heartbeat = nil
        connection.stateUpdateHandler = nil
        if live, let bytes = try? TelevisionMessage.stop.framed() {
            connection.send(content: bytes, completion: .idempotent)
        }
        connection.cancel()
        onClose()
    }
}
#endif
