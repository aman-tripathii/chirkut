import AppKit
import CoreText
import SwiftUI

// The Settings window's look (approved 2026-12-09, docs/research mockups "v5 closer to the drafts"):
// warm paper from Chirkut's own art, the character peeking over a hand-drawn line in the sidebar,
// big page titles with a status pill, titled cards, one card per model or agent with a large
// icon, outlined and dark-brown buttons, a tip at the foot. No blue, no violet (docs/DESIGN.md).

enum SK {
    // Each colour is (Cream, Dark Ink). The window's appearance picks one: Settings › General › Look.
    static let backdrop = Color(light: 0xF4E2C6, dark: 0x16120E)
    static let page = Color(light: 0xFAF3E7, dark: 0x1E1914)
    static let side = Color(light: 0xF3E6D0, dark: 0x241D17)
    static let card = Color(light: 0xFFFAF2, dark: 0x2A221B)
    static let line = Color(light: 0xEADBC2, dark: 0x3A3027)
    static let control = Color(light: 0xE0CDB0, dark: 0x4B3E31)
    static let ink = Color(light: 0x2A2017, dark: 0xF2E8DA)
    static let ink2 = Color(light: 0x5F5140, dark: 0xCBBBA5)
    static let ink3 = Color(light: 0x8F7F68, dark: 0x9A8973)
    static let brown = Color(light: 0x9A6A3C, dark: 0xD39A5F)
    /// The strong button's fill and the text on it: dark on cream, light on ink.
    static let dark = Color(light: 0x3A2A1C, dark: 0xEAD9C0)
    static let onDark = Color(light: 0xFBF3E4, dark: 0x1E1914)
    /// Fields, quiet buttons and the selected segment: white on cream.
    static let field = Color(light: 0xFFFFFF, dark: 0x332A22)
    /// A chosen picture card.
    static let chosen = Color(light: 0xF7EAD6, dark: 0x3A2E22)
    /// Tiles behind icons and logos drawn for a dark ground: dark in both looks.
    static let tile = Color(hex: 0x3A2A1C)
    static let select = Color(light: 0xEAD7B9, dark: 0x3F3226)
    static let tag = Color(light: 0xF3DFC1, dark: 0x3A2E22)
    static let ok = Color(light: 0x2F8A3A, dark: 0x6BC17A)
    static let okBack = Color(light: 0xE2F1DC, dark: 0x1F3323)
    static let wait = Color(light: 0xB36A12, dark: 0xE0A050)
    static let waitBack = Color(light: 0xF8E6CC, dark: 0x3A2A14)
    static let risk = Color(light: 0xB3261E, dark: 0xE8776F)
    static let riskBack = Color(light: 0xF7DEDA, dark: 0x3A1E1B)
    static let tip = Color(light: 0xF4E5CB, dark: 0x2E261C)
    /// Space either side of a page.
    static let gutter: CGFloat = 30

    /// Kalam (OFL, Indian Type Foundry), shipped in Contents/Resources/Fonts for the name.
    static func hand(_ size: CGFloat, bold: Bool = true) -> Font {
        registerFonts()
        return .custom(bold ? "Kalam-Bold" : "Kalam-Regular", size: size)
    }

    private nonisolated(unsafe) static var registered = false
    static func registerFonts() {
        guard !registered, let folder = Bundle.main.resourceURL?.appendingPathComponent("Fonts") else { return }
        registered = true
        for name in ["Kalam-Bold.ttf", "Kalam-Regular.ttf"] {
            CTFontManagerRegisterFontsForURL(folder.appendingPathComponent(name) as CFURL, .process, nil)
        }
    }

    /// A pencil icon from Contents/Resources/Icons, as a template image.
    static func icon(_ name: String) -> NSImage? {
        if let cached = icons[name] { return cached }
        guard let image = resource("Icons/\(name).svg") else { return nil }
        image.isTemplate = true
        icons[name] = image
        return image
    }
    private nonisolated(unsafe) static var icons: [String: NSImage] = [:]

