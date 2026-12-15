import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ExportLibraryView: View {
    let store: ItemStore

    @State private var status: ExportStatus = .idle
    @State private var share: LibraryExportFile?
    @State private var file: LibraryExportFile?
    @State private var choosing = false
    @State private var review: LibraryTransfer?
    @State private var error: String?

    var body: some View {
        Form {
            if let message = status.message {
                Section {
                    HStack {
                        if status.isBusy {
                            ProgressView()
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .accessibilityHidden(true)
                        }
                        Text(message)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings.library.status")
                }
            }
            Section {
                Button {
                    export(toFiles: true)
                } label: {
                    Label("Save a Copy…", systemImage: "folder")
                }
                .accessibilityIdentifier("settings.library.save")
                Button {
                    export(toFiles: false)
                } label: {
                    Label("Share a Copy…", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("settings.exportLibrary.run")
            } header: {
                Text("Export Library")
            } footer: {
                Text("The ZIP includes Markdown documents, list settings, attachments, files and Recently Deleted. Anyone with the ZIP can read them.")
            }
            Section {
                Button { choosing = true } label: {
                    Label(store.canReceiveLibrary ? "Import Library…" : "Check an Export…", systemImage: "doc.zipper")
                }
                .accessibilityIdentifier("settings.library.import")
            } header: {
                Text("Import Library")
            } footer: {
                if store.canReceiveLibrary {
                    Text("Choose an original Lists ZIP up to 128 MiB. Review it before importing an independent copy on this device. Changes won’t sync.")
                } else {
                    Text("Review a ZIP here or import it on a device with a new, empty Inbox. To add a document, choose Import Markdown from Home.")
                }
            }
        }
        .disabled(status.isBusy)
        .navigationTitle("Library Transfer")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.exportLibrary.screen")
        .sheet(item: $share) { export in
            ActivityView(items: [export.url])
        }
        .sheet(item: $file) { export in
            LibraryCopyPicker(url: export.url) { destination in
                if let destination { status = .saved(destination.lastPathComponent) }
                file = nil
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.zip]) { result in
            do { check(try result.get()) }
            catch { report(error) }
        }
        .sheet(item: $review) { transfer in
            LibraryTransferReview(transfer: transfer, store: store) {
                status = .imported(transfer.name)
            }
        }
        .itemMutationErrorAlert($error, title: "Library Transfer")
    }

    private func export(toFiles: Bool) {
        guard !status.isBusy else { return }
        status = .preparing
        Task {
            do {
                let export = LibraryExportFile(url: try await store.exportLibrary())
                status = .idle
                if toFiles {
                    file = export
                } else {
                    share = export
                }
            } catch { report(error) }
        }
    }

    private func check(_ url: URL) {
        guard !status.isBusy else { return }
        status = .checking
        Task {
            do {
                review = try await LibraryTransfer.review(url)
                status = .idle
            } catch { report(error) }
        }
    }

    private func report(_ problem: Error) {
        status = .idle
        guard !(problem is CancellationError), (problem as? CocoaError)?.code != .userCancelled else { return }
        error = problem.localizedDescription
    }
}

struct LibraryTransferReview: View {
    let transfer: LibraryTransfer
    let store: ItemStore
    let imported: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var receiving = false
    @State private var error: String?

    private var summary: LibraryTransfer.Summary { transfer.summary }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(transfer.name).font(.headline)
                            Text(ByteCountFormatter.string(fromByteCount: Int64(transfer.archive.size), countStyle: .file))
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "doc.zipper").foregroundStyle(.tint)
                    }
                } footer: {
                    Text("Importing creates a separate copy. Changes won’t sync between devices.")
                }

                Section {
                    LabeledContent("Lists", value: summary.lists.formatted())
                    if summary.notes > 0 { LabeledContent("Notes", value: summary.notes.formatted()) }
                    if summary.tasks > 0 { LabeledContent("Tasks", value: summary.tasks.formatted()) }
                    if summary.events > 0 { LabeledContent("Events", value: summary.events.formatted()) }
                    if summary.files > 0 { LabeledContent("Files", value: summary.files.formatted()) }
                    if summary.attachments > 0 { LabeledContent("Attachments", value: summary.attachments.formatted()) }
                    if summary.deleted > 0 { LabeledContent("Recently Deleted", value: summary.deleted.formatted()) }
                } footer: {
                    Text("Top level · " + summary.roots.prefix(5).formatted(.list(type: .and)) + (summary.roots.count > 5 ? "…" : ""))
                        .lineLimit(3)
                }

                if summary.alerts > 0 {
                    Section {
                        LabeledContent("Items with Alerts", value: summary.alerts.formatted())
                    } footer: {
                        Text("After import, reminders can alert on both devices if notifications are allowed.")
                    }
                }
                if summary.connected > 0 {
                    Section {
                        LabeledContent("Calendar Copies", value: summary.connected.formatted())
                    } footer: {
                        Text("Calendar access and accounts stay on the original device.")
                    }
                }

                if receiving {
                    Section { ProgressView("Importing Library…") }
                } else if store.canReceiveLibrary {
                    Section {
                        Button(summary.alerts == 0 ? "Import Library" : "Import with Reminders", action: receive)
                            .accessibilityIdentifier("settings.library.confirm")
                    } footer: {
                        Text("Only import ZIP files you trust. This copy will take the place of the empty Inbox.")
                    }
                } else {
                    Section {
                        Label("Current Library Protected", systemImage: "lock")
                    } footer: {
                        Text("This device already has a library. To import this ZIP, choose it on a device with a new, empty Inbox.")
                    }
                }
            }
            .listSectionSpacing(.compact)
            .navigationTitle("Review Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.canReceiveLibrary ? "Cancel" : "Done") { dismiss() }
                        .accessibilityIdentifier("settings.library.cancel")
                        .disabled(receiving)
                }
            }
            .interactiveDismissDisabled(receiving)
            .itemMutationErrorAlert($error, title: "Library Transfer")
        }
    }

    private func receive() {
        guard !receiving else { return }
        receiving = true
        Task {
            defer { receiving = false }
            do {
                try await store.receiveLibrary(transfer)
                imported()
                dismiss()
            } catch let problem as LibraryArchive.Failure {
                if problem == .laterWrite { imported() }
                self.error = problem.localizedDescription
            } catch {
                self.error = LibraryArchive.Failure.failed.localizedDescription
            }
        }
    }
}

/// The ZIP already has its own stable filename. Give the system the
/// finished file URL so even large archives can be copied directly.
private struct LibraryCopyPicker: UIViewControllerRepresentable {
    let url: URL
    let finished: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finished: (URL?) -> Void
        init(finished: @escaping (URL?) -> Void) { self.finished = finished }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            finished(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            finished(nil)
        }
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
