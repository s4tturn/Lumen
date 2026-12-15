import SwiftUI

enum DebugChrome {

    static let defaultBorderShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    // Deterministic rotation instead of a per-view RNG draw:
    // surface borders are created per row/card/page in DEBUG, and
    // Double.random syscalls those inits into launch noise.
    private static let palette: [Color] = [
        Color(hue: 0.0, saturation: 0.95, brightness: 1),
        Color(hue: 0.16, saturation: 0.95, brightness: 1),
        Color(hue: 0.33, saturation: 0.95, brightness: 1),
        Color(hue: 0.5, saturation: 0.95, brightness: 1),
        Color(hue: 0.66, saturation: 0.95, brightness: 1),
        Color(hue: 0.83, saturation: 0.95, brightness: 1)
    ]

    private static var nextIndex = 0

    @MainActor
    static func randomBrightColor() -> Color {
        let color = palette[nextIndex % palette.count]
        nextIndex += 1
        return color
    }
}

struct DebugSurfaceBorder<S: Shape>: ViewModifier {
    let shape: S
    @State private var borderColor: Color = DebugChrome.randomBrightColor()

    func body(content: Content) -> some View {
        content.overlay {
            #if DEBUG
            if ScreenshotMode.isEnabled {
                EmptyView()
            } else {
                shape.stroke(borderColor, lineWidth: 2)
            }
            #else
            EmptyView()
            #endif
        }
    }
}

extension View {

    @ViewBuilder
    func debugSurfaceBorder<S: Shape>(_ shape: S = DebugChrome.defaultBorderShape) -> some View {
        #if DEBUG
        modifier(DebugSurfaceBorder(shape: shape))
        #else
        self
        #endif
    }
}