    /// Bundled art and logos (Contents/Resources); nil in a bare debug build.
    static func resource(_ path: String) -> NSImage? {
        Bundle.main.resourceURL.flatMap { NSImage(contentsOf: $0.appendingPathComponent(path)) }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// One colour for a light appearance and one for a dark one, resolved as the view draws.
    init(light: UInt32, dark: UInt32) {
        func rgb(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let light = rgb(light), dark = rgb(dark)
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

// MARK: - Sidebar

/// Chirkut peeking over a hand-drawn line, its name and line, then the panes. Collapsed, a narrow
/// rail of icons under its face.
struct SKSidebar<Item: Hashable>: View {
    /// Related pages together, with a thin line between the groups.
    let groups: [[Item]]
    @Binding var selection: Item
    let title: (Item) -> String
    let symbol: (Item) -> String
    let id: (Item) -> String
    var collapsed = false
    /// Nil when the window is too narrow to open it.
    var toggle: (() -> Void)?

    static var fullWidth: CGFloat { 250 }
    static var railWidth: CGFloat { 76 }

    var body: some View {
        Group {
            if collapsed {
                ViewThatFits(in: .vertical) {
                    rail
                    ScrollView { rail }.scrollIndicators(.never)
                }
            } else {
                // The tallest that fits: the full drawing; then a smaller one and no plane; then
                // that, scrolling, for windows shorter than the minimum.
                ViewThatFits(in: .vertical) {
                    column(compact: false)
                    column(compact: true)
                    ScrollView { column(compact: true) }.scrollIndicators(.never)
                }
            }
        }
        .frame(width: collapsed ? Self.railWidth : Self.fullWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(SK.side)
    }

    private func column(compact: Bool) -> some View {
        VStack(spacing: 0) {
            SKBrand(compact: compact).padding(.top, compact ? 30 : 34).padding(.bottom, compact ? 8 : 12)
            VStack(spacing: 2) {
                ForEach(groups, id: \.self) { group in
                    if group != groups.first { divider.padding(.vertical, compact ? 2 : 5) }
                    ForEach(group, id: \.self) { item in
                        Button { selection = item } label: {
                            HStack(spacing: 14) {
                                SKIcon(name: id(item), symbol: symbol(item)).frame(width: 20, height: 20).foregroundStyle(SK.ink)
                                Text(title(item)).font(.system(size: 14.5, weight: selection == item ? .medium : .regular)).foregroundStyle(SK.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14).frame(height: compact ? 31 : 34)
                            .background(RoundedRectangle(cornerRadius: 11).fill(selection == item ? SK.select : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings-pane-\(id(item))")
                    }
                }
            }
            .padding(.horizontal, 16)
            Spacer(minLength: compact ? 10 : 8)
            HStack(alignment: .bottom) {
                toggleButton(symbol: "sidebar.left", help: "Hide the sidebar")
                Spacer(minLength: 0)
                if !compact { SKPlane().frame(width: 150, height: 50) }
            }
            .padding(.leading, 22).padding(.trailing, 26).padding(.bottom, 14)
        }
    }

    private var rail: some View {
        VStack(spacing: 4) {
            SKFace().padding(.top, 34).padding(.bottom, 10)
            ForEach(groups, id: \.self) { group in
                if group != groups.first { divider.frame(width: 30).padding(.vertical, 2) }
                ForEach(group, id: \.self) { item in
                    Button { selection = item } label: {
                        SKIcon(name: id(item), symbol: symbol(item)).frame(width: 21, height: 21).foregroundStyle(SK.ink)
                            .frame(width: 44, height: 34)
                            .background(RoundedRectangle(cornerRadius: 10).fill(selection == item ? SK.select : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(title(item))
                    .accessibilityLabel(title(item))
                    .accessibilityIdentifier("settings-pane-\(id(item))")
                }
            }
            Spacer(minLength: 10)
            toggleButton(symbol: "sidebar.left", help: "Show the sidebar").padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
    }

    private var divider: some View { Rectangle().fill(SK.line).frame(height: 1) }

    @ViewBuilder private func toggleButton(symbol: String, help: String) -> some View {
        if let toggle {
            Button(action: toggle) {
                SKGlyph(symbol, size: 17).foregroundStyle(SK.ink2)
                    .frame(width: 30, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help).accessibilityLabel(help)
            .accessibilityIdentifier("settings-sidebar-toggle")
        }
    }
}

/// The collapsed rail's top: the same drawing as the open sidebar, Chirkut peeking over its line,
/// at a third of the size.
struct SKFace: View {
    var body: some View {
        SKPeek(line: 4.5)
            .scaleEffect(0.32, anchor: .top)
            .frame(width: 70, height: 48, alignment: .top)
            .accessibilityElement().accessibilityLabel("Chirkut")
    }
}

/// An icon inside a page, by its SF Symbol name: the pencil drawing of it when there is one.
struct SKGlyph: View {
    let symbol: String
    var size: CGFloat = 16
    init(_ symbol: String, size: CGFloat = 16) { self.symbol = symbol; self.size = size }

    static let drawn: [String: String] = [
        "waveform": "waveform", "person.wave.2": "voice", "xmark.circle.fill": "forget", "globe": "globe",
        "laptopcomputer": "notch", "cloud": "cloud", "cpu": "models", "arrow.triangle.branch": "branch",
        "sidebar.left": "sidebar", "paperplane": "plane", "lock.fill": "lock", "lightbulb.fill": "bulb",
        "checkmark.circle.fill": "check", "ellipsis": "more", "chevron.up.chevron.down": "updown",
        "chevron.left": "back", "text.line.first.and.arrowtriangle.forward": "prompter", "chart.bar": "recap",
        "info.circle": "about", "clock": "jobs",
    ]

    var body: some View {
        if let name = Self.drawn[symbol], let image = SK.icon(name) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit().frame(width: size, height: size)
        } else {
            Image(systemName: symbol).font(.system(size: size * 0.8)).frame(width: size, height: size)
        }
    }
}

/// A Settings icon drawn in the pencil style of Chirkut's art (design/icons, a template image
/// tinted by the foreground style); the SF Symbol when the drawing is missing.
struct SKIcon: View {
    let name: String
    let symbol: String
    var body: some View {
        if let image = SK.icon(name) {
            Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
        } else {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(SK.ink2)
        }
    }
}

/// Chirkut peeking over a hand-drawn line, with its "!!".
struct SKPeek: View {
    /// The ground line's width; thicker when the whole drawing is shown small.
    var line: CGFloat = 2
    var body: some View {
        ZStack(alignment: .bottom) {
            if let art = SK.resource("Character/waving.jpg") {
                // Ink only: the drawing's paper is darker than the sidebar, so lift the pencil off
                // it (paper to clear, lines kept) and draw those lines in the page's ink: brown-black
                // on Cream, light chalk on Dark Ink.
                SK.ink
                    .frame(width: 236, height: 236)
                    .mask {
                        Image(nsImage: art).resizable().interpolation(.high)
                            .frame(width: 236, height: 236)
                            .brightness(0.1).contrast(1.35)
                            .colorInvert().luminanceToAlpha()
                    }
                    .mask(RadialGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7), .init(color: .clear, location: 1)], center: UnitPoint(x: 0.47, y: 0.46), startRadius: 0, endRadius: 118))
                    .offset(x: -6, y: 30)
                    .frame(width: 220, height: 150)
            }
            SKHorizon().fill(SK.side).frame(height: 44)
            SKHorizon(open: true).stroke(SK.ink, style: StrokeStyle(lineWidth: line, lineCap: .round)).frame(height: 44)
            Text("!!").font(SK.hand(28)).foregroundStyle(SK.ink).rotationEffect(.degrees(18))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.trailing, 26).padding(.top, 6)
        }
        .frame(width: 220, height: 150)
        .background(SK.side)
        .compositingGroup()
        .clipped()
    }
}

struct SKBrand: View {
    /// Short windows: the drawing at two thirds, the name smaller, no tagline.
    var compact = false
    var body: some View {
        VStack(spacing: 0) {
            SKPeek()
            .scaleEffect(compact ? 0.66 : 1, anchor: .top)
            .frame(height: compact ? 99 : 150, alignment: .top)
            Text("Chirkut").font(SK.hand(compact ? 30 : 38)).foregroundStyle(SK.ink).padding(.top, compact ? 0 : 4)
            if !compact {
                Text("Your Mac's little companion.").font(SK.hand(14, bold: false)).foregroundStyle(SK.ink2).padding(.top, 2)
            }
            SKSquiggle().stroke(SK.ink3, style: StrokeStyle(lineWidth: 1.3, lineCap: .round)).frame(width: 64, height: 7).padding(.top, 6)
        }
        .accessibilityElement().accessibilityLabel("Chirkut, your Mac's little companion")
    }
}

/// The hand-drawn ground the character peeks over; filled below it, or the line alone.
struct SKHorizon: Shape {
    var open = false
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX - 4, y: rect.minY + rect.height * 0.72))
        p.addCurve(to: CGPoint(x: rect.maxX + 4, y: rect.minY + rect.height * 0.62),
                   control1: CGPoint(x: rect.minX + rect.width * 0.28, y: rect.minY + rect.height * 0.08),
                   control2: CGPoint(x: rect.minX + rect.width * 0.7, y: rect.minY - rect.height * 0.02))
        if !open {
            p.addLine(to: CGPoint(x: rect.maxX + 4, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX - 4, y: rect.maxY))
            p.closeSubpath()
        }
        return p
    }
}

struct SKSquiggle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY - 1))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY - 2), control: CGPoint(x: rect.midX, y: rect.minY))
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - rect.width * 0.14, y: rect.maxY - 1), control: CGPoint(x: rect.midX, y: rect.midY + 1))
        return p
    }
}

