import SwiftUI
import SpartakusCore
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

    static let exertionText = Color(light: 0x1F5FD0, dark: 0x6FA6FF)
    static let exertionLight = Color(light: 0x6FA6FF, dark: 0x6FA6FF)
    static let sleepText = Color(light: 0x5B3FC4, dark: 0xC2A8FF)
    static let sleepSoft = Color(light: 0x4A3A8C, dark: 0xD7CCFF)
    static let sleepLight = Color(light: 0xB9A2FF, dark: 0xC9B3FF)
    /// Worse than without / than usual. Orange and blue differ in lightness too, not only in hue.
    static let harm = Color(red: 0.91, green: 0.46, blue: 0.18)
    static let harmText = Color(light: 0xAD5210, dark: 0xF0A060)
    static let help = Color(light: 0x2B8FD0, dark: 0x56B4E9)
    static let helpText = Color(light: 0x1F6FA8, dark: 0x8DCFF2)
    static let nightTop = Color(light: 0xF1ECFF, dark: 0x241B45)
    static let nightBottom = Color(light: 0xE6DEFF, dark: 0x17132B)
    static let nightLine = Color(light: 0x6E4FE0, dark: 0x9D7BFF).opacity(0.22)
    /// The ground of every screen and sheet: terry cream, the system's dark ground at night.
    /// Cards on it, and tracks, icon tiles and tiles inside a card.
    #if os(macOS)
    static let page = Color(light: 0xFAF4E8, dark: 0x1E1E1E)
    static let cardFill = Color(light: 0xFFFFFF, dark: 0x2A2A2C)
    static let fill = Color(light: 0xF1EADC, dark: 0x3A3A3C)
    #else
    static let page = Color(light: 0xFAF4E8, dark: 0x000000)
    static let cardFill = Color(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let fill = Color(light: 0xF1EADC, dark: 0x2C2C2E)
    #endif
    /// Himbeer, the tint: everything that can be tapped. Set at the root; the asset's name alone stopped
    /// working as the global accent.
    static let brand = Color("AccentColor")
    /// The two fine stripes of a sweatband on a filled ring or bar.
    static let stripe = Color.white.opacity(0.7)
    static let unsure = Color(light: 0x8A8A8E, dark: 0x8E8E93)

    static func effect(_ value: Double, higherIsBetter: Bool = true) -> Color {
        (value >= 0) == higherIsBetter ? .help : .harm
    }

    static func effectText(_ value: Double, higherIsBetter: Bool = true) -> Color {
        (value >= 0) == higherIsBetter ? .helpText : .harmText
    }
}

// MARK: Chart roles

/// Charts draw from these roles only. The three measures (Tagesform's zones, Beanspruchung, Schlaf) and harm and help are
/// reserved: no chart uses them for anything else.
extension Color {
    /// Heart-rate zones 1 to 5: Beanspruchung blue in five steps, light to deep (dim to bright in the dark). Zones are
    /// intensity, so they read as an order, and they are what Beanspruchung is made of. Validated as an ordinal ramp on
    /// the card in both appearances and on the Mac.
    static func zone(_ zone: Int) -> Color {
        switch zone {
        case 1: Color(light: 0x8FB6F8, dark: 0x36609F)
        case 2: Color(light: 0x5F98F6, dark: 0x4278DA)
        case 3: Color(light: 0x2F7BF6, dark: 0x5C95F7)
        case 4: Color(light: 0x1F5FD0, dark: 0x8DB7FF)
        case 5: Color(light: 0x163F8F, dark: 0xC2D9FF)
        default: .fill
        }
    }

    /// The sports stacked in the training charts. A sport keeps its slot by how often the user does it over the
    /// whole history, never by its rank in the period shown; the rest is "Andere". Validated as categorical.
    static let sportSlots: [Color] = [
        Color(light: 0x2F7BF6, dark: 0x4D88EC),
        Color(light: 0x12A39A, dark: 0x1E9A91),
        Color(light: 0xB4782C, dark: 0xB07F3B),
    ]
    static let sportOther = Color.unsure

    /// A sport's colour wherever it appears: its palette slot, or "Andere".
    static func sport(_ sport: ActivityType, in palette: SportPalette) -> Color {
        palette.slot(of: sport).flatMap { sportSlots.indices.contains($0) ? sportSlots[$0] : nil } ?? sportOther
    }
    /// The period compared against: a step lighter than "Andere", and always beside the bar, never in it.
    static let previousPeriod = Color.gray.opacity(0.35)

    /// Heart rate and the other raw vitals are ink: they are readings, not verdicts.
    static let reading = Color.primary
    /// A personal normal range behind a reading.
    static let normalRange = Color(light: 0xE8DFCB, dark: 0x3A3A3C)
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
    /// The ground behind a scrolling screen.
    func onPage() -> some View { background(Color.page) }

    /// A grouped form or list on the same ground instead of the system's grey.
    func groupedOnPage() -> some View { scrollContentBackground(.hidden).background(Color.page) }
}

