import Testing
import UIKit
@testable import Lists

@MainActor
@Suite(.serialized)
struct WindowLayoutTests {
    #if targetEnvironment(macCatalyst)
    @Test func menuTargetsSurviveOverlappingPresentationsAndStayInTheirOwnWindow() {
        let commands = MacMenuRequest()
        let second = MacMenuRequest()
        let first = DocumentFocusBridge()
        let draft = DocumentFocusBridge()
        let saved = DocumentFocusBridge()

        commands.show(first, capture: false)
        commands.show(draft, capture: true)
        commands.find()
        #expect(commands.input === draft && first.menuFindRequest == nil)
        commands.show(saved, capture: false)
        commands.hide(first)
        commands.hide(draft)
        #expect(commands.input === saved)
        commands.find()
        #expect(saved.menuFindRequest != nil && first.menuFindRequest == nil)
        #expect(second.input == nil && second.selection == nil)
        commands.hide(saved)
        commands.find()
        #expect(commands.selection == .find)
    }
    #endif

    @Test func accessoryHeightFollowsEachInsetIncludingZero() {
        final class Accessory: KeyboardGlassBar {
            var insets = UIEdgeInsets.zero
            override var safeAreaInsets: UIEdgeInsets { insets }
        }
        let bar = Accessory()
        for inset in [CGFloat(0), 21, 34, 12, 0] {
            bar.insets = UIEdgeInsets(top: 0, left: 0, bottom: inset, right: 0)
            bar.safeAreaInsetsDidChange()
            let expected = KeyboardGlassBar.pillHeight + 2 * KeyboardGlassBar.keyboardVerticalInset + inset
            #expect(bar.intrinsicContentSize.height == expected)
            #if os(visionOS)
            // SwiftUI sizes the ornament. Receiving a different safe-area inset
            // must not let the embedded UIView override its host's proposal.
            #expect(bar.bounds.height == KeyboardGlassBar.pillHeight + 2 * KeyboardGlassBar.keyboardVerticalInset)
            #else
            #expect(bar.bounds.height == expected)
            #endif
            #expect(bar.sizeThatFits(CGSize(width: 600, height: 30)) == CGSize(width: 600, height: expected))
        }
    }

    @Test func accessoryUsesItsOwnSafeEdgesExactlyOnce() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil; previous?.makeKeyAndVisible() }
        let bar = KeyboardGlassBar()
        host.view.addSubview(bar)
        host.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 35, bottom: 12, right: 19)
        host.view.layoutIfNeeded()
        for width in [host.view.bounds.width, host.view.bounds.width - 50, host.view.bounds.width] {
            let height = bar.intrinsicContentSize.height
            bar.frame = CGRect(x: 0, y: host.view.bounds.maxY - height, width: width, height: height)
            #if os(visionOS)
            // The representable's host recomputes its proposal after the
            // first frame establishes the actual insets of this window.
            let fitted = bar.sizeThatFits(bar.bounds.size).height
            bar.frame = CGRect(x: 0, y: host.view.bounds.maxY - fitted, width: width, height: fitted)
            #endif
            bar.layoutIfNeeded()
            let guide = bar.safeAreaLayoutGuide.layoutFrame
            let pill = try #require(bar.subviews.first { $0 is UIVisualEffectView })
            #expect(abs(pill.frame.minX - guide.minX - KeyboardGlassBar.edgeInset) < 1)
            #expect(abs(pill.frame.maxX - guide.maxX + KeyboardGlassBar.edgeInset) < 1)
            #expect(abs(pill.frame.maxY - guide.maxY + KeyboardGlassBar.keyboardVerticalInset) < 1)
            #expect(pill.frame.height == KeyboardGlassBar.pillHeight)
        }
    }

    @Test func onlyTheContainingSheetIsProtectedEvenWithANestedPicker() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer {
            root.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        let sheet = UIViewController()
        sheet.modalPresentationStyle = .pageSheet
        await withCheckedContinuation { continuation in
            root.present(sheet, animated: false) { continuation.resume() }
        }
        let sheetWindow = try #require(sheet.view.window)
        #if os(visionOS)
        // A system sheet has a separate window within the same presentation.
        #expect(sheetWindow !== window)
        #elseif !targetEnvironment(macCatalyst)
        #expect(sheetWindow === window)
        #endif
        #expect(root.presentedViewController === sheet)
        let presentation = try #require(sheet.presentationController)
        let coordinator = SheetDismissInterceptor.Coordinator()
        let bridge = SheetDismissInterceptor.BridgeView()
        var attempts = 0
        coordinator.onAttempt = { attempts += 1 }
        coordinator.preventDismiss = true
        bridge.coordinator = coordinator
        bridge.installIfNeeded()
        #expect(coordinator.presentedVC == nil)
        #expect(!sheet.isModalInPresentation)

        sheet.view.addSubview(bridge)
        try #require(bridge.window === sheetWindow)
        #expect(coordinator.presentedVC === sheet)
        #expect(sheet.isModalInPresentation)
        #expect(!coordinator.presentationControllerShouldDismiss(presentation))
        coordinator.presentationControllerDidAttemptToDismiss(presentation)
        #expect(attempts == 1)

        let picker = UIViewController()
        picker.modalPresentationStyle = .pageSheet
        await withCheckedContinuation { continuation in
            sheet.present(picker, animated: false) { continuation.resume() }
        }
        try #require(sheet.presentedViewController === picker)
        bridge.installIfNeeded()
        #expect(coordinator.presentedVC === sheet)
        #expect(picker.presentationController?.delegate !== coordinator)
        #expect(!picker.isModalInPresentation)
        coordinator.preventDismiss = false
        #expect(!sheet.isModalInPresentation)
        coordinator.preventDismiss = true
        #expect(sheet.isModalInPresentation)
        SheetDismissInterceptor.dismantleUIView(bridge, coordinator: coordinator)
        #expect(!sheet.isModalInPresentation)
        #expect(presentation.delegate !== coordinator)
        #expect(!picker.isModalInPresentation)
    }
}
