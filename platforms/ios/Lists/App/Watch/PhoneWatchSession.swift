#if os(iOS) && !targetEnvironment(macCatalyst)
import Foundation
import Observation
import WatchConnectivity

/// Activate early so a wrist action works even on a cold iPhone launch.
/// A paired installation alone doesn't start publishing a personal schedule.
/// The watch requests one when opened. Switching watches ends that session.
@MainActor final class PhoneWatchSession: NSObject, WCSessionDelegate {
    static let shared = PhoneWatchSession()

    private let library = ListsLibrary.shared
    private lazy var commands = WatchCommandHandler(
        library: library, captures: ShortcutLibrary(library: library),
        journalURL: URL.applicationSupportDirectory.appending(path: "Watch/Receipts.plist")
    )
    private var connection: WCSession?
    private var requested = false
    private var observing = false
    private var publication: Task<Void, Never>?
    private var generation = UUID()

    func start() {
        #if DEBUG
        let process = ProcessInfo.processInfo
        guard StorageRoot.sampleDirectory(in: process.arguments) == nil,
              !process.arguments.contains("--ui-testing-reset-data"),
              process.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil else { return }
        #endif
        guard WCSession.isSupported(), connection == nil else { return }
        let session = WCSession.default
        connection = session
        session.delegate = self
        session.activate()
    }

    private var active: WCSession? {
        guard let connection, connection.activationState == .activated,
              connection.isPaired, connection.isWatchAppInstalled else { return nil }
        return connection
    }

    func publishSoon() {
        guard requested, active != nil else { return }
        observeNextChange()
        publication?.cancel()
        publication = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) }
            catch { return }
            guard let self, self.requested, self.active != nil else { return }
            _ = await self.publish()
        }
    }

    private func observeNextChange() {
        guard !observing else { return }
        observing = true
        withObservationTracking {
            _ = library.store.items
            _ = library.store.lists
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observing = false
                self?.publishSoon()
            }
        }
    }

    private func publish() async -> WatchMessage {
        let current = generation
        guard requested, active != nil else { return .unavailable }
        do {
            try await library.prepare()
            guard !Task.isCancelled, library.store.isLoaded, library.store.loadIssues.isEmpty,
                  !library.store.hasPendingDeletionRecovery, !library.store.hasPendingRestoreRecovery else {
                return .unavailable
            }
            observeNextChange()
            let lists = library.store.lists
            let defaultID = AutoListPreferences().resolvedDefaultCaptureList(in: lists)?.id
            let agenda = try await WatchAgendaBuilder.make(items: library.store.items, lists: lists, defaultListID: defaultID)
            guard !Task.isCancelled, let active, current == generation else { return .unavailable }
            let message = WatchMessage.agenda(agenda)
            if let data = try? message.encoded() {
                // A foreground refresh can still reply if context transfer is unavailable.
                try? active.updateApplicationContext([WatchMessage.key: data])
            }
            return message
        } catch { return .unavailable }
    }

    private func reply(to data: Data) async -> WatchMessage {
        guard let request = try? WatchMessage.decode(data) else { return .unavailable }
        switch request {
        case .refresh:
            guard active != nil else { return .unavailable }
            requested = true
            publication?.cancel()
            return await publish()
        case .command(let command):
            let current = generation
            if active != nil { requested = true }
            let receipt = await commands.handle(command)
            if current == generation { publishSoon() }
            return .receipt(receipt)
        case .unavailable, .receipt, .agenda:
            return .unavailable
        }
    }

    private func endSession() {
        requested = false
        generation = UUID()
        publication?.cancel()
        publication = nil
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState,
                             error: (any Error)?) {
        Task { @MainActor in self.publishSoon() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {
        Task { @MainActor in self.endSession() }
    }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        Task { @MainActor in
            self.endSession()
            self.connection?.activate()
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            if self.active == nil { self.endSession() }
            else { self.publishSoon() }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data,
                             replyHandler: @escaping (Data) -> Void) {
        // The Objective-C delegate omits Sendable on its escaping reply.
        // Transfer it exactly once, without retaining or calling it on this
        // delegate queue. Remove this boundary when the SDK annotates the block.
        nonisolated(unsafe) let respond = replyHandler
        Task { @MainActor in
            let response = await self.reply(to: messageData)
            respond((try? response.encoded()) ?? Data())
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let data = userInfo[WatchMessage.key] as? Data else { return }
        Task { @MainActor in
            let current = self.generation
            let response = await self.reply(to: data)
            guard WatchMessage.supportsBackgroundTransfers, current == self.generation,
                  case .receipt = response, let active = self.active,
                  let bytes = try? response.encoded() else { return }
            active.transferUserInfo([WatchMessage.key: bytes])
        }
    }
}
#endif
