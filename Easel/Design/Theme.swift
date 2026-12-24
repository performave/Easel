import SwiftUI
import CoreText

extension Color {
    /// A color that follows the window's appearance.
    init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) {
        self.init(nsColor: NSColor(name: nil) { look in
            let isDark = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }

    static let ink = Color(light: 0x1c2024, dark: 0xedeef0)
    static let second = Color(light: 0x60646c, dark: 0xb0b4ba)
    static let faint = Color(light: 0xb9bbc6, dark: 0x5a6169)
    static let focus = Color(light: 0x1d6fb8, dark: 0x70b8ff)
    static let shell = Color(light: 0xffffff, dark: 0x111113)
    static let panel = Color(light: 0xfafafb, dark: 0x161719)
    static let tray = Color(light: 0xf3f4f6, dark: 0x1d1e21)
    static let card = Color(light: 0xffffff, dark: 0x202225)
    static let ring = Color(light: 0x00062e, dark: 0xffffff, lightAlpha: 0.16, darkAlpha: 0.14)
    static let hairline = Color(light: 0x00062e, dark: 0xffffff, lightAlpha: 0.1, darkAlpha: 0.09)
    static let hover = Color(light: 0x00062e, dark: 0xffffff, lightAlpha: 0.05, darkAlpha: 0.07)
    static let chosen = Color(light: 0x00062e, dark: 0xffffff, lightAlpha: 0.075, darkAlpha: 0.11)
    static let done = Color(light: 0x30a46c, dark: 0x33b074)
    static let soon = Color(light: 0x99580b, dark: 0xffb457)
    static let late = Color(light: 0xce2c31, dark: 0xff9592)
    static let mark = Color(light: 0xffe08a, dark: 0x6b5410)
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
    }
    convenience init?(css: String) {
        let t = css.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        self.init(hex: v)
    }
    var css: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02x%02x%02x", Int(c.redComponent * 255 + 0.5), Int(c.greenComponent * 255 + 0.5), Int(c.blueComponent * 255 + 0.5))
    }
}

enum Fonts {
    /// The bundled faces are woff2, which the Info.plist key does not cover.
    static func register() {
        for weight in ["400", "500", "600"] {
            guard let url = Bundle.main.url(forResource: "Geist-\(weight)", withExtension: "woff2") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
    /// The same faces for text that a web view draws.
    static let css: String = ["400", "500", "600"].map { weight in
        guard let url = Bundle.main.url(forResource: "Geist-\(weight)", withExtension: "woff2"), let data = try? Data(contentsOf: url) else { return "" }
        return "@font-face{font-family:Geist;font-weight:\(weight);src:url(data:font/woff2;base64,\(data.base64EncodedString())) format('woff2')}"
    }.joined()
}

extension Font {
    static func geist(_ size: CGFloat = 14, _ weight: Font.Weight = .regular) -> Font {
        let face = weight == .semibold || weight == .bold ? "Geist-SemiBold" : weight == .medium ? "Geist-Medium" : "Geist-Regular"
        return .custom(face, fixedSize: size)
    }
}

extension View {
    /// A white card with a one point ring, the surface everything readable sits on.
    func cardSurface(_ radius: CGFloat = 8) -> some View {
        background(Color.card, in: .rect(cornerRadius: radius))
            .clipShape(.rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Color.ring) }
            .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
    }

    /// Floating controls: glass where the system has it, a frosted capsule where it does not.
    @ViewBuilder func floating(_ radius: CGFloat = 16) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            background(.regularMaterial, in: .rect(cornerRadius: radius))
                .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Color.hairline) }
                .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
        }
    }

    func hairline(_ edge: VerticalEdge = .top) -> some View {
        overlay(alignment: edge == .top ? .top : .bottom) { Color.hairline.frame(height: 1).allowsHitTesting(false) }
    }

    func rowHover(_ on: Bool = false, radius: CGFloat = 8) -> some View { modifier(RowHover(on: on, radius: radius)) }
}

private struct RowHover: ViewModifier {
    var on: Bool
    var radius: CGFloat
    @State private var over = false
    func body(content: Content) -> some View {
        content
            .background(on ? Color.chosen : over ? Color.hover : .clear, in: .rect(cornerRadius: radius))
            .contentShape(.rect(cornerRadius: radius))
            .onHover { over = $0 }
    }
}

/// A titled tray holding one card of rows.
struct Tray<Content: View, Accessory: View>: View {
    var title: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.geist(14, .medium)).foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                accessory
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity)
                .cardSurface()
        }
        .padding(4)
        .background(Color.tray, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline) }
    }
}
extension Tray where Accessory == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

