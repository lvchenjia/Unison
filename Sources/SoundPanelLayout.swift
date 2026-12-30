import CoreGraphics
import Foundation

struct SubdeviceRowLayout: Equatable {
    let rowFrame: CGRect
    let nameFrame: CGRect
    let sliderFrame: CGRect?
    let noteFrame: CGRect?
}

/// Pure layout in top-left (flipped) coordinates.
struct SoundPanelLayout: Equatable {
    static let width: CGFloat = 298

    let width: CGFloat
    let height: CGFloat
    let titleFrame: CGRect
    let mainSliderFrame: CGRect
    let subdeviceRows: [SubdeviceRowLayout]
    let firstSeparatorFrame: CGRect
    let headingFrame: CGRect
    let outputRowFrames: [CGRect]
    let secondSeparatorFrame: CGRect
    let settingsButtonFrame: CGRect

    init(showSubdeviceSliders: Bool,
         subdeviceControllable: [Bool],
         outputCount: Int) {
        let count = showSubdeviceSliders ? subdeviceControllable.count : 0

        var rows: [SubdeviceRowLayout] = []
        var top: CGFloat = 64
        for index in 0..<count {
            let controllable = subdeviceControllable[index]
            let rowFrame = CGRect(x: 0, y: top, width: Self.width, height: 40)
            let nameFrame = CGRect(x: 14, y: top + 12.5, width: 100, height: 15)
            var sliderFrame: CGRect?
            var noteFrame: CGRect?
            if controllable {
                sliderFrame = CGRect(x: 122, y: top, width: 162, height: 40)
            } else {
                noteFrame = CGRect(x: 122, y: top + 13, width: 162, height: 14)
            }
            rows.append(SubdeviceRowLayout(rowFrame: rowFrame, nameFrame: nameFrame,
                                           sliderFrame: sliderFrame, noteFrame: noteFrame))
            top += 36
        }

        let subBottom: CGFloat = count > 0 ? top - 36 + 40 : 68
        let firstSeparatorY = subBottom + 1
        let headingY = firstSeparatorY + 1 + 8
        let outputStart = headingY + 15 + 4

        var outputRows: [CGRect] = []
        for index in 0..<outputCount {
            outputRows.append(CGRect(x: 5, y: outputStart + CGFloat(index) * 32, width: 288, height: 32))
        }
        let secondSeparatorY = outputStart + CGFloat(outputCount) * 32 + 5
        let settingsTop = secondSeparatorY + 1

        self.width = Self.width
        self.titleFrame = CGRect(x: 14, y: 12, width: 160, height: 16)
        self.mainSliderFrame = CGRect(x: 14, y: 28, width: 270, height: 40)
        self.subdeviceRows = rows
        self.firstSeparatorFrame = CGRect(x: 14, y: firstSeparatorY, width: 270, height: 1)
        self.headingFrame = CGRect(x: 14, y: headingY, width: 40, height: 15)
        self.outputRowFrames = outputRows
        self.secondSeparatorFrame = CGRect(x: 5, y: secondSeparatorY, width: 288, height: 1)
        self.settingsButtonFrame = CGRect(x: 14, y: settingsTop + 8, width: 80, height: 16)
        self.height = settingsTop + 32
    }
}

/// Geometry of the capsule volume slider, shared by drawing and hit testing.
struct CapsuleSliderMetrics: Equatable {
    var totalHeight: CGFloat = 40
    var capsuleHeight: CGFloat = 22
    var knobImageSize: CGFloat = 40

    static let soundPanel = CapsuleSliderMetrics()

    var capsuleTop: CGFloat { (totalHeight - capsuleHeight) / 2 }

    func knobCenterX(value: Double, width: CGFloat) -> CGFloat {
        let knobDiameter = max(capsuleHeight - 2, 8)
        let inset: CGFloat = 1
        let travel = max(width - knobDiameter - inset * 2, 1)
        let clamped = min(max(value, 0), 1)
        return inset + knobDiameter / 2 + travel * CGFloat(clamped)
    }

    func knobRect(value: Double, width: CGFloat) -> CGRect {
        let centerX = knobCenterX(value: value, width: width)
        return CGRect(x: centerX - knobImageSize / 2,
                      y: (totalHeight - knobImageSize) / 2,
                      width: knobImageSize,
                      height: knobImageSize)
    }

    func value(forX x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(min(max(x, 0), width) / width)
    }
}
