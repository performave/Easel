#if DEBUG
import AppKit
import WebKit
import PDFKit

/// `-do "wait 2; click 300 200; drag 400 60 400 300; type hello; shot home"` plays input into the
/// app's own windows and saves pictures of them, without touching the real pointer.
/// Points are from the top left of the frontmost window, or of window n with `on n`.
@MainActor enum DemoScript {
    /// Every menu on screen, by name. Opening one for real would show it.
    static var menus: [String: [(String) -> Bool]] = [:]
    private static var ran = false
    static var signOut: (() async -> Void)?
    static func run() async {
        let args = ProcessInfo.processInfo.arguments
        guard !ran else { return }
        ran = true
        guard Demo.on, let i = args.firstIndex(of: "-do"), args.indices.contains(i + 1) else { return }
        var target: NSWindow?
        for line in args[i + 1].split(separator: ";") {
            let w = line.split(separator: " ").map(String.init), n = w.dropFirst().compactMap(Double.init)
            let window = target ?? Tiler.windows.first
            switch w.first {
            case "wait": try? await Task.sleep(for: .seconds(n[0]))
            case "on": let all = Tiler.windows.sorted { $0.windowNumber < $1.windowNumber }; target = all.indices.contains(Int(n[0])) ? all[Int(n[0])] : nil; target?.makeKeyAndOrderFront(nil)
            case "size": try? await Task.sleep(for: .milliseconds(700)); window?.setFrame(NSRect(x: 40, y: 60, width: n[0], height: n[1]), display: true)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            case "tile": if let l = Tiler.Layout(rawValue: w[1]) { Tiler.arrange(l) }
            case "apart": if let o = Library.shared?.main { o.go(w[1] == "here" ? o.route : .workspace(.init(context: w[1], assignment: nil, title: "")), apart: true) }
            case "step": Library.shared?.main?.step(Int(n[0]))
            case "closepage": print("closed", Library.shared?.main?.closeCurrent() ?? false); fflush(stdout)
            case "detach": if let o = Library.shared?.main { o.step(1); if let i = o.currentItem { o.detach(i) } }
            case "reopen": Library.shared?.reopen(nil)
            case "shut": window?.performClose(nil)
            case "go":
                // go courses/1, go item topic courses/1 61
                if let o = Library.shared?.main { if w[1] == "item" { let made = Item(kind: .init(rawValue: w[2]) ?? .page, context: w[3], ref: w.count > 4 ? w[4] : "", title: w.dropFirst(5).joined(separator: " ")); if w[2] == "assignment" { o.go(.workspace(.init(context: w[3], assignment: Int(w[4]), title: made.title)), apart: false) } else { o.open(made, apart: false) } } else if let r = ["home": Route.home, "inbox": .inbox, "calendar": .calendar, "grades": .grades, "courses": .courses][w[1]] { o.go(r, apart: false) } else { o.go(.workspace(.init(context: w[1], assignment: nil, title: "")), apart: false) } }
            case "tab": if let o = Library.shared?.main, let s = Section(rawValue: w[1]), let c = o.workspace?.context { o.setSection(c, s) }
            case "link":
                // Follows a link inside a page, as a click would.
                func webs(_ v: NSView) -> [WKWebView] { (v as? WKWebView).map { [$0] } ?? v.subviews.flatMap(webs) }
                let words = w.dropFirst().joined(separator: " ")
                for v in (window?.contentView).map(webs) ?? [] { if (try? await v.evaluateJavaScript("(()=>{const a=[...document.querySelectorAll('a[href]')].find(x=>x.textContent.trim()==='\(words)');if(a)a.click();return !!a})()")) as? Bool == true { break } }
            case "tap":
                // Clicks whatever a screen reader would call by this name: tap Submit, or tap 2:Send for the second one.
                var name = line.drop { $0 == " " }.dropFirst(4).description, skip = 0
                if let m = name.firstMatch(of: /^(\d+):/) { skip = Int(m.1)! - 1; name.removeSubrange(m.range) }
                let boxes = [window?.attachedSheet, NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }, window].compactMap { $0 }
                var found: (NSRect, NSWindow)?, near: (NSRect, NSWindow)?
                for box in boxes where found == nil {
                    var left = skip, stack: [Any] = [box.contentView as Any], n = 0
                    while let e = stack.popLast(), n < 9000 {
                        n += 1
                        guard let o = e as? NSObject else { continue }
                        func say(_ k: String) -> String? { let q = NSSelectorFromString(k); return o.responds(to: q) ? (o.perform(q)?.takeUnretainedValue()).flatMap { $0 as? String ?? ($0 as? NSAttributedString)?.string } : nil }
                        if [say("accessibilityLabel"), say("accessibilityTitle"), say("accessibilityValue"), say("accessibilityPlaceholderValue")].contains(name), let r = (o as? NSAccessibilityElementProtocol)?.accessibilityFrame(), r.width > 0 { if left == 0 { found = (r, box); break }; left -= 1; continue }
                        if near == nil, name.count > 3, say("accessibilityLabel")?.contains(name) == true, let r = (o as? NSAccessibilityElementProtocol)?.accessibilityFrame(), r.width > 0 { near = (r, box) }
                        if o.responds(to: NSSelectorFromString("accessibilityChildren")), let kids = o.perform(NSSelectorFromString("accessibilityChildren"))?.takeUnretainedValue() as? [Any] { stack += kids.reversed() }
                    }
                }
                if let (r, box) = found ?? near {
                    if !box.frame.contains(NSPoint(x: r.midX, y: r.midY)) { print("out of sight", name); fflush(stdout) }
                    let p = box.convertPoint(fromScreen: NSPoint(x: r.midX, y: r.midY)), x = p.x, y = box.frame.height - p.y
                    mouse(.mouseMoved, x, y, box); mouse(.leftMouseDown, x, y, box); try? await Task.sleep(for: .milliseconds(40)); mouse(.leftMouseUp, x, y, box)
                    // A window that is never in front ignores the first click on its text.
                    if let t = box.contentView?.superview?.hitTest(p) as? NSTextView { box.makeFirstResponder(t) }
                } else { print("nothing called", name); fflush(stdout) }
            case "choose":
                // choose Due dates|Daily
                let part = line.drop { $0 == " " }.dropFirst(7).split(separator: "|").map(String.init)
                if menus[part[0]]?.reversed().contains(where: { $0(part[1]) }) != true { print("no menu", part, menus.keys.sorted()); fflush(stdout) }
            case "hold": while !FileManager.default.fileExists(atPath: w[1]) { try? await Task.sleep(for: .milliseconds(200)) }
            case "signout": await signOut?(); print("signed out"); fflush(stdout)
            case "signin":
                // Fills Canvas's own form on the test server with an invented person from a file: address, then password.
                func webs(_ v: NSView) -> [WKWebView] { (v as? WKWebView).map { [$0] } ?? v.subviews.flatMap(webs) }
                let who = (try? String(contentsOfFile: w[1], encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
                for v in NSApp.windows.compactMap(\.contentView).flatMap(webs) where v.url?.host() == "localhost" && who.count == 2 {
                    print("signin", (try? await v.callAsyncJavaScript("const a=document.querySelector('[name=\"pseudonym_session[unique_id]\"],#username'),b=document.querySelector('[type=password]');if(!a||!b)return 'no form at '+location.pathname;for(const [e,x] of [[a,n],[b,p]]){Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(e,x);e.dispatchEvent(new Event('input',{bubbles:true}))};(b.form.querySelector('[type=submit]')).click();return 'sent'", arguments: ["n": who[0], "p": who[1]], contentWorld: .page)) ?? "failed")
                }; fflush(stdout)
            case "fill":
                // Menus can't be opened without showing them, so these answers are given the way the menus give them.
                if let run = QuizRuns.shared.open.first { for q in run.questions ?? [] {
                    if q.questionType == "multiple_dropdowns_question", let a = q.answers?.first { run.set(q.id, .map([a.blankId ?? "": .id(a.key)])) }
                    if q.questionType == "matching_question" { run.set(q.id, .list((q.answers ?? []).map { a in .map(["answer_id": .id(a.key), "match_id": .id(String(q.matches?.first { ["Na": "Sodium", "K": "Potassium"][a.text ?? ""] == $0.text }?.matchId ?? 0))]) })) }
                    if q.questionType == "essay_question" { let t = NSMutableAttributedString(string: "Yield is ", attributes: [.font: RichText.body]); t.append(NSAttributedString(string: "actual over theoretical", attributes: [.font: NSFont(name: "Geist-Bold", size: 15) ?? .boldSystemFont(ofSize: 15)])); run.set(q.id, .string(t.canvasHTML)) }
                    if q.questionType == "file_upload_question" { let f = URL.temporaryDirectory.appending(path: "sketch.pdf"); try? School.pdf(1).write(to: f); do { let id = try await CanvasClient.shared.upload(f, to: "/api/v1/courses/1/quizzes/\(run.quiz.id)/submissions/self/files"); run.set(q.id, .string(String(id))) } catch { print("quiz file failed", error) } }
                } } else { print("no quiz") }; fflush(stdout)
            case "ax":
                var stack: [Any] = [window?.contentView as Any], n = 0
                while let e = stack.popLast(), n < 9000 { n += 1; guard let o = e as? NSObject else { continue }
                    func say(_ k: String) -> String { let q = NSSelectorFromString(k); return o.responds(to: q) ? (o.perform(q)?.takeUnretainedValue()).map { "\($0)" } ?? "" : "" }
                    print("ax", type(of: o), say("accessibilityRole"), "|", say("accessibilityLabel"), "|", say("accessibilityTitle"), "|", say("accessibilityValue").prefix(40), (o as? NSAccessibilityElementProtocol)?.accessibilityFrame() ?? .zero)
                    if o.responds(to: NSSelectorFromString("accessibilityChildren")), let kids = o.perform(NSSelectorFromString("accessibilityChildren"))?.takeUnretainedValue() as? [Any] { stack += kids.reversed() } }
                fflush(stdout)
            case "attach":
                // Puts a made-up file where the file chooser would have: attach courses/1/1 report.pdf
                let f = URL.temporaryDirectory.appending(path: w[2]); try? School.pdf(1).write(to: f); Library.shared?.desk.files(w[1]).wrappedValue.append(f)
            case "draft":
                // Puts a started report where a person would have typed one: draft courses/1/11
                let t = NSMutableAttributedString(), space = NSMutableParagraphStyle(); space.paragraphSpacing = 8; space.lineSpacing = 3
                for (bold, words) in [(true, "Purpose"), (false, "To make alum from aluminum foil and compare the mass collected with the most the reaction could give."), (true, "Data"), (false, "The foil weighed 1.00 g. After drying overnight, the crystals weighed 14.1 g."), (true, "Calculations"), (false, "1.00 g of aluminum is 0.0371 mol. Each mole gives one mole of alum, so the theoretical yield is 17.6 g and the percent yield is 80.1%."), (true, "Discussion"), (false, "Most of the loss came from the second filtration. The solution was still warm, and alum is about twice as soluble at 40 °C as it is at 20 °C.")] {
                    t.append(NSAttributedString(string: words + "\n", attributes: [.font: bold ? NSFont(name: "Geist-SemiBold", size: 18) ?? .boldSystemFont(ofSize: 18) : RichText.body, .foregroundColor: NSColor.labelColor, .paragraphStyle: space]))
                }
                Library.shared?.desk.writing(w[1]).text = t
            case "picture":
                // Pastes a drawn picture into a draft.
                let i = NSImage(size: .init(width: 120, height: 60), flipped: false) { r in NSColor.systemTeal.setFill(); r.fill(); return true }, a = NSTextAttachment(); a.image = i
                let t = NSMutableAttributedString(string: "Before the chart. ", attributes: [.font: RichText.body]); t.append(NSAttributedString(attachment: a)); t.append(NSAttributedString(string: " After it.", attributes: [.font: RichText.body]))
                Library.shared?.desk.writing(w[1]).text = t
            case "js":
                func webs(_ v: NSView) -> [WKWebView] { (v as? WKWebView).map { [$0] } ?? v.subviews.flatMap(webs) }
                for x in NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(webs) { print("js", x.url?.absoluteString ?? "-", (try? await x.evaluateJavaScript(line.drop { $0 == " " }.dropFirst(3).description)) ?? "failed") }; fflush(stdout)
            case "find": Library.shared?.main?.searching = true
            case "panel":
                // Waits for an AI app to ask for something, then works in that card.
                for _ in 0..<150 { target = NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "approval" }; if target != nil { break }; try? await Task.sleep(for: .milliseconds(200)) }
                print("panel", Approvals.shared.waiting.map { "\($0.wants) \($0.facts) \($0.notes)" }); fflush(stdout)
            case "papers":
                func papers(_ v: NSView) -> [PDFView] { (v as? PDFView).map { [$0] } ?? v.subviews.flatMap(papers) }
                for p in NSApp.windows.compactMap(\.contentView).flatMap(papers) { print("paper", p.frame, p.visibleRect, p.scaleFactor, p.document?.pageCount ?? -1, p.visiblePages.count, p.alphaValue) }; fflush(stdout)
            case "sheets": print("sheets", NSApp.windows.filter { $0.attachedSheet != nil }.count, "asking", Approvals.shared.waiting.count); fflush(stdout)
            case "problem": Library.shared?.problem = "A test message."
            case "restore": Tiler.restore()
            case "windows": for x in Tiler.windows { print("window", x.title, x.frame) }; fflush(stdout)
            case "hover": if let window { mouse(.mouseMoved, n[0], n[1], window) }
            case "click", "double":
                guard let window else { break }
                mouse(.mouseMoved, n[0], n[1], window)
                for k in 1...(w[0] == "double" ? 2 : 1) { mouse(.leftMouseDown, n[0], n[1], window, k); try? await Task.sleep(for: .milliseconds(40)); mouse(.leftMouseUp, n[0], n[1], window, k) }
            case "drag":
                guard let window else { break }
                mouse(.mouseMoved, n[0], n[1], window); mouse(.leftMouseDown, n[0], n[1], window); try? await Task.sleep(for: .milliseconds(60))
                for s in 1...14 { let t = Double(s) / 14; mouse(.leftMouseDragged, n[0] + (n[2] - n[0]) * t, n[1] + (n[3] - n[1]) * t, window); try? await Task.sleep(for: .milliseconds(16)) }
                if w.count > 5 { try? await Task.sleep(for: .milliseconds(150)); await shoot(w[5]) }
                mouse(.leftMouseUp, n[2], n[3], window)
            case "scroll":
                guard let window, let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(n[3]), wheel2: Int32(n[2]), wheel3: 0) else { break }
                let p = window.convertPoint(toScreen: NSPoint(x: n[0], y: window.frame.height - n[1])); e.location = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
                if let made = NSEvent(cgEvent: e) { window.sendEvent(made) }
            case "type": for c in line.drop { $0 == " " }.dropFirst(5) { key(String(c), window) }
            case "key": key(w[1] == "return" ? "\r" : w[1] == "escape" ? "\u{1b}" : w[1], window, w.contains("cmd") ? .command : [])
            case "upload":
                let f = URL.temporaryDirectory.appending(path: "easel upload test.pdf"); try? School.pdf(1).write(to: f)
                do { print("uploaded as", try await CanvasClient.shared.upload(f, to: "/api/v1/courses/1/assignments/11/submissions/self/files")) } catch { print("upload failed", error) }; fflush(stdout)
            case "pop": target = NSApp.windows.first { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }; if target == nil { print("no popover") }
            case "press":
                // Presses a named button in the sheet on top of the window.
                func find(_ v: NSView) -> NSButton? { if let b = v as? NSButton, b.title == w.dropFirst().joined(separator: " ") { return b }; return v.subviews.lazy.compactMap(find).first }
                if let b = (window?.attachedSheet ?? NSApp.modalWindow)?.contentView.flatMap(find) { b.performClick(nil) } else { print("no button", line) }; fflush(stdout)
            case "focus": print("focus", window?.firstResponder.map { String(describing: type(of: $0)) } ?? "none", "key", window?.isKeyWindow ?? false, "hit", n.count > 1 ? window?.contentView?.superview.flatMap { r in r.hitTest(NSPoint(x: n[0], y: window!.frame.height - n[1])).map { String(describing: type(of: $0)) } } ?? "none" : ""); fflush(stdout)
            case "tree":
                func dump(_ v: NSView, _ d: Int) { if d < 7 { print(String(repeating: "  ", count: d), type(of: v), v.frame, v.isHidden ? "hidden" : "", v.alphaValue); v.subviews.forEach { dump($0, d + 1) } } }
                if let v = window?.contentView?.superview { print("win", window!.frame, window!.contentLayoutRect); dump(v, 0) }; fflush(stdout)
            case "shot": await shoot(w[1])
            case "quit": Library.shared?.desk.saveNow(); exit(0)
            default: print("unknown step", line)
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }
    private static func mouse(_ type: NSEvent.EventType, _ x: Double, _ y: Double, _ window: NSWindow, _ clicks: Int = 1) {
        guard let e = NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: window.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1) else { return }
        NSApp.postEvent(e, atStart: false)
    }
    private static func key(_ text: String, _ window: NSWindow?, _ flags: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window?.windowNumber ?? 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: text == "\r" ? 36 : text == "\u{1b}" ? 53 : 0) { NSApp.sendEvent(e) } }
    }
    /// Draws each window from its own views, so this works behind a locked screen too.
    private static func shoot(_ name: String) async {
        guard let folder = ProcessInfo.processInfo.environment["EASEL_SHOTS"] else { return }
        let sharp = ProcessInfo.processInfo.environment["EASEL_SHARP"] != nil
        for (i, window) in NSApp.windows.filter({ $0.isVisible && $0.frame.width > 120 && $0.frame.height > 40 }).sorted(by: { $0.windowNumber < $1.windowNumber }).enumerated() {
            guard let root = window.contentView?.superview ?? window.contentView, let rep = sharp ? NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(root.bounds.width * 2), pixelsHigh: Int(root.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) : root.bitmapImageRepForCachingDisplay(in: root.bounds) else { continue }
            rep.size = root.bounds.size
            root.cacheDisplay(in: root.bounds, to: rep)
            func webs(_ v: NSView) -> [WKWebView] { (v as? WKWebView).map { [$0] } ?? v.subviews.flatMap(webs) }
            for web in webs(root) where web.bounds.width > 1 && web.shown.height > 1 {
                // Leave out pages that something else is covering.
                let mid = web.convert(NSPoint(x: web.shown.midX, y: web.shown.midY), to: root.superview)
                if let hit = root.hitTest(mid), hit !== web, !hit.isDescendant(of: web), !web.isDescendant(of: hit) { continue }
                let setup = WKSnapshotConfiguration(); setup.rect = web.shown; if sharp { setup.snapshotWidth = NSNumber(value: web.shown.width * 2) }
                guard let image = try? await web.takeSnapshot(configuration: setup) else { continue }
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                var at = web.convert(web.shown, to: root); if root.isFlipped { at.origin.y = root.bounds.height - at.maxY }
                image.draw(in: at); NSGraphicsContext.restoreGraphicsState()
            }
            func papers(_ v: NSView) -> [PDFView] { (v as? PDFView).map { [$0] } ?? v.subviews.flatMap(papers) }
            for paper in papers(root) where paper.shown.width > 1 {
                let mid = paper.convert(NSPoint(x: paper.shown.midX, y: paper.shown.midY), to: root.superview)
                if let hit = root.hitTest(mid), hit !== paper, !hit.isDescendant(of: paper), !paper.isDescendant(of: hit) { continue }
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                func flip(_ r: NSRect) -> NSRect { var r = r; if root.isFlipped { r.origin.y = root.bounds.height - r.maxY }; return r }
                flip(paper.convert(paper.shown, to: root)).clip()
                for page in paper.visiblePages {
                    let at = flip(paper.convert(paper.convert(page.bounds(for: .cropBox), from: page), to: root))
                    page.thumbnail(of: .init(width: at.width * 2, height: at.height * 2), for: .cropBox).draw(in: at)
                }
                NSGraphicsContext.restoreGraphicsState()
            }
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: "\(name)\(i == 0 ? "" : "-\(i)").png"))
        }
    }
}
private extension NSView { var shown: NSRect { visibleRect.intersection(bounds) } }
#endif
