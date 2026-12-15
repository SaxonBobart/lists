import SwiftUI
import UIKit

/// Each body, table cell or inline editor keeps its own tools. On a phone or
/// Mac UIKit attaches the bar to text input. visionOS presents the same actions
/// beside the editor and leaves the system keyboard alone.
class ListsEditingTextView: UITextView {
    #if os(visionOS)
    var editingBar: KeyboardGlassBar?
    #else
    var editingBar: KeyboardGlassBar? {
        get { inputAccessoryView as? KeyboardGlassBar }
        set { inputAccessoryView = newValue }
    }
    #endif
}

#if os(visionOS)
struct EditingBarView: UIViewRepresentable {
    let bar: KeyboardGlassBar

    func makeUIView(context: Context) -> KeyboardGlassBar { bar }
    func updateUIView(_ uiView: KeyboardGlassBar, context: Context) {}
}

/// An ornament belongs to one document or draft. A neighbouring window
/// can't steal it and a late editing-ended event can't dismiss a new cell's bar.
struct SpatialEditingTools: ViewModifier {
    let bridge: DocumentFocusBridge
    let showingFormat: Bool
    @State private var activeField: ObjectIdentifier?
    @State private var bar: KeyboardGlassBar?

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { event in
                guard let field = event.object as? ListsEditingTextView, bridge.owns(field) else { return }
                activeField = ObjectIdentifier(field)
                bar = field.editingBar
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification)) { event in
                guard let field = event.object as? UITextView, activeField == ObjectIdentifier(field) else { return }
                activeField = nil
                bar = nil
            }
            .onDisappear {
                activeField = nil
                bar = nil
            }
            .ornament(visibility: bar == nil || showingFormat ? .hidden : .visible,
                      attachmentAnchor: .scene(.bottom)) {
                if let bar {
                    EditingBarView(bar: bar)
                        .id(ObjectIdentifier(bar))
                        .frame(width: 444, height: KeyboardGlassBar.pillHeight + 2 * KeyboardGlassBar.keyboardVerticalInset)
                        .glassBackgroundEffect(in: Capsule())
                }
            }
    }
}
#endif