/// A paper plane and its dashed trail, at the foot of the sidebar.
struct SKPlane: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            SKTrail().stroke(SK.ink3, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [4, 5]))
            SKGlyph("paperplane", size: 34).foregroundStyle(SK.ink2).rotationEffect(.degrees(-8))
        }
        .accessibilityHidden(true)
    }
}

struct SKTrail: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.maxX - 34, y: rect.minY + 14),
                   control1: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.maxY - 8),
                   control2: CGPoint(x: rect.minX + rect.width * 0.3, y: rect.minY + 2))
        return p
    }
}

// MARK: - Page

struct SKPill: View {
    enum Kind { case ok, lock, wait }
    let text: String
    var kind: Kind = .ok
    var body: some View {
        HStack(spacing: 7) {
            switch kind {
            case .ok: Circle().fill(Color(hex: 0x3AA047)).frame(width: 9, height: 9)
            case .wait: Circle().fill(SK.wait).frame(width: 9, height: 9)
            case .lock: SKGlyph("lock.fill", size: 14).foregroundStyle(Color(hex: 0xB07A2A))
            }
            Text(text).font(.system(size: 12.5, weight: .medium)).foregroundStyle(kind == .lock ? Color(light: 0x8A5A1C, dark: 0xE0B98A) : SK.ink)
        }
        .padding(.horizontal, 14).frame(height: 30)
        .background(Capsule().fill(Color(light: 0xF5E8D2, dark: 0x3A2E22)))
        .overlay(Capsule().strokeBorder(SK.line))
    }
}

