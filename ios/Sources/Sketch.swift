import SwiftUI
import UIKit

enum Sketch {
    static let paper = Color(red: 253 / 255, green: 252 / 255, blue: 247 / 255)
    static let ink = Color(red: 34 / 255, green: 49 / 255, blue: 79 / 255)
    static let blue = Color(red: 47 / 255, green: 91 / 255, blue: 211 / 255)
    static let marker = Color(red: 1, green: 228 / 255, blue: 92 / 255)
    static let tintedPaper = Color(red: 1, green: 248 / 255, blue: 215 / 255)
    static let muted = Color(red: 79 / 255, green: 91 / 255, blue: 117 / 255)
    static let eraser = Color(red: 244 / 255, green: 242 / 255, blue: 233 / 255)
    static let red = Color(red: 194 / 255, green: 58 / 255, blue: 43 / 255)
    static let rule = Color(red: 216 / 255, green: 216 / 255, blue: 207 / 255)

    static func font(_ size: CGFloat = 17, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("Xiaolai", size: size, relativeTo: style)
    }

    static func title(_ text: String, size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        guard text.unicodeScalars.allSatisfy({ $0.isASCII }) else { return font(size, relativeTo: style) }
        if UIFont(name: "ComicSansMS", size: size) != nil {
            return .custom("ComicSansMS", size: size, relativeTo: style)
        }
        return .custom("ChalkboardSE-Regular", size: size, relativeTo: style)
    }
}

struct SketchOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.minX, y = rect.minY, w = rect.width, h = rect.height
        let r = min(10, h / 3, w / 3)
        return Path { path in
            path.move(to: CGPoint(x: x + r, y: y + 2))
            path.addQuadCurve(to: CGPoint(x: x + w - r, y: y + 1),
                              control: CGPoint(x: x + w * 0.55, y: y - 1))
            path.addQuadCurve(to: CGPoint(x: x + w - 1, y: y + r),
                              control: CGPoint(x: x + w, y: y))
            path.addQuadCurve(to: CGPoint(x: x + w - 2, y: y + h - r),
                              control: CGPoint(x: x + w + 0.5, y: y + h * 0.55))
            path.addQuadCurve(to: CGPoint(x: x + w - r, y: y + h - 1),
                              control: CGPoint(x: x + w - 2, y: y + h))
            path.addQuadCurve(to: CGPoint(x: x + r, y: y + h - 2),
                              control: CGPoint(x: x + w * 0.45, y: y + h + 0.5))
            path.addQuadCurve(to: CGPoint(x: x + 2, y: y + h - r),
                              control: CGPoint(x: x + 1, y: y + h - 2))
            path.addQuadCurve(to: CGPoint(x: x + 1, y: y + r),
                              control: CGPoint(x: x - 0.5, y: y + h * 0.48))
            path.addQuadCurve(to: CGPoint(x: x + r, y: y + 2),
                              control: CGPoint(x: x + 2, y: y + 3))
            path.closeSubpath()
        }
    }
}

extension View {
    func sketchPanel(fill: Color = .white, border: Color = Sketch.ink, shadow: Bool = false, dashed: Bool = false) -> some View {
        background {
            SketchOutline()
                .fill(fill)
                .shadow(color: shadow ? Sketch.ink.opacity(0.18) : .clear, radius: 0, x: 3, y: 4)
        }
        .overlay { SketchOutline().stroke(border, style: StrokeStyle(lineWidth: 1.4, dash: dashed ? [4, 3] : [])).allowsHitTesting(false) }
    }
}

struct SketchButton: ButtonStyle {
    var primary = false
    var dashed = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 13)
            .frame(minWidth: 44, minHeight: 44)
            .foregroundStyle(primary ? .white : Sketch.ink)
            .sketchPanel(fill: primary ? Sketch.blue : configuration.isPressed ? Sketch.tintedPaper : .white,
                         border: primary ? Sketch.blue : Sketch.ink,
                         shadow: primary && !configuration.isPressed, dashed: dashed)
    }
}

struct SketchHeading: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Sketch.font(20, relativeTo: .title3))
            .padding(.horizontal, 3)
            .background(alignment: .bottom) {
                SketchOutline().fill(Sketch.marker).frame(height: 9)
            }
            .accessibilityAddTraits(.isHeader)
    }
}

struct BackLabel: View {
    let title: String

    var body: some View {
        Label(title, systemImage: "chevron.left")
            .font(Sketch.font(16))
            .foregroundStyle(Sketch.blue)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

struct SectionCaption: View {
    let title: String

    var body: some View {
        Text(title)
            .font(Sketch.font(15, relativeTo: .subheadline))
            .foregroundStyle(Sketch.muted)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            content
        }
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { Divider().overlay(Sketch.rule) }
    }
}
