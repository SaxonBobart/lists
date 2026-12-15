#if os(iOS) && !targetEnvironment(macCatalyst)
import Foundation
import Network
import Observation

/// A request is scoped to one device-picker connection. Only the preview
/// explicitly approved on this device can leave it.
@MainActor @Observable final class TelevisionSharing {
    static let shared = TelevisionSharing()

    struct Request: Identifiable {
        let id: UUID
        let code: String
    }

    private(set) var request: Request?
    private(set) var displayed: TelevisionList?
    private(set) var confirmed = false
    private(set) var claimed = false
    @ObservationIgnored private var approval = TelevisionApproval()
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connection: TelevisionConnection?
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var connectionID: UUID?

    #if DEBUG
    func previewRequest() {
        guard connectionID == nil, listener == nil else { return }
        let id = UUID()
        connectionID = id
        received(.request("2604"), from: id)
    }
    #endif

    func start(onLaunch: Bool = false) {
        guard listener == nil else { return }
        #if DEBUG
        let process = ProcessInfo.processInfo
        guard process.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil,
              !process.arguments.contains("--ui-testing-reset-data") else { return }
        if StorageRoot.sampleDirectory(in: process.arguments) != nil {
            if onLaunch, process.arguments.contains("--television-preview") { previewRequest() }
            return
        }
        #endif
        guard let listener = try? NWListener(applicationService: TelevisionMessage.service) else { return }
        self.listener = listener
        listener.newConnectionHandler = { [weak self, weak listener] incoming in
            Task { @MainActor [weak self, weak listener] in
                guard let self, let listener, self.listener === listener, self.connectionID == nil else {
                    incoming.cancel()
                    return
                }
                self.accept(incoming)
            }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            if case .failed = state {
                Task { @MainActor [weak self, weak listener] in
                    guard let self, let listener, self.listener === listener else { return }
                    listener.cancel()
                    self.listener = nil
                }
            }
        }
        listener.start(queue: .main)
    }

    private func accept(_ incoming: NWConnection) {
        let id = UUID()
        connectionID = id
        let link = TelevisionConnection(incoming) { [weak self] message in
            self?.received(message, from: id)
        } onClose: { [weak self] in
            self?.stop(id)
        }
        connection = link
        link.start()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) }
            catch { return }
            self?.stop(id)
        }
    }

    private func received(_ message: TelevisionMessage, from id: UUID) {
        guard id == connectionID else { return }
        guard approval.receive(message) else { stop(id); return }
        if case .reviewing(let code) = approval.state, request == nil {
            request = Request(id: id, code: code)
            connection?.send(.keepAlive)
        } else if approval.state == .showing, !confirmed {
            timeout?.cancel()
            confirmed = true
        }
    }

    func claim(_ id: UUID) -> Bool {
        guard request?.id == id, !claimed else { return false }
        claimed = true
        return true
    }

    func show(_ preview: TelevisionList, for request: Request) {
        guard request.id == connectionID, claimed,
              let message = approval.approve(preview, matching: request.code) else { return }
        displayed = preview
        #if DEBUG
        if connection == nil {
            received(.shown, from: request.id)
            return
        }
        #endif
        connection?.send(message)
    }

    func stop(_ id: UUID) {
        guard connectionID == id else { return }
        let previous = connection
        connectionID = nil
        connection = nil
        timeout?.cancel()
        timeout = nil
        request = nil
        displayed = nil
        claimed = false
        confirmed = false
        approval = TelevisionApproval()
        previous?.close()
    }

    func stopDisplaying() {
        if let id = connectionID { stop(id) }
    }
}
#endif
