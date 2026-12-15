import SwiftUI

extension View {
    /// Leave floating controls in the system material for the current device.
    /// On visionOS the background carries depth and the control has a separate
    /// gaze target. On iOS and Mac keep the existing interactive Liquid Glass.
    @ViewBuilder
    func floatingSurface<S: InsettableShape>(
        in shape: S, tint: Color? = nil, interactive: Bool = false
    ) -> some View {
        #if os(visionOS)
        let surface = background(tint ?? .clear, in: shape)
            .glassBackgroundEffect(in: shape)
        if interactive {
            surface.contentShape(.hoverEffect, shape).hoverEffect(.highlight)
        } else {
            surface
        }
        #else
        let glass = tint.map { Glass.regular.tint($0) } ?? .regular
        glassEffect(interactive ? glass.interactive() : glass, in: shape)
        #endif
    }
}
