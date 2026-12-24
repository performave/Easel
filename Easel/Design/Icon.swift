import SwiftUI

/// The Marker set: a fine even line with a swipe of highlighter over the working part,
/// drawn on a 24 point grid.
struct Icon: View {
    var name: String
    var size: CGFloat
    var tint: Color
    var tintStrength: Double

    init(_ name: String, size: CGFloat = 18, tint: Color = .focus, strength: Double = 0.32) {
        self.name = name; self.size = size; self.tint = tint; tintStrength = strength
    }

    var body: some View {
        // The few everyday symbols the drawn set has nothing recognizable for.
        if name.contains(".") { Image(systemName: name).font(.system(size: size * 0.82)).frame(width: size, height: size).accessibilityHidden(true) } else { drawn }
    }
    private var drawn: some View {
        Canvas { context, canvas in
            let scale = canvas.width / 24
            for stroke in Drawings.shared.marks(name) {
                let path = stroke.path.applying(.init(scaleX: scale, y: scale))
                switch stroke.kind {
                case .tint: context.fill(path, with: .color(tint.opacity(tintStrength)))
                case .fill: context.fill(path, with: .foreground)
                case .line: context.stroke(path, with: .foreground, style: .init(lineWidth: 1.6 * stroke.weight * scale, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

final class Drawings {
    enum Kind: String { case tint, line, fill }
    struct Mark { var kind: Kind; var path: Path; var weight: Double }
    static let shared = Drawings()

    private var raw: [String: [[Any]]] = [:]
    private var ready: [String: [Mark]] = [:]
    private init() {
        guard let url = Bundle.main.url(forResource: "icons", withExtension: "json"), let data = try? Data(contentsOf: url) else { return }
        raw = (try? JSONSerialization.jsonObject(with: data) as? [String: [[Any]]]) ?? [:]
    }

    func marks(_ name: String) -> [Mark] {
        if let done = ready[name] { return done }
        let made: [Mark] = (raw[name] ?? []).compactMap { part in
            guard part.count == 3, let k = part[0] as? String, let kind = Kind(rawValue: k), let d = part[1] as? String, let w = part[2] as? NSNumber else { return nil }
            return Mark(kind: kind, path: Self.path(d), weight: w.doubleValue)
        }
        assert(!made.isEmpty, "no icon called \(name)")
        ready[name] = made
        return made
    }

    /// The drawings use absolute M, L, H, V, C, A and Z only.
    static func path(_ d: String) -> Path {
        var path = Path(), at = CGPoint.zero, start = CGPoint.zero
        let scanner = Scanner(string: d)
        scanner.charactersToBeSkipped = CharacterSet(charactersIn: " ,\n")
        var command: Character = "M"
        func n() -> Double { scanner.scanDouble() ?? 0 }
        func p() -> CGPoint { let x = n(); return CGPoint(x: x, y: n()) }
        while !scanner.isAtEnd {
            let mark = scanner.currentIndex
            if let c = scanner.scanCharacter(), c.isLetter { command = c } else { scanner.currentIndex = mark }
            let before = scanner.currentIndex
            switch command {
            case "M": at = p(); start = at; path.move(to: at); command = "L"
            case "L": at = p(); path.addLine(to: at)
            case "H": at.x = n(); path.addLine(to: at)
            case "V": at.y = n(); path.addLine(to: at)
            case "C": let a = p(), b = p(); at = p(); path.addCurve(to: at, control1: a, control2: b)
            case "A":
                let rx = n(), ry = n(), turn = n(), large = n() != 0, sweep = n() != 0, end = p()
                arc(&path, from: at, to: end, rx: rx, ry: ry, turn: turn * .pi / 180, large: large, sweep: sweep)
                at = end
            case "Z": path.closeSubpath(); at = start
            default: return path
            }
            if scanner.currentIndex == before, command != "Z" { return path }
        }
        return path
    }

    private static func arc(_ path: inout Path, from a: CGPoint, to b: CGPoint, rx: Double, ry: Double, turn: Double, large: Bool, sweep: Bool) {
        guard rx > 0, ry > 0, a != b else { path.addLine(to: b); return }
        var rx = rx, ry = ry
        let c = cos(turn), s = sin(turn), dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x = c * dx + s * dy, y = c * dy - s * dx
        let fit = x * x / (rx * rx) + y * y / (ry * ry)
        if fit > 1 { rx *= fit.squareRoot(); ry *= fit.squareRoot() }
        let top = rx * rx * ry * ry - rx * rx * y * y - ry * ry * x * x, under = rx * rx * y * y + ry * ry * x * x
        let k = (large == sweep ? -1 : 1) * max(0, top / under).squareRoot()
        let cx = k * rx * y / ry, cy = -k * ry * x / rx
        let from = atan2((y - cy) / ry, (x - cx) / rx)
        var sweepBy = atan2((-y - cy) / ry, (-x - cx) / rx) - from
        if sweep, sweepBy < 0 { sweepBy += 2 * .pi } else if !sweep, sweepBy > 0 { sweepBy -= 2 * .pi }
        let place = CGAffineTransform(a: c * rx, b: s * rx, c: -s * ry, d: c * ry, tx: c * cx - s * cy + (a.x + b.x) / 2, ty: s * cx + c * cy + (a.y + b.y) / 2)
        let steps = max(1, Int((abs(sweepBy) / (.pi / 2)).rounded(.up))), step = sweepBy / Double(steps), h = 4 / 3 * tan(step / 4)
        for i in 0..<steps {
            let t = from + step * Double(i), u = t + step
            path.addCurve(to: CGPoint(x: cos(u), y: sin(u)).applying(place),
                          control1: CGPoint(x: cos(t) - h * sin(t), y: sin(t) + h * cos(t)).applying(place),
                          control2: CGPoint(x: cos(u) + h * sin(u), y: sin(u) - h * cos(u)).applying(place))
        }
    }
}
