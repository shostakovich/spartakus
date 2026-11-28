import SwiftUI
import StrainCore
#if os(iOS)
import UIKit
#else
import AppKit
#endif

// MARK: Colours

extension Color {
    /// A color that differs between light and dark appearance.
    init(light: UInt32, dark: UInt32) {
        #if os(iOS)
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
        #else
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(rgb: dark) : NSColor(rgb: light)
        })
        #endif
    }

    static let strainText = Color(light: 0x1F5FD0, dark: 0x6FA6FF)
    static let strainLight = Color(light: 0x6FA6FF, dark: 0x6FA6FF)
    static let sleepText = Color(light: 0x5B3FC4, dark: 0xC2A8FF)
    static let sleepSoft = Color(light: 0x4A3A8C, dark: 0xD7CCFF)
    static let sleepLight = Color(light: 0xB9A2FF, dark: 0xC9B3FF)
    static let sleepDeep = Color(light: 0x5B3FD0, dark: 0x6E45F0)
    /// Worse than without / than usual. Orange and blue differ in lightness too, not only in hue.
    static let harm = Color(red: 0.91, green: 0.46, blue: 0.18)
    static let harmText = Color(light: 0xAD5210, dark: 0xF0A060)
    static let help = Color(light: 0x2B8FD0, dark: 0x56B4E9)
    static let helpText = Color(light: 0x1F6FA8, dark: 0x8DCFF2)
    static let nightTop = Color(light: 0xF1ECFF, dark: 0x241B45)
    static let nightBottom = Color(light: 0xE6DEFF, dark: 0x17132B)
    static let nightLine = Color(light: 0x6E4FE0, dark: 0x9D7BFF).opacity(0.22)
    /// The ground of every scrolling screen and sheet.
    static var page: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    /// Every card. The system lifts it one step on a sheet in the dark appearance.
    static var cardFill: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    /// Tracks, icon tiles and tiles inside a card.
    static let fill = Color(light: 0xEDEDF0, dark: 0x2C2C2E)
    static let unsure = Color(light: 0x8A8A8E, dark: 0x8E8E93)

    static func effect(_ value: Double, higherIsBetter: Bool = true) -> Color {
        (value >= 0) == higherIsBetter ? .help : .harm
    }

    static func effectText(_ value: Double, higherIsBetter: Bool = true) -> Color {
        (value >= 0) == higherIsBetter ? .helpText : .harmText
    }
}

#if os(iOS)
private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
#else
private extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
#endif

// MARK: Cards

enum Corner {
    static let card: CGFloat = 22
    /// A small tile, on the page or inside a card.
    static let tile: CGFloat = 16
}

/// The one card.
struct Panel<Content: View>: View {
    var spacing: CGFloat = 12
    var padding: CGFloat = 16
    var cornerRadius = Corner.card
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardFill, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    /// The grouped ground behind a scrolling screen.
    func onPage() -> some View { background(Color.page) }
}

/// Title left, detail right, on one baseline.
struct PanelHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline)
            Spacer()
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
    }
}

/// The night-blue card for the bedtime.
struct NightBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: Corner.card, style: .continuous)
            .fill(LinearGradient(colors: [.nightTop, .nightBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(RoundedRectangle(cornerRadius: Corner.card, style: .continuous).strokeBorder(Color.nightLine))
    }
}

/// A coloured dot with its meaning in words. Status colours never colour the text itself: system yellow and
/// green are unreadable on a light card.
struct LegendDot: View {
    let color: Color
    let text: String
    var square = false

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: square ? 2 : 4).fill(color).frame(width: 8, height: 8)
            Text(text)
        }
    }
}

/// "DATEN" for tags derived from data.
struct DataBadge: View {
    var body: some View {
        Text("DATEN")
            .font(.system(size: 9, weight: .bold))
            .tracking(0.4)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.secondary.opacity(0.6)))
            .foregroundStyle(.secondary)
            .accessibilityLabel("aus deinen Daten")
    }
}

// MARK: Hatching and rings

/// Diagonal stripes, for target zones.
struct Hatch: View {
    var color: Color
    var spacing: CGFloat = 4
    var lineWidth: CGFloat = 1.4

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = -size.height
            while x < size.width + size.height {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += spacing
            }
            context.stroke(path, with: .color(color), lineWidth: lineWidth)
        }
        .accessibilityHidden(true)
    }
}

