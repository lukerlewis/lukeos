import AppKit
import SwiftUI

/// A Markdown text editor that formats as you type: headings grow, bold goes medium, ticked items
/// strike through, and the marks themselves fade back. The text itself is never rewritten.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var inset = NSSize(width: 0, height: 12)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.textStorage?.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = true
        view.isContinuousSpellCheckingEnabled = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.textContainerInset = inset
        view.textContainer?.lineFragmentPadding = 0
        view.font = MarkdownStyle.base
        view.textColor = MarkdownStyle.text
        view.insertionPointColor = MarkdownStyle.ink
        view.typingAttributes = MarkdownStyle.baseAttributes
        view.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        let selected = view.selectedRanges
        view.string = text
        view.selectedRanges = selected.filter { NSMaxRange($0.rangeValue) <= (text as NSString).length }
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        var parent: MarkdownEditor
        init(_ parent: MarkdownEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }

        func textStorage(_ storage: NSTextStorage, didProcessEditing edited: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
            guard edited.contains(.editedCharacters) else { return }
            MarkdownStyle.apply(to: storage)
        }

        /// Return on a list line starts the next item; on an empty item it ends the list.
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let ns = view.string as NSString
            let caret = view.selectedRange().location
            let lineRange = ns.lineRange(for: NSRange(location: caret, length: 0))
            let line = ns.substring(with: NSRange(location: lineRange.location, length: caret - lineRange.location))
            guard let m = try? NSRegularExpression(pattern: #"^(\s*)([-*+] \[[ xX]\] |[-*+] |(\d+)([.)]) )(.*)$"#)
                .firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) else { return false }
            let l = line as NSString
            let indent = l.substring(with: m.range(at: 1))
            var marker = l.substring(with: m.range(at: 2))
            let rest = l.substring(with: m.range(at: 5))
            if rest.trimmingCharacters(in: .whitespaces).isEmpty {
                // An empty item: Return clears it.
                view.insertText("", replacementRange: NSRange(location: lineRange.location, length: caret - lineRange.location))
                return true
            }
            if m.range(at: 3).location != NSNotFound, let n = Int(l.substring(with: m.range(at: 3))) {
                marker = "\(n + 1)\(l.substring(with: m.range(at: 4))) "
            } else if marker.contains("[") {
                marker = String(marker.prefix(2)) + "[ ] "
            }
            view.insertText("\n\(indent)\(marker)", replacementRange: view.selectedRange())
            return true
        }
    }
}

/// How Markdown looks while it's being typed.
enum MarkdownStyle {
    static let size: CGFloat = 15
    static var base: NSFont { .geist(size) }
    static let text = NSColor.dynamic(0x262626, 0xE8E8E8)
    static let ink = NSColor.dynamic(0x121212, 0xF5F5F5)
    static let faded = NSColor.dynamic(0xA4A4A4, 0x5D5D5D)
    static let muted = NSColor.dynamic(0x636363, 0xA4A4A4)
    static let codeBack = NSColor.dynamic(0xF2F2F2, 0x222222)

    static var paragraph: NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 5
        p.paragraphSpacing = 4
        return p
    }

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: base, .foregroundColor: text, .paragraphStyle: paragraph]
    }

    private static func rx(_ p: String, _ o: NSRegularExpression.Options = []) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: o) }
    private static let heading = rx(#"^(#{1,6})\s+(.*)$"#, [.anchorsMatchLines])
    private static let check = rx(#"^(\s*[-*+] \[([ xX])\] )(.*)$"#, [.anchorsMatchLines])
    private static let bullet = rx(#"^(\s*(?:[-*+]|\d+[.)]) )"#, [.anchorsMatchLines])
    private static let quote = rx(#"^(>\s?)(.*)$"#, [.anchorsMatchLines])
    private static let fence = rx(#"^```.*$\n(?:.*\n)*?^```\s*$"#, [.anchorsMatchLines])
    private static let bold = rx(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let italic = rx(#"(?<![\*\w])(\*|_)(?=\S)([^\*_\n]+?)(?<=\S)\1(?![\*\w])"#)
    private static let strike = rx(#"(~~)(?=\S)(.+?)(?<=\S)~~"#)
    private static let code = rx(#"(`)([^`\n]+)(`)"#)
    private static let link = rx(#"(!?\[)([^\]\n]*)(\]\([^)\n]*\))"#)

    static func apply(to storage: NSTextStorage) {
        let ns = storage.string as NSString
        let all = NSRange(location: 0, length: ns.length)
        storage.setAttributes(baseAttributes, range: all)

        heading.enumerateMatches(in: storage.string, range: all) { m, _, _ in
            guard let m else { return }
            let level = m.range(at: 1).length
            let s: CGFloat = level == 1 ? 24 : level == 2 ? 19 : 16
            storage.addAttributes([.font: NSFont.geist(s, medium: true), .foregroundColor: ink, .kern: s > 16 ? -0.04 * s : 0], range: m.range)
            storage.addAttribute(.foregroundColor, value: faded, range: m.range(at: 1))
        }
        check.enumerateMatches(in: storage.string, range: all) { m, _, _ in
            guard let m else { return }
            storage.addAttribute(.foregroundColor, value: faded, range: m.range(at: 1))
            if ns.substring(with: m.range(at: 2)) != " " {
                storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: muted, .strikethroughColor: muted], range: m.range(at: 3))
            }
        }
        bullet.enumerateMatches(in: storage.string, range: all) { m, _, _ in
            guard let m else { return }
            storage.addAttribute(.foregroundColor, value: faded, range: m.range(at: 1))
        }
        quote.enumerateMatches(in: storage.string, range: all) { m, _, _ in
            guard let m else { return }
            storage.addAttribute(.foregroundColor, value: muted, range: m.range)
            storage.addAttribute(.foregroundColor, value: faded, range: m.range(at: 1))
        }
        for (re, attrs) in [
            (bold, [NSAttributedString.Key.font: NSFont.geist(size, medium: true), .foregroundColor: ink] as [NSAttributedString.Key: Any]),
            (italic, [.obliqueness: 0.18]),
            (strike, [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: muted]),
        ] {
            re.enumerateMatches(in: storage.string, range: all) { m, _, _ in
                guard let m else { return }
                storage.addAttributes(attrs, range: m.range(at: 2))
                let mark = m.range(at: 1).length
                storage.addAttribute(.foregroundColor, value: faded, range: NSRange(location: m.range.location, length: mark))
                storage.addAttribute(.foregroundColor, value: faded, range: NSRange(location: NSMaxRange(m.range) - mark, length: mark))
            }
        }
        code.enumerateMatches(in: storage.string, range: all) { m, _, _ in
            guard let m else { return }
            storage.addAttributes([.font: NSFont.geistMono(size - 1.5), .backgroundColor: codeBack], range: m.range)
            storage.addAttribute(.foregroundColor, value: faded, range: m.range(at: 1))
            storage.addAttribute(.foregroundColor, value: faded, range: m.range(at: 3))
        }
        link.enumerateMatches(in: storage.string, range: all) { m, _, _ in
            guard let m else { return }
            storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: m.range(at: 2))
            storage.addAttribute(.foregroundColor, value: faded, range: m.range(at: 1))
            storage.addAttribute(.foregroundColor, value: faded, range: m.range(at: 3))
        }
        fence.enumerateMatches(in: storage.string, range: all) { m, _, _ in
            guard let m else { return }
            storage.addAttributes([.font: NSFont.geistMono(size - 1.5), .foregroundColor: text, .backgroundColor: codeBack], range: m.range)
        }
    }
}
