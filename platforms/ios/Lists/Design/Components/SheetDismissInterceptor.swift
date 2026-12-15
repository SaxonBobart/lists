import SwiftUI
import UIKit

/// Hidden bridge that lets a SwiftUI sheet intercept the swipe-to-dismiss
/// gesture. When `preventDismiss` is `true` we set
/// `isModalInPresentation = true` on the sheet's view controller — that's
/// what makes UIKit actually consult the delegate — and the delegate
/// rejects the dismissal. UIKit then fires `presentationControllerDidAttempt
/// ToDismiss`, which calls `onAttempt` so the caller can show the discard
/// popover. Set `preventDismiss` back to `false` before calling
/// `dismiss()` to actually let the sheet close.
struct SheetDismissInterceptor: UIViewRepresentable {
    let preventDismiss: Bool
    let onAttempt: () -> Void

    func makeUIView(context: Context) -> BridgeView {
        let view = BridgeView()
        view.coordinator = context.coordinator
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: BridgeView, context: Context) {
        context.coordinator.preventDismiss = preventDismiss
        context.coordinator.onAttempt = onAttempt
        uiView.installIfNeeded()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleUIView(_ uiView: BridgeView, coordinator: Coordinator) {
        uiView.coordinator = nil
        coordinator.uninstall()
    }

    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        private(set) weak var presentedVC: UIViewController?
        private weak var previousDelegate: (any UIAdaptivePresentationControllerDelegate)?
        private var previousModalState = false
        var preventDismiss: Bool = false {
            didSet { presentedVC?.isModalInPresentation = preventDismiss }
        }
        var onAttempt: () -> Void = {}

        func install(on controller: UIViewController) {
            if presentedVC !== controller {
                uninstall()
                previousModalState = controller.isModalInPresentation
                presentedVC = controller
            }
            controller.isModalInPresentation = preventDismiss
            if let presentation = controller.presentationController, presentation.delegate !== self {
                previousDelegate = presentation.delegate
                presentation.delegate = self
            }
        }

        func uninstall() {
            if let controller = presentedVC, controller.presentationController?.delegate === self {
                controller.presentationController?.delegate = previousDelegate
                controller.isModalInPresentation = previousModalState
            }
            presentedVC = nil
            previousDelegate = nil
        }

        func presentationControllerShouldDismiss(_ controller: UIPresentationController) -> Bool {
            !preventDismiss
        }

        func presentationControllerDidAttemptToDismiss(_ controller: UIPresentationController) {
            onAttempt()
        }
    }

    final class BridgeView: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            installIfNeeded()
            // SwiftUI sometimes re-asserts the presentation controller's
            // delegate after we install ours; re-install on the next runloop.
            DispatchQueue.main.async { [weak self] in
                self?.installIfNeeded()
            }
        }

        /// A picker can be on top of this sheet. Follow only this window's
        /// presentations and install on the one that contains the bridge.
        /// While detached, wait for didMoveToWindow instead of guessing.
        func installIfNeeded() {
            guard let coordinator, let window else { return }
            // Catalyst can move a sheet into its own window. Its root
            // may already be the presented controller. Walk outwards
            // from the actual view to avoid unrelated sheets.
            var responder = next
            while let current = responder, current !== window {
                if let host = current as? UIViewController,
                   host.presentingViewController != nil,
                   host.presentationController?.presentedViewController === host {
                    coordinator.install(on: host)
                    return
                }
                responder = current.next
            }
            var candidate = window.rootViewController?.presentedViewController
            while let controller = candidate {
                if let content = controller.viewIfLoaded, isDescendant(of: content) {
                    coordinator.install(on: controller)
                    return
                }
                candidate = controller.presentedViewController
            }
        }
    }
}
