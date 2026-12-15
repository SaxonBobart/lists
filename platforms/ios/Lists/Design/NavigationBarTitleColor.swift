import SwiftUI
import UIKit

/// Applies a per-view UINavigationItem appearance so that the navigation
/// bar's title (both inline and large) renders in the supplied color,
/// without leaking the appearance to other screens. Walks up to the
/// SwiftUI host's parent UIViewController and writes its `navigationItem`
/// appearances directly — those are scoped to that view controller's
/// stack frame.
///
/// Used to colour each list / smart-list screen's title in its own
/// accent (e.g. Inbox = blue title, Today = blue title, Work = orange
/// title). Adapted from the archive's modifier; uses the default
/// system font (no SF Rounded) so it matches the app-wide
/// `.fontDesign(.default)`.
extension View {
    func navigationBarTitleColor(_ color: Color) -> some View {
        background(NavBarTitleConfigurator(color: UIColor(color)))
    }
}

private struct NavBarTitleConfigurator: UIViewControllerRepresentable {
    let color: UIColor

    func makeUIViewController(context: Context) -> Configurator {
        let vc = Configurator()
        vc.titleColor = color
        return vc
    }

    func updateUIViewController(_ uiViewController: Configurator, context: Context) {
        uiViewController.titleColor = color
        uiViewController.applyAppearance()
    }

    final class Configurator: UIViewController {
        var titleColor: UIColor = .label

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            applyAppearance()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applyAppearance()
        }

        fileprivate func applyAppearance() {
            guard let host = self.parent else { return }
            let appearance = UINavigationBarAppearance()
            appearance.configureWithDefaultBackground()
            appearance.largeTitleTextAttributes = [
                .font: UIFont.systemFont(ofSize: 34, weight: .bold),
                .foregroundColor: NavigationTitleColor.adaptive(titleColor, large: true)
            ]
            appearance.titleTextAttributes = [
                .font: UIFont.systemFont(ofSize: 17, weight: .semibold),
                .foregroundColor: NavigationTitleColor.adaptive(titleColor, large: false)
            ]
            host.navigationItem.standardAppearance = appearance
            host.navigationItem.scrollEdgeAppearance = appearance
            host.navigationItem.compactAppearance = appearance
            host.navigationItem.compactScrollEdgeAppearance = appearance
        }
    }
}

/// A swatch that works on an icon can disappear as small text over a
/// glass bar. Keep the hue and move only too-faint titles towards the
/// current label colour. The list's actual tint and controls stay unchanged.
enum NavigationTitleColor {
    static func adaptive(_ tint: UIColor, large: Bool, on background: UIColor = .systemBackground,
                         tintOpacity: CGFloat = 0) -> UIColor {
        UIColor { traits in
            let original = tint.resolvedColor(with: traits)
            let resolvedBackground = background.resolvedColor(with: traits)
            let label = UIColor.label.resolvedColor(with: traits)
            let minimum = traits.accessibilityContrast == .high ? 7.0 : (large ? 3.0 : 4.5)
            // Catalyst's label is translucent. It supplies the hue of the
            // endpoint, while the contrast calculation produces opaque ink.
            guard let source = RGB(original), let base = RGB(resolvedBackground),
                  let ink = RGB(label.withAlphaComponent(1)) else { return label }
            let luminance = base.mixed(with: source, amount: tintOpacity).luminance
            if source.contrast(with: luminance) >= minimum { return original }
            for step in 1...24 {
                let candidate = source.mixed(with: ink, amount: CGFloat(step) / 24)
                if candidate.contrast(with: luminance) >= minimum + 0.04 { return candidate.color }
            }
            return ink.color
        }
    }

    struct RGB {
        let r, g, b: CGFloat

        init?(_ color: UIColor) {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha), alpha == 1 else { return nil }
            r = min(1, max(0, red))
            g = min(1, max(0, green))
            b = min(1, max(0, blue))
        }

        private init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) { self.r = r; self.g = g; self.b = b }
        var color: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }

        // Relative luminance and contrast in sRGB, WCAG 2.2.
        var luminance: Double {
            func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }

        func contrast(with base: Double) -> Double {
            let value = luminance
            return (max(base, value) + 0.05) / (min(base, value) + 0.05)
        }

        func mixed(with other: Self, amount: CGFloat) -> Self {
            Self(r + (other.r - r) * amount, g + (other.g - g) * amount, b + (other.b - b) * amount)
        }
    }
}
