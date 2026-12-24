import SwiftUI

/// A writing surface with bold, italic, lists and pasted pictures, through the system's own shortcuts and Format commands.
struct RichEditor<Trailing: View, Notice: View>: View {
    @Binding var text: NSAttributedString
    /// Room around the words, for a page rather than a box.
    var inset: CGFloat = 18
    @ViewBuilder var trailing: Trailing
    /// Something to answer or know about, between the tools and the words.
    @ViewBuilder var notice: Notice
    @State private var scroll = RichText.make()
    private var view: NSTextView { scroll.documentView as! NSTextView }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                IconButton("heading", "Heading", size: 28) { heading() }
                IconButton("bold", "Bold", size: 28) { trait(.boldFontMask) }
                IconButton("italic", "Italic", size: 28) { trait(.italicFontMask) }
                IconButton("underline", "Underline", size: 28) { view.underline(nil) }
                IconButton("list", "Bulleted list", size: 28) { list(.disc) }
                IconButton("list.number", "Numbered list", size: 28) { list(.decimal) }
                IconButton("table", "Table", size: 28) { view.window?.makeFirstResponder(view); view.orderFrontTablePanel(nil) }
                Spacer()
                trailing
            }.padding(.leading, max(8, inset - 7)).padding(.trailing, max(8, inset)).frame(height: inset > 20 ? 52 : 36).hairline(.bottom)
            notice
            Surface(scroll: scroll, text: $text).onChange(of: inset, initial: true) { view.textContainerInset = .init(width: inset - 5, height: inset > 20 ? 20 : 18) }
        }
    }
    private func change(_ range: NSRange, _ edit: (NSTextStorage) -> Void) {
        guard let storage = view.textStorage, view.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing(); edit(storage); storage.endEditing(); view.didChangeText()
        view.window?.makeFirstResponder(view)
    }
    private func trait(_ mask: NSFontTraitMask) {
        let range = view.selectedRange(), fonts = NSFontManager.shared
        func flip(_ f: NSFont) -> NSFont { fonts.traits(of: f).contains(mask) ? fonts.convert(f, toNotHaveTrait: mask) : fonts.convert(f, toHaveTrait: mask) }
        if range.length == 0 { view.typingAttributes[.font] = flip(view.typingAttributes[.font] as? NSFont ?? RichText.body); view.window?.makeFirstResponder(view); return }
        let to = flip(view.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? RichText.body), on = fonts.traits(of: to).contains(mask)
        change(range) { s in s.enumerateAttribute(.font, in: range) { v, r, _ in let f = v as? NSFont ?? RichText.body; s.addAttribute(.font, value: on ? fonts.convert(f, toHaveTrait: mask) : fonts.convert(f, toNotHaveTrait: mask), range: r) } }
    }
    private func heading() {
        let range = (view.string as NSString).paragraphRange(for: view.selectedRange()), big = NSFont(name: "Geist-Medium", size: 20) ?? .boldSystemFont(ofSize: 20)
        guard range.length > 0 else { view.typingAttributes[.font] = big; view.window?.makeFirstResponder(view); return }
        let isOn = (view.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)?.pointSize == 20
        change(range) { $0.addAttribute(.font, value: isOn ? RichText.body : big, range: range) }
    }
    private func list(_ mark: NSTextList.MarkerFormat) {
        let range = (view.string as NSString).paragraphRange(for: view.selectedRange()), list = NSTextList(markerFormat: mark, options: 0)
        change(range) { s in
            let lines = (s.string as NSString).substring(with: range).components(separatedBy: "\n"), style = NSMutableParagraphStyle()
            style.textLists = [list]; style.headIndent = 28; style.tabStops = [NSTextTab(textAlignment: .left, location: 10), NSTextTab(textAlignment: .left, location: 28)]
            let made = lines.enumerated().map { i, line in line.isEmpty && i == lines.count - 1 && lines.count > 1 ? "" : "\t\(list.marker(forItemNumber: i + 1))\t\(line)" }.joined(separator: "\n")
            s.replaceCharacters(in: range, with: NSAttributedString(string: made, attributes: [.font: RichText.body, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]))
        }
    }

    private struct Surface: NSViewRepresentable {
        var scroll: NSScrollView
        var view: NSTextView { scroll.documentView as! NSTextView }
        @Binding var text: NSAttributedString
        func makeCoordinator() -> Coordinator { Coordinator(self) }
        func makeNSView(context: Context) -> NSScrollView {
            view.delegate = context.coordinator
            view.textStorage?.setAttributedString(text)
            view.textStorage?.addAttribute(.foregroundColor, value: NSColor.labelColor, range: .init(location: 0, length: view.textStorage?.length ?? 0))
            scroll.drawsBackground = false; scroll.hasVerticalScroller = true
            return scroll
        }
        func updateNSView(_ v: NSScrollView, context: Context) {
            context.coordinator.parent = self
            guard !context.coordinator.typing, !text.isEqual(to: context.coordinator.shown) else { return }
            // Changed somewhere else, such as the same draft in another window.
            context.coordinator.shown = text
            let place = view.selectedRange()
            view.textStorage?.setAttributedString(text)
            view.textStorage?.addAttribute(.foregroundColor, value: NSColor.labelColor, range: .init(location: 0, length: text.length))
            view.setSelectedRange(.init(location: min(place.location, text.length), length: 0))
        }
        final class Coordinator: NSObject, NSTextViewDelegate {
            var parent: Surface, typing = false, shown: NSAttributedString
            init(_ p: Surface) { parent = p; shown = p.text }
            func textDidChange(_ n: Notification) { typing = true; shown = NSAttributedString(attributedString: parent.view.attributedString()); parent.text = shown; typing = false }
        }
    }
}

extension RichEditor where Trailing == EmptyView, Notice == EmptyView { init(text: Binding<NSAttributedString>) { self.init(text: text, trailing: { EmptyView() }, notice: { EmptyView() }) } }

@MainActor enum RichText {
    static let body = NSFont(name: "Geist-Regular", size: 15) ?? .systemFont(ofSize: 15)
    static func make() -> NSScrollView {
        let scroll = NSScrollView(), v = Paper(frame: .init(x: 0, y: 0, width: 400, height: 200))
        v.minSize = .zero; v.maxSize = .init(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        v.isVerticallyResizable = true; v.isHorizontallyResizable = false; v.autoresizingMask = [.width]; v.textContainer?.widthTracksTextView = true
        scroll.documentView = v
        v.isRichText = true; v.importsGraphics = true; v.allowsUndo = true; v.usesFindBar = true; v.isAutomaticLinkDetectionEnabled = true; v.isContinuousSpellCheckingEnabled = true
        v.drawsBackground = false; v.textContainerInset = .init(width: 18, height: 18); v.font = body; v.textColor = .labelColor
        v.typingAttributes = [.font: body, .foregroundColor: NSColor.labelColor]
        return scroll
    }

    /// Takes the first click even when another window is in front, so writing beside a source needs one click.
    private final class Paper: NSTextView { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
}

extension NSAttributedString {
    /// Clean HTML for Canvas: structure kept, fonts and colors left to Canvas.
    var canvasHTML: String {
        let setup: [DocumentAttributeKey: Any] = [.documentType: DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue, .excludedElements: ["doctype", "html", "head", "body", "xml", "meta", "style", "font", "span"]]
        guard let data = try? data(from: NSRange(location: 0, length: length), documentAttributes: setup) else { return "<p>\(string.escapedHTML)</p>" }
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: #" (class|style)="[^"]*""#, with: "", options: .regularExpression)
    }
}