/// Rows with a hairline between each.
struct Rows<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    var data: Data
    @ViewBuilder var row: (Data.Element) -> Row
    init(_ data: Data, @ViewBuilder row: @escaping (Data.Element) -> Row) { self.data = data; self.row = row }
    var body: some View {
        ForEach(data) { item in
            row(item).overlay(alignment: .top) {
                if item.id != data.first?.id { Color.hairline.frame(height: 1) }
            }
        }
    }
}

struct InkButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.geist(14, .medium))
            .foregroundStyle(Color.shell)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Color.ink.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
    }
}

struct QuietButton: ButtonStyle {
    var height: CGFloat = 32
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.geist(height < 30 ? 13 : 14, .medium))
            .foregroundStyle(enabled ? Color.ink : Color.faint)
            .padding(.horizontal, 12)
            .frame(height: height)
            .background(configuration.isPressed ? Color.tray : Color.card, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.ring) }
            .contentShape(.rect)
    }
}

/// An icon on its own, always with a name for tooltips and VoiceOver.
struct IconButton: View {
    var icon: String
    var label: String
    var size: CGFloat = 30
    var on = false
    var action: () -> Void
    init(_ icon: String, _ label: String, size: CGFloat = 30, on: Bool = false, action: @escaping () -> Void) {
        self.icon = icon; self.label = label; self.size = size; self.on = on; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Icon(icon, size: size * 0.56)
                .foregroundStyle(on ? Color.focus : Color.second)
                .frame(width: size, height: size)
                .rowHover(on, radius: size * 0.24)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A row of choices where one is on.
struct Segments<Value: Hashable>: View {
    @Binding var value: Value
    var options: [(Value, String)]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { option in
                let on = option.0 == value
                Button { value = option.0 } label: {
                    Text(option.1)
                        .font(.geist(13, on ? .medium : .regular))
                        .foregroundStyle(on ? Color.ink : Color.second)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background {
                            if on { RoundedRectangle(cornerRadius: 7).fill(Color.card).shadow(color: .black.opacity(0.12), radius: 1.5, y: 1) }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.chosen.opacity(0.8), in: .rect(cornerRadius: 9))
        .fixedSize()
    }
}

extension Text {
    static func quiet(_ t: String) -> Text { Text(t).foregroundStyle(Color(light: 0x8b8d98, dark: 0x7a8088)) }
}

/// A menu that shows the choice in force.
struct Choice<Value: Hashable>: View {
    var label: String
    @Binding var value: Value
    var options: [(Value, String)]
    var body: some View {
        Menu { ForEach(options, id: \.0) { o in Button { value = o.0 } label: { if o.0 == value { Label(o.1, systemImage: "checkmark") } else { Text(o.1) } } } } label: {
            HStack(spacing: 6) { Text(options.first { $0.0 == value }?.1 ?? label).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1); Icon("chevronDown", size: 12).foregroundStyle(Color.second) }.padding(.horizontal, 9).frame(height: 30).rowHover()
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(label).accessibilityValue(options.first { $0.0 == value }?.1 ?? "")
        #if DEBUG
        .onAppear { if Demo.on { DemoScript.menus[label, default: []].append { name in guard let o = options.first(where: { $0.1 == name }) else { return false }; value = o.0; return true } } }
        #endif
    }
}

struct Field: View {
    var prompt: String
    @Binding var text: String
    var icon: String?
    var submit: () -> Void = {}
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            if let icon { Icon(icon, size: 16).foregroundStyle(Color.second) }
            TextField("", text: $text, prompt: .quiet(prompt)).labelsHidden().accessibilityLabel(prompt).textFieldStyle(.plain).font(.geist(14)).foregroundStyle(Color.ink).focused($focused).onSubmit(submit)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Color.card, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Color.focus : Color.ring, lineWidth: focused ? 1.5 : 1) }
    }
}

/// What a pane shows when there is nothing in it.
struct Empty: View {
    var icon: String
    var text: String
    var retry: (() -> Void)?
    init(_ icon: String, _ text: String, retry: (() -> Void)? = nil) { self.icon = icon; self.text = text; self.retry = retry }
    var body: some View {
        VStack(spacing: 12) {
            Icon(icon, size: 34).foregroundStyle(Color.second)
            Text(text).font(.geist(14)).foregroundStyle(Color.second).multilineTextAlignment(.center)
            if let retry { Button("Try again", action: retry).buttonStyle(QuietButton()) }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