/// A pane: its title and line, a status pill, what it holds, a tip at the foot.
struct SKPage<Content: View>: View {
    let title: String
    let subtitle: String
    var pill: SKPill?
    var tip: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    SKSplit(minLead: 260, alignment: .top) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(title).font(.system(size: 28, weight: .bold)).tracking(-0.4).foregroundStyle(SK.ink)
                            Text(subtitle).font(.system(size: 13.5)).foregroundStyle(SK.ink2).fixedSize(horizontal: false, vertical: true)
                        }
                    } trail: { pill }
                    .padding(.bottom, 4)
                    content
                }
                .padding(.horizontal, SK.gutter).padding(.top, 30).padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            if let tip {
                HStack(spacing: 9) {
                    SKGlyph("lightbulb.fill", size: 17).foregroundStyle(Color(hex: 0xC8901E))
                    Text(tip).font(.system(size: 12.5)).foregroundStyle(SK.ink).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                }
                .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 38)
                .background(RoundedRectangle(cornerRadius: 11).fill(SK.tip))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(SK.line))
                .padding(.horizontal, SK.gutter).padding(.bottom, 20).padding(.top, 4)
            }
        }
        .background(SK.page)
    }
}

// MARK: - Cards and rows

/// A label on the left and its controls on the right; when the controls would leave the label
/// less than `minLead` points, the controls move under it instead. Nothing is squeezed to nothing.
struct SKSplit<Lead: View, Trail: View>: View {
    var minLead: CGFloat
    /// How far the controls sit in when they move under the label (past an item's icon).
    var indent: CGFloat = 0
    var alignment: VerticalAlignment = .center
    @ViewBuilder var lead: Lead
    @ViewBuilder var trail: Trail
    @State private var width: CGFloat = 0
    @State private var trailWidth: CGFloat = 0

