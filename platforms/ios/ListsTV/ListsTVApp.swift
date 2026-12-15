import DeviceDiscoveryUI
import Network
import SwiftUI

@main
struct ListsTVApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var receiver = TelevisionReceiver()

    var body: some Scene {
        WindowGroup {
            TelevisionHome(receiver: receiver)
                .onChange(of: phase) { _, phase in
                    if phase == .background { receiver.stop() }
                }
                #if DEBUG
                .onAppear {
                    let arguments = ProcessInfo.processInfo.arguments
                    if arguments.contains("--tv-sample-data") { receiver.loadSample(.example) }
                    else if arguments.contains("--tv-preview-request") { receiver.waitForSample() }
                }
                #endif
        }
    }
}

struct TelevisionHome: View {
    let receiver: TelevisionReceiver
    @State private var choosing = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            switch receiver.stage {
            case .home, .disconnected: start
            case .connecting, .waiting:
                waiting.onExitCommand { receiver.stop() }
            case .showing(let list):
                if phase == .active {
                    TelevisionDisplay(list: list) { receiver.stop() }
                        .privacySensitive()
                } else {
                    Color.black.ignoresSafeArea()
                }
            }
        }
        .fullScreenCover(isPresented: $choosing) {
            DevicePicker(.applicationService(name: TelevisionMessage.service)) { endpoint in
                choosing = false
                receiver.connect(to: endpoint)
            } label: {
                Label("Show a List", systemImage: "checklist")
            } fallback: {
                Button("Cancel") { choosing = false }
                    .accessibilityIdentifier("tv.device.cancel")
            } parameters: {
                .applicationService
            }
        }
    }

    private var start: some View {
        VStack(spacing: 28) {
            Image(systemName: "checklist")
                .font(.system(size: 96, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.blue)
                .accessibilityHidden(true)
            Text("Lists").font(.largeTitle.bold())
            Text(receiver.stage == .disconnected
                 ? "The display has ended. Choose a device to show another list."
                 : "Choose a list on your iPhone or iPad to show on this TV.")
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 900)
            Button("Choose Device", systemImage: "iphone") { choosing = true }
                .accessibilityIdentifier("tv.device")
                .padding(.top, 32)
        }
    }

    private var waiting: some View {
        VStack(spacing: 28) {
            if case .waiting(let code) = receiver.stage {
                Text("Open Lists on your device").font(.title.bold())
                Text(verbatim: code)
                    .font(.system(size: 128, weight: .medium, design: .rounded).monospacedDigit())
                    .accessibilityLabel(Text(verbatim: code.map(String.init).joined(separator: " ")))
                Text("Check this number on your iPhone or iPad, then choose a list and select Show.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 920)
            } else {
                ProgressView()
                Text("Connecting…").font(.title2)
            }
            Button("Cancel") { receiver.stop() }
                .accessibilityIdentifier("tv.connection.cancel")
                .padding(.top, 34)
        }
    }
}