/// An arc from `start` to `end` (fractions of the circle, 0 = top, clockwise).
struct RingArc: Shape {
    var start: Double
    var end: Double

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                        startAngle: .degrees(-90 + 360 * start), endAngle: .degrees(-90 + 360 * end), clockwise: false)
        }
    }
}

struct MetricRing<Center: View>: View {
    let progress: Double
    let colors: [Color]
    var track: Color
    var size: CGFloat = 104
    var lineWidth: CGFloat = 11
    /// Hatched zone, fractions of the ring.
    var target: ClosedRange<Double>?
    var targetColor: Color = .strain
    @ViewBuilder var center: Center

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth).padding(lineWidth / 2)
            if let target {
                Hatch(color: targetColor.opacity(0.7), spacing: 3.6, lineWidth: 1.3)
                    .mask(RingArc(start: target.lowerBound, end: target.upperBound).stroke(lineWidth: lineWidth).padding(lineWidth / 2))
            }
            RingArc(start: 0, end: max(0.002, min(1, progress)))
                .stroke(AngularGradient(colors: colors, center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .padding(lineWidth / 2)
            center
        }
        .frame(width: size, height: size)
    }
}

// MARK: Chips

/// Lays out children in rows, wrapping like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    /// Between rows; the same as `spacing` unless set.
    var lineSpacing: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + (lineSpacing ?? spacing) * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + (lineSpacing ?? spacing)
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// A 36 pt capsule inside a 44 pt touch target.
struct TagChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(isOn ? .semibold : .medium))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(isOn ? Color.cardFill : Color.primary)
                .background(isOn ? Color.primary : Color.cardFill, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(isOn ? 0 : 0.08)))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .sensoryFeedback(.selection, trigger: isOn)
    }
}

// MARK: Formatting

extension Format {
    static let german = Locale(identifier: "de_DE")

    /// "7:02" from hours (negative values get a "−").
    static func hm(_ hours: Double) -> String {
        let minutes = Int((abs(hours) * 60).rounded())
        return (hours < 0 && minutes > 0 ? "−" : "") + String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// "+0:05" / "−0:12".
    static func signedHM(_ hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        return (minutes < 0 ? "−" : "+") + String(format: "%d:%02d", abs(minutes) / 60, abs(minutes) % 60)
    }

    /// "22:27".
    static func clock(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: german).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    /// Clock time from `SleepClock` minutes.
    static func clock(minutes: Double) -> String {
        let total = Int(((minutes + 12 * 60).truncatingRemainder(dividingBy: 1440) + 1440).rounded()) % 1440
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// "+9" / "−9" with a real minus.
    static func signedInt(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return rounded > 0 ? "+\(rounded)" : rounded < 0 ? "−\(-rounded)" : "0"
    }

    static func minus(_ text: String) -> String { text.replacingOccurrences(of: "-", with: "−") }

    /// "Do, 26. Nov."
    static func shortDate(_ day: LocalDate) -> String {
        day.date.formatted(Date.FormatStyle(locale: german).weekday(.abbreviated).day().month(.abbreviated))
    }

    /// "Donnerstag, 26. November"
    static func longDate(_ day: LocalDate) -> String {
        day.date.formatted(Date.FormatStyle(locale: german).weekday(.wide).day().month(.wide))
    }

    /// "Mittwoch, 25. Nov."
    static func mediumDate(_ day: LocalDate) -> String {
        day.date.formatted(Date.FormatStyle(locale: german).weekday(.wide).day().month(.abbreviated))
    }

    static func weekday(_ day: LocalDate, abbreviated: Bool = false) -> String {
        let text = day.date.formatted(Date.FormatStyle(locale: german).weekday(abbreviated ? .abbreviated : .wide))
        return abbreviated ? String(text.prefix(2)) : text
    }

    /// "1:03 h" for ≥ 1 h, else "34 min".
    static func hoursOrMinutes(_ hours: Double) -> String {
        abs(hours) >= 1 ? "\(hm(hours)) h" : "\(Int((abs(hours) * 60).rounded())) min"
    }
}