    var body: some View {
        let stacked = width > 0 && width - trailWidth - 12 < minLead
        // One group: several controls (Play and a menu, bars and a switch) stay side by side.
        let controls = HStack(spacing: 9) { trail }.fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { trailWidth = $0 }
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 8) {
                    lead.frame(maxWidth: .infinity, alignment: .leading)
                    controls.padding(.leading, indent)
                }
            } else {
                HStack(alignment: alignment, spacing: 12) {
                    lead.frame(maxWidth: .infinity, alignment: .leading)
                    controls
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// A titled card of one-line settings.
struct SKCard<Content: View, Action: View>: View {
    let title: String
    var isNew = false
    var info: String?
    @ViewBuilder var action: Action
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(SK.ink)
                if let info { SKInfo(text: info) }
                if isNew { SKNew() }
                Spacer(minLength: 0)
                action
            }
            .padding(.bottom, 4)
            content
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 13).fill(SK.card))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(SK.line))
    }
}

extension SKCard where Action == EmptyView {
    init(title: String, isNew: Bool = false, info: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, isNew: isNew, info: info, action: { EmptyView() }, content: content)
    }
}

/// One setting: its label (and line), an (i) with the explanation, the control on the right.
struct SKLine<Control: View>: View {
    let label: String
    var sub: String?
    var info: String?
    var isNew = false
    @ViewBuilder var control: Control

    var body: some View {
        SKSplit(minLead: 170) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(label).font(.system(size: 13)).foregroundStyle(SK.ink).fixedSize(horizontal: false, vertical: true)
                    if let info { SKInfo(text: info) }
                    if isNew { SKNew() }
                }
                if let sub { Text(sub).font(.system(size: 11.5)).foregroundStyle(SK.ink3).fixedSize(horizontal: false, vertical: true) }
            }
        } trail: { control }
        .frame(minHeight: 30)
        .padding(.vertical, sub == nil ? 2 : 5)
    }
}

extension SKLine where Control == EmptyView {
    init(label: String, sub: String? = nil, info: String? = nil) {
        self.init(label: label, sub: sub, info: info, control: { EmptyView() })
    }
}

/// Settings few people touch, folded away at the foot of a card.
struct SKFold<Content: View>: View {
    let title: String
    var info: String?
    var id: String?
    @State var open = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Rectangle().fill(SK.line).frame(height: 1).padding(.vertical, 4)
            HStack(spacing: 6) {
                Button { withAnimation(.snappy(duration: 0.2)) { open.toggle() } } label: {
                    HStack(spacing: 7) {
                        SKChevron(open: open)
                        Text(title).font(.system(size: 13)).foregroundStyle(SK.ink2)
                    }
                    .frame(minHeight: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(open ? "Open" : "Closed")
                .accessibilityIdentifier(id ?? "")
                if let info { SKInfo(text: info) }
            }
            if open { content }
        }
    }
}

struct SKChevron: View {
    let open: Bool
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(SK.ink3)
            .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 12)
    }
}

/// Pages within a page: words over a line, the chosen one underlined, an action at the end.
struct SKTabs<Value: Hashable, Action: View>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String, id: String)]
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .bottom, spacing: 26) {
            ForEach(options, id: \.value) { option in
                let on = selection == option.value
                Button { selection = option.value } label: {
                    VStack(spacing: 9) {
                        Text(option.title).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(on ? SK.ink : SK.ink2)
                        Rectangle().fill(on ? SK.dark : .clear).frame(height: 2)
                    }
                    .fixedSize().contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier(option.id)
            }
            Spacer(minLength: 0)
            action.padding(.bottom, 7)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(SK.line).frame(height: 1) }
    }
}

