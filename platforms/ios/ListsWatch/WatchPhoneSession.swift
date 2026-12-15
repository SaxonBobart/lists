import Foundation
import WatchConnectivity

/// The watch is a client of the paired iPhone. Foreground messages are fast,
/// background transfers can arrive later, and both carry the same command ID.
@MainActor final class WatchPhoneSession: NSObject, WCSessionDelegate {
    private weak var library: WatchLibrary?
    private var connection: WCSession?
    private var activating = false
    private var sending: UUID?
    private var attempted: Set<UUID> = []
    private var requesting = false
    private var draining: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var observation: NSKeyValueObservation?

    init(library: WatchLibrary) {
        self.library = library
    }

    func start() {
        guard WCSession.isSupported() else { library?.setReachable(false); return }
        let session = WCSession.default
        connection = session
        session.delegate = self
        observation = session.observe(\.hasContentPending) { [weak self] _, _ in
            Task { @MainActor in self?.checkBackgroundTasks() }
        }
        activateIfNeeded()
    }

    private func activateIfNeeded() {
        guard let connection, connection.activationState == .notActivated, !activating else { return }
        activating = true
        connection.activate()
    }

    private var active: WCSession? {
        guard let connection, connection.activationState == .activated else { return nil }
        return connection
    }

    func synchronize() {
        guard let active else { activateIfNeeded(); return }
        attempted.removeAll()
        library?.setReachable(active.isReachable)
        if let bytes = active.receivedApplicationContext[WatchMessage.key] as? Data { receive(bytes) }
        if active.isReachable, !requesting, let request = try? WatchMessage.refresh.encoded() {
            requesting = true
            library?.setRefreshing(true)
            active.sendMessageData(request) { [weak self] reply in
                Task { @MainActor in self?.refreshed(reply) }
            } errorHandler: { [weak self] _ in
                Task { @MainActor in self?.refreshed(nil) }
            }
        }
        sendPending()
    }

    private func refreshed(_ data: Data?) {
        requesting = false
        library?.setRefreshing(false)
        if let data { receive(data) }
        else { library?.setReachable(false) }
    }

    func sendPending() {
        guard let active else { activateIfNeeded(); return }
        guard let waiting = library?.outbox?.waiting, !waiting.isEmpty else { return }
        guard active.isReachable else {
            library?.setReachable(false)
            for command in waiting { transfer(command, via: active) }
            return
        }
        guard sending == nil,
              let command = waiting.first(where: { !attempted.contains($0.id) }),
              let data = try? WatchMessage.command(command).encoded() else { return }
        sending = command.id
        attempted.insert(command.id)
        active.sendMessageData(data) { [weak self] response in
            Task { @MainActor in self?.finished(command, reply: response) }
        } errorHandler: { [weak self] _ in
            Task { @MainActor in self?.finished(command, reply: nil) }
        }
    }

    private func finished(_ command: WatchCommand, reply: Data?) {
        guard sending == command.id else { return }
        sending = nil
        if let reply, let message = try? WatchMessage.decode(reply),
           case .receipt(let receipt) = message, receipt.applies(to: command) {
            library?.received(message)
        } else if let active {
            library?.setReachable(false)
            transfer(command, via: active)
        }
        sendPending()
    }

    private func transfer(_ command: WatchCommand, via session: WCSession) {
        guard WatchMessage.supportsBackgroundTransfers,
              let bytes = try? WatchMessage.command(command).encoded(),
              !session.outstandingUserInfoTransfers.contains(where: {
                  guard let data = $0.userInfo[WatchMessage.key] as? Data,
                        case let .command(queued) = try? WatchMessage.decode(data) else { return false }
                  return queued.id == command.id
              }) else { return }
        session.transferUserInfo([WatchMessage.key: bytes])
    }

    private func receive(_ data: Data) {
        guard let message = try? WatchMessage.decode(data) else { return }
        library?.received(message)
    }

    /// Keep SwiftUI's watchConnectivity task alive through activation and the
    /// queued delegate callbacks. Cancellation also releases the async stream.
    func finishBackgroundDelivery() async {
        guard connection != nil else { return }
        activateIfNeeded()
        let id = UUID()
        let changes = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        draining[id] = changes.continuation
        defer {
            changes.continuation.finish()
            draining[id] = nil
        }
        await Task.yield()
        checkBackgroundTasks()
        for await _ in changes.stream { break }
    }

    private func checkBackgroundTasks() {
        guard !activating, active?.hasContentPending != true else { return }
        for continuation in draining.values { continuation.yield() }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: (any Error)?) {
        Task { @MainActor in
            self.activating = false
            if self.active != nil { self.synchronize() }
            else { self.library?.setReachable(false) }
            self.checkBackgroundTasks()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.synchronize() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let data = context[WatchMessage.key] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let data = userInfo[WatchMessage.key] as? Data else { return }
        Task { @MainActor in self.receive(data) }
    }
}
