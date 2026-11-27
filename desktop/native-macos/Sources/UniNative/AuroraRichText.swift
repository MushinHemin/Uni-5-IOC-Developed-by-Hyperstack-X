import AppKit
import SwiftUI

@MainActor
final class AuroraFormatting: ObservableObject {
    enum Format: String, CaseIterable, Identifiable {
        case bold = "粗体", italic = "斜体", underline = "下划线", strike = "删除线"
        var id: Self { self }
        var label: String {
            switch self {
            case .bold: "B"
            case .italic: "I"
            case .underline: "U"
            case .strike: "S"
            }
        }
    }

    weak var editor: NSTextView?

    func toggle(_ format: Format) {
        guard let editor, let storage = editor.textStorage else { return }
        editor.window?.makeFirstResponder(editor)
        let selection = editor.selectedRange()
        if selection.length == 0 {
            editor.typingAttributes = apply(format, to: editor.typingAttributes)
            return
        }
        guard NSMaxRange(selection) <= storage.length, editor.shouldChangeText(in: selection, replacementString: nil) else { return }
        let original = storage.attributedSubstring(from: selection)
        storage.beginEditing()
        original.enumerateAttributes(in: NSRange(location: 0, length: original.length)) { existing, range, _ in
            storage.setAttributes(self.apply(format, to: existing),
                                  range: NSRange(location: selection.location + range.location, length: range.length))
        }
        storage.endEditing()
        editor.didChangeText()
    }

    private func apply(_ format: Format, to current: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var adjusted = current
        switch format {
        case .bold, .italic:
            let font = current[.font] as? NSFont ?? .systemFont(ofSize: 16)
            let trait: NSFontTraitMask = format == .bold ? .boldFontMask : .italicFontMask
            let manager = NSFontManager.shared
            adjusted[.font] = manager.traits(of: font).contains(trait) ?
                manager.convert(font, toNotHaveTrait: trait) : manager.convert(font, toHaveTrait: trait)
        case .underline, .strike:
            let key: NSAttributedString.Key = format == .underline ? .underlineStyle : .strikethroughStyle
            adjusted[key] = (current[key] as? Int ?? 0) == 0 ? NSUnderlineStyle.single.rawValue : 0
        }
        return adjusted
    }
}

struct AuroraRichEditor: NSViewRepresentable {
    @ObservedObject var formatting: AuroraFormatting
    @Binding var plain: String
    @Binding var html: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let editor = PlainPasteRichEditor(frame: .zero)
        editor.isRichText = true
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainerInset = NSSize(width: 4, height: 8)
        editor.delegate = context.coordinator
        editor.font = .systemFont(ofSize: 16)
        editor.setAccessibilityLabel("帖子正文")
        scroll.documentView = editor
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        formatting.editor = editor
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = view.documentView as? NSTextView, editor.string != plain,
              !editor.hasMarkedText() else { return }
        let restored: NSAttributedString
        if let parsed = AuroraRichHTML.native(html), parsed.string == plain || parsed.string == plain + "\n" {
            restored = parsed.attributedSubstring(from: NSRange(location: 0, length: plain.utf16.count))
        } else {
            restored = NSAttributedString(string: plain, attributes: [.font: NSFont.systemFont(ofSize: 16)])
        }
        editor.textStorage?.setAttributedString(restored)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: AuroraRichEditor
        init(_ parent: AuroraRichEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.plain = editor.string
            parent.html = AuroraRichHTML.encode(editor.attributedString())
        }
    }
}

private final class PlainPasteRichEditor: NSTextView {
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
}

@MainActor
enum AuroraRichHTML {
    static func encode(_ attributed: NSAttributedString) -> String {
        guard attributed.length > 0 else { return "" }
        var body = ""
        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length)) { attributes, range, _ in
            let substring = (attributed.string as NSString).substring(with: range)
            var fragment = substring.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\n", with: "<br>")
            if let font = attributes[.font] as? NSFont {
                let traits = NSFontManager.shared.traits(of: font)
                if traits.contains(.boldFontMask) { fragment = "<strong>" + fragment + "</strong>" }
                if traits.contains(.italicFontMask) { fragment = "<em>" + fragment + "</em>" }
            }
            if (attributes[.underlineStyle] as? Int ?? 0) > 0 { fragment = "<u>" + fragment + "</u>" }
            if (attributes[.strikethroughStyle] as? Int ?? 0) > 0 { fragment = "<s>" + fragment + "</s>" }
            body += fragment
        }
        return "<p>" + body + "</p>"
    }

    static func native(_ html: String) -> NSAttributedString? {
        guard !html.isEmpty, html.utf8.count < 65_536 else { return nil }
        let plainXML = html.replacingOccurrences(of: "&nbsp;", with: "&#160;")
            .replacingOccurrences(of: "<br>", with: "<br/>")
            .replacingOccurrences(of: #"<img\b[^>]*>"#, with: "", options: .regularExpression)
        let parser = XMLParser(data: Data(("<body>" + plainXML + "</body>").utf8))
        parser.shouldResolveExternalEntities = false
        let delegate = AuroraTextParser()
        parser.delegate = delegate
        return parser.parse() && delegate.result.length > 0 ? delegate.result : nil
    }
}

private final class AuroraTextParser: NSObject, XMLParserDelegate {
    var result = NSMutableAttributedString(string: "")
    private var stack: [String] = []

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        stack.append(elementName)
        if elementName == "br" { result.append(NSAttributedString(string: "\n")) }
        if elementName == "li" { result.append(NSAttributedString(string: "• ")) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if stack.last == elementName { stack.removeLast() }
        if ["p", "li", "h2", "h3", "blockquote", "pre"].contains(elementName),
           result.length > 0 && !result.string.hasSuffix("\n") {
            result.append(NSAttributedString(string: "\n"))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        let manager = NSFontManager.shared
        let heading = stack.contains("h2") || stack.contains("h3")
        var font = stack.contains("code") || stack.contains("pre") ?
            NSFont.monospacedSystemFont(ofSize: 16, weight: .regular) : NSFont.systemFont(ofSize: heading ? 19 : 16)
        if heading || stack.contains("strong") || stack.contains("b") { font = manager.convert(font, toHaveTrait: .boldFontMask) }
        if stack.contains("em") || stack.contains("i") { font = manager.convert(font, toHaveTrait: .italicFontMask) }
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if stack.contains("u") { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if stack.contains("s") { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        result.append(NSAttributedString(string: string, attributes: attributes))
    }
}