/// An on/off choice among several, shown as a word in a capsule: filled when on.
struct SKChip: View {
    let title: String
    @Binding var isOn: Bool
    /// Always on: drawn plainly, not a button.
    var fixed = false
    var id: String?

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(title).font(.system(size: 12.5, weight: isOn ? .medium : .regular)).lineLimit(1).fixedSize()
                .foregroundStyle(fixed ? Color(light: 0x6F4A1F, dark: 0xE0B98A) : isOn ? Color(light: 0xFFFFFF, dark: 0x1E1914) : SK.ink3)
                .padding(.horizontal, 13).frame(height: 28)
                .background(Capsule().fill(fixed ? SK.tag : isOn ? SK.brown : .clear))
                .overlay(Capsule().strokeBorder(isOn || fixed ? .clear : SK.control))
                .contentShape(Capsule())
        }
        // Not disabled(): that would fade it, and a tab that always shows would look switched off.
        .buttonStyle(.plain).allowsHitTesting(!fixed)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn).disabled(fixed).accessibilityIdentifier(id ?? "") }
    }
}

/// One thing in a list inside a card: a small icon, its name and badge, a line, its actions.
struct SKRow<Actions: View>: View {
    let symbol: String
    let name: String
    var badge: String?
    var detail: String?
    /// Lines under the detail, such as a skill's steps.
    var lines: [String] = []
    /// A line above it: every row but the first.
    var ruled = false
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if ruled { Rectangle().fill(SK.line).frame(height: 1) }
            SKSplit(minLead: 240, indent: 42) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 8).fill(SK.tile).frame(width: 30, height: 30)
                        .overlay(SKGlyph(symbol, size: 17).foregroundStyle(Color(hex: 0xF5E8D2)))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(SK.ink).lineLimit(1).truncationMode(.tail)
                            if let badge { SKTag(text: badge) }
                        }
                        if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(SK.ink3).fixedSize(horizontal: false, vertical: true) }
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(size: 12)).foregroundStyle(SK.ink2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } trail: { actions }
            .padding(.vertical, 8)
        }
    }
}

/// A heading between cards, with its line.
struct SKSection: View {
    let symbol: String
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 9) {
                SKGlyph(symbol, size: 18)
                Text(title).font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(SK.ink)
            Text(subtitle).font(.system(size: 12.5)).foregroundStyle(SK.ink2)
        }
        .padding(.top, 6)
    }
}

/// One thing in its own card: a large icon, its name and badge, a line, its details, its actions.
struct SKItem<Actions: View>: View {
    typealias Tile = SKTileKind
    let tile: Tile
    let name: String
    var badge: String?
    let description: String
    var meta: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        SKSplit(minLead: 300, indent: 64) {
            HStack(spacing: 14) {
                SKTile(tile: tile)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(SK.ink).lineLimit(1).fixedSize()
                        if let badge { SKTag(text: badge) }
                    }
                    Text(description).font(.system(size: 12.5)).foregroundStyle(SK.ink2).fixedSize(horizontal: false, vertical: true)
                    if let meta { Text(meta).font(.system(size: 11.5)).foregroundStyle(SK.ink3).fixedSize(horizontal: false, vertical: true) }
                }
            }
        } trail: { HStack(spacing: 9) { actions } }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 13).fill(SK.card))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(SK.line))
    }
}

/// A logo on white, a logo drawn for a dark ground (Kiro's white ghost), or an SF Symbol.
enum SKTileKind: Equatable { case logo(String, onDark: Bool = false), symbol(String) }

struct SKTile: View {
    let tile: SKTileKind
    var body: some View {
        switch tile {
        case .logo(let name, let onDark):
            ZStack {
                RoundedRectangle(cornerRadius: 11).fill(onDark ? SK.tile : .white)
                RoundedRectangle(cornerRadius: 11).strokeBorder(onDark ? .clear : SK.line)
                if let image = SK.resource("Logos/\(name).svg") { Image(nsImage: image).resizable().scaledToFit().padding(11) }
            }
            .frame(width: 50, height: 50)
        case .symbol(let symbol):
            RoundedRectangle(cornerRadius: 11).fill(SK.tile).frame(width: 50, height: 50)
                .overlay(SKGlyph(symbol, size: 25).foregroundStyle(Color(hex: 0xF5E8D2)))
        }
    }
}


