import Foundation
import Network
import Observation

@MainActor @Observable final class TelevisionReceiver {
    enum Stage: Equatable {
        case home, connecting, waiting(String), showing(TelevisionList), disconnected
    }

    private(set) var stage: Stage = .home
    @ObservationIgnored private var link: TelevisionConnection?
    @ObservationIgnored private var screen = TelevisionScreen()
    @ObservationIgnored private var current: UUID?

    func connect(to endpoint: NWEndpoint) {
        stop()
        let id = UUID()
        current = id
        let code = String(format: "%04d", Int.random(in: 0...9_999))
        let connection = NWConnection(to: endpoint, using: .applicationService)
        let session = TelevisionConnection(connection) { [weak self] message in
            self?.received(message, id: id, code: code)
        } onClose: { [weak self] in
            guard let self, self.current == id else { return }
            self.stop(disconnected: true)
        }
        stage = .connecting
        link = session
        session.start(request: .request(code))
    }

    private func received(_ message: TelevisionMessage, id: UUID, code: String) {
        guard id == current else { return }
        screen.receive(message)
        if screen.ended { stop(disconnected: true) }
        else if let list = screen.list {
            if case .showing = stage { return }
            stage = .showing(list)
            link?.send(.shown)
        } else if stage == .connecting {
            stage = .waiting(code)
        }
    }

    func stop(disconnected: Bool = false) {
        current = nil
        stage = disconnected ? .disconnected : .home
        screen = TelevisionScreen()
        let previous = link
        link = nil
        previous?.close()
    }

    #if DEBUG
    func waitForSample() { stage = .waiting("2604") }

    func loadSample(_ list: TelevisionList) {
        stop()
        let id = UUID()
        current = id
        stage = .connecting
        received(.keepAlive, id: id, code: "2604")
        received(.show(list), id: id, code: "2604")
    }
    #endif
}
