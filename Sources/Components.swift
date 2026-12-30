import AppKit
import SwiftUI

/// First SF Symbol that exists on this system.
func availableSymbol(_ candidates: [String], fallback: String) -> String {
    for name in candidates where NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil {
        return name
    }
    return fallback
}

/// Volume slider replicating Control Center's private `CapsuleSlider`
/// (ControlCenter.app: CapsuleSlider / CapsuleSliderMetrics / CapsuleSliderAppearance).
///
/// Metrics recovered from its Swift metadata and Assets.car:
/// - view height 40 pt (270×40 pt AX frame), capsule (`trackHeight`) 22 pt centered;
/// - fill capsule (`slider-fill`): 31×20 pt inside a 33×22 pt canvas (1 pt inset);
/// - outline (`slider-track-outline`): 33×22 pt ring, 11 pt stretchable caps;
/// - knob (`slider-knob`): 40×40 pt image = 20 pt white circle + baked shadow;
///   pressed state uses `slider-knob-pressed` (circle turns 240 gray, tighter shadow).
///
/// `hitPadding` (9 pt) makes the SwiftUI view 40 pt tall around the 22 pt capsule,
/// matching the system slider's reported AX frame.
struct FillSlider: View {
    @Binding var value: Double
    var height: CGFloat = 22
    var hitPadding: CGFloat = 0
    var symbol: String?
    var symbolSize: CGFloat = 12
    var symbolLeading: CGFloat = 6
    var label: String = "音量"
    var isEnabled: Bool = true
    var accessibilityID: String? = nil
    var onEditingChanged: (Bool) -> Void = { _ in }

    @State private var isDragging = false
    @Environment(\.colorScheme) private var colorScheme

    // Assets extracted from ControlCenter.app/Contents/Resources/Assets.car
    private static let knobImage = FillSlider.loadAsset("slider-knob", size: NSSize(width: 40, height: 40))
    private static let knobPressedImage = FillSlider.loadAsset("slider-knob-pressed", size: NSSize(width: 40, height: 40))

    private var iconColor: Color {
        colorScheme == .dark ? Color(white: 0.50) : Color(white: 0.72)
    }

    private static func loadAsset(_ name: String, size: NSSize) -> NSImage? {
        var url = Bundle.main.url(forResource: name, withExtension: "png")
        if url == nil {
            // Fallback for the offscreen render harness (not inside an app bundle).
            let dev = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Desktop/MultiVol/Sources/Assets/\(name).png")
            if FileManager.default.fileExists(atPath: dev.path) { url = dev }
        }
        guard let url, let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data) else { return nil }
        // The extracted renditions are @2x bitmaps: give the rep its point size
        // so SwiftUI sees a 2x image of the intended dimensions.
        rep.size = size
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let totalHeight = geo.size.height
            let clamped = min(max(value, 0), 1)
            let knobDiameter = max(height - 2, 8)
            let inset: CGFloat = 1
            let travel = max(width - knobDiameter - inset * 2, 1)
            let knobCenterX = inset + knobDiameter / 2 + travel * CGFloat(clamped)
            let knobSize: CGFloat = 40
            let shape = Capsule(style: .continuous)
            let showsKnob = isEnabled && FillSlider.knobImage != nil

            ZStack(alignment: .leading) {
                if showsKnob {
                    // Track interior (enabled)
                    shape.fill(Color.primary.opacity(0.12))
                        .frame(width: width, height: height)

                    // White fill capsule: 1 pt inset, 20 pt tall (slider-fill asset geometry).
                    // A full capsule masked at the knob center, so its cut edge is hidden
                    // exactly inside the knob circle (no visible rounded seam).
                    Capsule(style: .continuous)
                        .fill(Color.white)
                        .frame(width: width - 2, height: height - 2)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: max(knobCenterX - inset, 0))
                        }
                        .offset(x: inset)

                    // Outline: 1 pt ring, 10.2% black (from the system's
                    // slider-track-outline asset: 2 px ring @2x, alpha 26/255;
                    // the dark-appearance rendition of that asset is empty).
                    if colorScheme != .dark {
                        shape.strokeBorder(Color.black.opacity(26.0 / 255.0), lineWidth: 1)
                            .frame(width: width, height: height)
                    }
                } else {
                    // Disabled: light capsule + faint outline, no knob.
                    shape.fill(Color.white.opacity(0.22))
                        .frame(width: width, height: height)
                    shape.strokeBorder(Color.primary.opacity(0.17), lineWidth: 1)
                        .frame(width: width, height: height)
                }

                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: symbolSize, weight: .semibold))
                        .foregroundStyle(iconColor)
                        .padding(.leading, symbolLeading)
                }
            }
            .frame(width: width, height: height)
            .frame(width: width, height: totalHeight, alignment: .center)
            .overlay(alignment: .topLeading) {
                if showsKnob,
                   let knob = (isDragging && FillSlider.knobPressedImage != nil)
                    ? FillSlider.knobPressedImage
                    : FillSlider.knobImage {
                    Image(nsImage: knob)
                        .resizable()
                        .frame(width: knobSize, height: knobSize)
                        .offset(x: knobCenterX - knobSize / 2,
                                y: (totalHeight - knobSize) / 2)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard isEnabled else { return }
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        let x = min(max(gesture.location.x, 0), width)
                        value = Double(x / width)
                    }
                    .onEnded { _ in
                        guard isDragging else { return }
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: height + hitPadding * 2)
        .accessibilityRepresentation {
            if let accessibilityID {
                Slider(value: $value, in: 0...1)
                    .accessibilityLabel(Text(label))
                    .accessibilityIdentifier(accessibilityID)
            } else {
                Slider(value: $value, in: 0...1)
                    .accessibilityLabel(Text(label))
            }
        }
    }
}