// MARK: - Small parts

struct SKNew: View {
    var body: some View {
        Text("New").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(SK.onDark)
            .padding(.horizontal, 6).frame(height: 16).background(Capsule().fill(SK.dark))
    }
}

struct SKTag: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(Color(light: 0x6F4A1F, dark: 0xE0B98A)).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).frame(height: 20).background(Capsule().fill(SK.tag))
    }
}

/// The (i): the explanation that used to be a paragraph, in a popover.
struct SKInfo: View {
    let text: String
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            SKGlyph("info.circle", size: 15).foregroundStyle(SK.ink3)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Text(text).font(.system(size: 12)).foregroundStyle(SK.ink).fixedSize(horizontal: false, vertical: true)
                .frame(width: 280, alignment: .leading).padding(14)
        }
        .accessibilityLabel("About this setting")
        .accessibilityHint(text)
    }
}

struct SKStatus: View {
    enum Tone { case ok, wait, off }
    let text: String
    var tone: Tone = .ok
    var body: some View {
        HStack(spacing: 6) {
            switch tone {
            case .ok: SKGlyph("checkmark.circle.fill", size: 15)
            case .wait: Circle().frame(width: 7, height: 7)
            case .off: Circle().frame(width: 7, height: 7)
            }
            Text(text).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(tone == .ok ? SK.ok : tone == .wait ? SK.wait : SK.ink3)
        .padding(.horizontal, 11).frame(height: 28)
        .background(Capsule().fill(tone == .ok ? SK.okBack : tone == .wait ? SK.waitBack : SK.tag))
    }
}

struct SKButtonStyle: ButtonStyle {
    enum Kind { case outline, dark, danger }
    var kind: Kind = .outline
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .lineLimit(1).fixedSize()
            .foregroundStyle(kind == .dark ? SK.onDark : kind == .danger ? SK.risk : SK.ink)
            .padding(.horizontal, 13).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(kind == .dark ? SK.dark : kind == .danger ? SK.riskBack : SK.field))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(kind == .outline ? SK.control : .clear))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

extension ButtonStyle where Self == SKButtonStyle {
    static var skOutline: SKButtonStyle { SKButtonStyle(kind: .outline) }
    static var skDark: SKButtonStyle { SKButtonStyle(kind: .dark) }
    static var skDanger: SKButtonStyle { SKButtonStyle(kind: .danger) }
}

/// The "…" button: a menu of the rarer actions.
/// The "…" button: more actions and the details, in a small popover. A button and a popover
/// rather than a SwiftUI Menu: a Menu given a custom label with plain button styling did not open
/// when clicked (reported 2026-12-10, on every page).
struct SKMore<Items: View>: View {
    @ViewBuilder var items: Items
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            SKGlyph("ellipsis", size: 17).foregroundStyle(SK.ink)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(SK.field))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SK.control))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain).fixedSize()
        .accessibilityLabel("More")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) { items }
                .buttonStyle(SKMenuRowStyle())
                .font(.system(size: 13))
                .foregroundStyle(SK.ink)
                .frame(minWidth: 180, maxWidth: 300, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)
                .background(SK.card)
                // An action closes it, as a menu would.
                .simultaneousGesture(TapGesture().onEnded { open = false })
        }
    }
}

/// A row in SKMore's popover: full width, highlighted under the pointer; destructive ones in red.
struct SKMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .foregroundStyle(configuration.role == .destructive ? SK.risk : SK.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering || configuration.isPressed ? SK.select : .clear))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

struct SKToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule().fill(configuration.isOn ? SK.brown : Color(light: 0xE4D3B6, dark: 0x4B3E31))
                .frame(width: 32, height: 19)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.12), radius: 1, y: 0.5).padding(2)
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// A toggle drawn the Settings way, with no label of its own (the row holds the words).
struct SKSwitch: View {
    @Binding var isOn: Bool
    var id: String?
    var body: some View {
        Toggle("", isOn: $isOn).toggleStyle(SKToggleStyle()).labelsHidden()
            .accessibilityIdentifier(id ?? "")
    }
}