enum Brand {
    /// Navigation titles in the rounded face; the rest of the app gets it from `fontDesign` at the root.
    @MainActor static func applyAppearance() {
        #if os(iOS)
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.font: rounded(.largeTitle, .bold)]
        bar.titleTextAttributes = [.font: rounded(.headline, .semibold)]
        #endif
    }

    #if os(iOS)
    private static func rounded(_ style: UIFont.TextStyle, _ weight: UIFont.Weight) -> UIFont {
        let base = UIFont.preferredFont(forTextStyle: style).fontDescriptor
            .addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: base.withDesign(.rounded) ?? base, size: 0)
    }
    #endif
}

/// Title left, detail right, on one baseline; at accessibility text sizes the detail goes under the title.
struct PanelHeader: View {
    let title: String
    var detail: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        layout {
            Text(title).font(.headline)
            if !stacked { Spacer() }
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

/// "Daten" for tags derived from data.
struct DataBadge: View {
    var body: some View {
        Text("Daten")
            .font(.caption2.weight(.semibold))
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

/// A ring as a sweatband: a flat band in the measure's colour with two fine stripes along the filled part.
struct MetricRing<Center: View>: View {
    let progress: Double
    let color: Color
    var track: Color
    var size: CGFloat = 104
    var lineWidth: CGFloat = 11
    /// Hatched zone, fractions of the ring.
    var target: ClosedRange<Double>?
    var targetColor: Color = .exertion
    @ViewBuilder var center: Center

    var body: some View {
        let end = min(1, progress)
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth).padding(lineWidth / 2)
            if let target {
                Hatch(color: targetColor.opacity(0.7), spacing: 3.6, lineWidth: 1.3)
                    .mask(RingArc(start: target.lowerBound, end: target.upperBound).stroke(lineWidth: lineWidth).padding(lineWidth / 2))
            }
            if end > 0 {
                RingArc(start: 0, end: end)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .padding(lineWidth / 2)
                ForEach([-1.0, 1.0], id: \.self) { side in
                    RingArc(start: 0, end: end)
                        .stroke(Color.stripe, style: StrokeStyle(lineWidth: lineWidth * 0.1, lineCap: .round))
                        .padding(lineWidth / 2 + side * lineWidth * 0.2)
                }
            }
            center
        }
        .frame(width: size, height: size)
    }
}

/// The same two stripes on a straight band.
struct BandStripes: View {
    var body: some View {
        VStack(spacing: 2.6) {
            Color.stripe.frame(height: 1.1)
            Color.stripe.frame(height: 1.1)
        }
    }
}

// MARK: Numbers

/// A card's one big number: larger than any text style, and it still grows with the user's text size. It shrinks
/// before it would leave its card.
private struct HeroNumber: ViewModifier {
    @ScaledMetric private var size: CGFloat

    init(size: CGFloat) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
    }

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }
}

extension View {
    func heroNumber(_ size: CGFloat) -> some View {
        modifier(HeroNumber(size: size))
    }
}

// MARK: The Igel

/// The Igel and his one line, at the top of Heute, for today only.
struct IgelGreeting: View {
    let moment: IgelMoment

    var body: some View {
        IgelSays(picture: IgelPicture(moment), line: Narrative.igelLine(moment))
    }
}

/// The Igel with one line in a speech bubble.
struct IgelSays: View {
    let picture: IgelPicture
    let line: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes a pose would squeeze the line into a narrow column: the bubble goes under him.
        let stacked = typeSize.isAccessibilitySize && picture != .bust
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            picture.image
            Text(line)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Color.cardFill, in: UnevenRoundedRectangle(
                    topLeadingRadius: 6, bottomLeadingRadius: Corner.card, bottomTrailingRadius: Corner.card,
                    topTrailingRadius: Corner.card, style: .continuous
                ))
                .padding(.top, stacked ? 0 : picture.bubbleOffset)
        }
        .accessibilityElement()
        .accessibilityLabel("Der Igel sagt: \(line)")
    }
}

/// His pictures. The bust is the everyday one; in a moment a pose takes its place.
enum IgelPicture {
    case bust, welcome, warmup, measure, proud, rest, sleep, leaves, oops

    init(_ moment: IgelMoment) {
        self = switch moment {
        case .warmUp: .warmup
        case .welcome: .welcome
        case .calibrating: .measure
        case .bedtime: .sleep
        case .enough, .restDay: .rest
        case .leaves: .leaves
        case .goalReached: .proud
        case .noNightYet, .halfPower, .greatNight, .ready: .bust
        }
    }

    private var asset: String {
        switch self {
        case .bust: "Igel"
        case .welcome: "IgelWelcome"
        case .warmup: "IgelWarmup"
        case .measure: "IgelMeasure"
        case .proud: "IgelProud"
        case .rest: "IgelRest"
        case .sleep: "IgelSleep"
        case .leaves: "IgelLeaves"
        case .oops: "IgelOops"
        }
    }

    /// Large only where Heute has nothing else to show yet.
    private var size: CGFloat {
        switch self {
        case .bust: 56
        case .welcome, .warmup: 140
        default: 96
        }
    }

    /// Moves the speech bubble down to the height of his head.
    var bubbleOffset: CGFloat {
        switch self {
        case .bust: 0
        case .welcome, .warmup: 16
        default: 8
        }
    }

    @ViewBuilder
    var image: some View {
        let picture = Image(asset).resizable().scaledToFit().frame(width: size, height: size)
        if self == .bust { picture.background(Color.cardFill).clipShape(Circle()) } else { picture }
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