/// A row of choices; the chosen one lifts.
struct SKSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                Button { selection = value } label: {
                    Text(title).font(.system(size: 12, weight: selection == value ? .medium : .regular))
                        .foregroundStyle(selection == value ? SK.ink : SK.ink2)
                        .padding(.horizontal, 11).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(selection == value ? SK.field : .clear)
                            .shadow(color: .black.opacity(selection == value ? 0.1 : 0), radius: 1, y: 0.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(light: 0xF1E3CB, dark: 0x2E261C)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SK.line))
        .fixedSize()
    }
}

/// A slider with tick marks and a word under each end.
struct SKSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var step: Double?
    var left: String?
    var right: String?
    var body: some View {
        VStack(spacing: 2) {
            Group {
                if let step { Slider(value: $value, in: range, step: step) } else { Slider(value: $value, in: range) }
            }
            .tint(SK.brown).controlSize(.small)
            if let left, let right {
                HStack { Text(left); Spacer(); Text(right) }.font(.system(size: 10.5)).foregroundStyle(SK.ink3)
            }
        }
        .frame(width: 220)
    }
}

struct SKKeys: View {
    let keys: String
    var body: some View {
        Text(keys).font(.system(size: 12)).tracking(0.5).foregroundStyle(SK.ink)
            .padding(.horizontal, 9).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(SK.field))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(SK.control))
    }
}

/// Picture choices: the theme, the mood.
struct SKChoices<Value: Hashable>: View {
    struct Choice { let value: Value; let name: String; let sub: String; var art: String?; var symbol: String?; var dark = false }
    @Binding var selection: Value
    let choices: [Choice]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { cards }
            VStack(spacing: 8) { cards }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var cards: some View {
            ForEach(choices, id: \.value) { choice in
                let on = choice.value == selection
                Button { selection = choice.value } label: {
                    HStack(spacing: 10) {
                        if let art = choice.art, let image = SK.resource(art) {
                            Image(nsImage: image).resizable().scaledToFill().frame(width: 40, height: 40).blendMode(.multiply)
                                .mask(RadialGradient(colors: [.black, .black, .clear], center: .center, startRadius: 0, endRadius: 22))
                        } else if let symbol = choice.symbol {
                            SKGlyph(symbol, size: 28).frame(width: 34, height: 34)
                        } else {
                            RoundedRectangle(cornerRadius: 6).fill(choice.dark ? Color(hex: 0x2C251E) : Color(hex: 0xFBF5EA))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(choice.dark ? Color(hex: 0x3A3128) : SK.line))
                                .frame(width: 34, height: 28)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(choice.name).font(.system(size: 13, weight: .semibold))
                            Text(on ? "Selected" : choice.sub).font(.system(size: 11)).opacity(0.7)
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(choice.dark ? Color(hex: 0xF5E8D2) : SK.ink)
                    .padding(.horizontal, 12).frame(height: 54)
                    .background(RoundedRectangle(cornerRadius: 11).fill(choice.dark ? Color(hex: 0x1F1A15) : on ? SK.chosen : SK.field))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(on ? SK.brown : choice.dark ? .clear : SK.line, lineWidth: on ? 2 : 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
    }
}

/// A menu of choices drawn like the other controls.
struct SKPopup<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    var body: some View {
        SKMenuButton(title: options.first { $0.0 == selection }?.1 ?? "Choose") {
            Picker("", selection: $selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.inline).labelsHidden()
        }
    }
}

/// A white, outlined menu button showing the current choice; the items are anything.
struct SKMenuButton<Items: View>: View {
    let title: String
    @ViewBuilder var items: Items
    var body: some View {
        Menu { items } label: {
            HStack(spacing: 8) {
                Text(title).lineLimit(1)
                SKGlyph("chevron.up.chevron.down", size: 12).foregroundStyle(SK.ink3)
            }
            .font(.system(size: 12.5)).foregroundStyle(SK.ink)
            .padding(.horizontal, 11).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(SK.field))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(SK.control))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}
