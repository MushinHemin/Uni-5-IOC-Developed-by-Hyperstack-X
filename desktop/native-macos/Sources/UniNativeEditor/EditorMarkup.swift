import AppKit

extension NSAttributedString.Key {
    static let uniBlock = Self("UniEditorBlock")
    static let uniImage = Self("UniEditorImage")
    static let uniCode = Self("UniEditorInlineCode")
}

public enum UniEditorMarkup {
    public enum Block: String, CaseIterable, Identifiable {
        case paragraph = "p", heading = "h2", subheading = "h3", quote = "blockquote", code = "pre"
        case bullet = "ul", ordered = "ol"

        public var id: Self { self }

        public var label: String {
            switch self {
            case .paragraph: "正文"
            case .heading: "一级标题"
            case .subheading: "二级标题"
            case .quote: "引用"
            case .code: "代码块"
            case .bullet: "项目列表"
            case .ordered: "编号列表"
            }
        }

        var isList: Bool { self == .bullet || self == .ordered }

        var attributes: [NSAttributedString.Key: Any] {
            let font: NSFont
            switch self {
            case .heading: font = .systemFont(ofSize: 22, weight: .semibold)
            case .subheading: font = .systemFont(ofSize: 18, weight: .semibold)
            case .code: font = .monospacedSystemFont(ofSize: 15, weight: .regular)
            default: font = .systemFont(ofSize: 16)
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = self == .paragraph ? 2 : 5
            if isList || self == .quote {
                paragraph.firstLineHeadIndent = 16
                paragraph.headIndent = 16
            }
            return [.uniBlock: rawValue, .paragraphStyle: paragraph, .font: font]
        }
    }

    public static func safeLink(_ value: String) -> URL? {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 2048,
              clean.unicodeScalars.allSatisfy({ !CharacterSet.whitespacesAndNewlines.contains($0) &&
                                              !CharacterSet.controlCharacters.contains($0) }), !clean.contains("\\"),
              let parts = URLComponents(string: clean),
              let scheme = parts.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }

    public static func isImagePath(_ value: String) -> Bool {
        value.range(of: #"^/uploads/post-images/[a-zA-Z0-9_.-]+\.(jpg|jpeg|png|webp|gif)$"#,
                    options: .regularExpression) != nil
    }

    public static func encode(_ attributed: NSAttributedString) -> String {
        let text = attributed.string as NSString
        var html = ""
        var activeList: Block?
        var position = 0
        while position < text.length {
            let paragraph = text.paragraphRange(for: NSRange(location: position, length: 0))
            let block = (attributed.attribute(.uniBlock, at: position, effectiveRange: nil) as? String)
                .flatMap(Block.init(rawValue:)) ?? .paragraph
            let nextList = block.isList ? block : nil
            if activeList != nextList {
                if let activeList { html += "</" + activeList.rawValue + ">" }
                if let nextList { html += "<" + nextList.rawValue + ">" }
                activeList = nextList
            }
            var range = paragraph
            while range.length > 0, [10, 13, 8232, 8233].contains(text.character(at: NSMaxRange(range) - 1)) {
                range.length -= 1
            }
            let tag = block.isList ? "li" : block.rawValue
            html += "<" + tag + ">"
            attributed.enumerateAttributes(in: range) { attributes, span, _ in
                if let path = attributes[.uniImage] as? String, isImagePath(path) {
                    html += "<img src=\"" + escape(path) + "\" alt=\"图片\">"
                    return
                }
                var value = escape(text.substring(with: span))
                if let font = attributes[.font] as? NSFont {
                    let traits = NSFontManager.shared.traits(of: font)
                    if traits.contains(.boldFontMask) && block != .heading && block != .subheading {
                        value = wrap("strong", value)
                    }
                    if traits.contains(.italicFontMask) { value = wrap("em", value) }
                }
                if attributes[.uniCode] != nil { value = wrap("code", value) }
                if (attributes[.underlineStyle] as? Int ?? 0) > 0 { value = wrap("u", value) }
                if (attributes[.strikethroughStyle] as? Int ?? 0) > 0 { value = wrap("s", value) }
                if let link = attributes[.link] as? URL, let allowed = safeLink(link.absoluteString) {
                    value = "<a href=\"" + escape(allowed.absoluteString) + "\">" + value + "</a>"
                }
                html += value
            }
            if range.length == 0 { html += "<br>" }
            html += "</" + tag + ">"
            position = NSMaxRange(paragraph)
        }
        if let activeList { html += "</" + activeList.rawValue + ">" }
        if text.length > 0, text.character(at: text.length - 1) == 10 { html += "<p></p>" }
        return html
    }

    public static func native(_ html: String) -> NSAttributedString? {
        guard !html.isEmpty, html.utf8.count <= 65_536, !html.contains("<!") else { return nil }
        let xml = html.replacingOccurrences(of: "&nbsp;", with: "&#160;")
            .replacingOccurrences(of: #"<(br|img)(\b[^<>]*?)(?<!/)>"#, with: "<$1$2/>", options: .regularExpression)
        let parser = XMLParser(data: Data(("<body>" + xml + "</body>").utf8))
        parser.shouldResolveExternalEntities = false
        let reader = Reader()
        parser.delegate = reader
        guard parser.parse(), reader.result.length > 0 else { return nil }
        if reader.result.string.hasSuffix("\n") {
            reader.result.deleteCharacters(in: NSRange(location: reader.result.length - 1, length: 1))
        }
        return NSAttributedString(attributedString: reader.result)
    }

    public static func imagePaths(in document: NSAttributedString) -> [String] {
        var paths: [String] = []
        document.enumerateAttribute(.uniImage, in: NSRange(location: 0, length: document.length)) { value, _, _ in
            if let path = value as? String, isImagePath(path), !paths.contains(path) { paths.append(path) }
        }
        return paths
    }

    public static func importMarkdown(_ markdown: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "")
        var code = false
        for original in markdown.prefix(3_000).components(separatedBy: .newlines) {
            var line = original
            if line.hasPrefix("```") {
                code.toggle()
                continue
            }
            var block: Block = code ? .code : .paragraph
            if !code {
                let prefixes: [(String, Block)] = [("### ", .subheading), ("## ", .subheading), ("# ", .heading),
                                                    ("> ", .quote), ("- ", .bullet), ("* ", .bullet)]
                if let (prefix, chosen) = prefixes.first(where: { line.hasPrefix($0.0) }) {
                    block = chosen
                    line.removeFirst(prefix.count)
                } else if let numbered = line.range(of: #"^\d+\. "#, options: .regularExpression) {
                    block = .ordered
                    line.removeSubrange(numbered)
                }
            }
            let attrs = block.attributes
            if result.length > 0 { result.append(NSAttributedString(string: "\n")) }
            guard !code, let inline = try? AttributedString(markdown: line,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
                result.append(NSAttributedString(string: line, attributes: attrs))
                continue
            }
            for run in inline.runs {
                var attributes = attrs
                let intent = run.inlinePresentationIntent ?? []
                var font = (attributes[.font] as? NSFont) ?? .systemFont(ofSize: 16)
                if intent.contains(.code) {
                    font = .monospacedSystemFont(ofSize: 15, weight: .regular)
                    attributes[.uniCode] = true
                }
                let manager = NSFontManager.shared
                if intent.contains(.stronglyEmphasized) { font = manager.convert(font, toHaveTrait: .boldFontMask) }
                if intent.contains(.emphasized) { font = manager.convert(font, toHaveTrait: .italicFontMask) }
                attributes[.font] = font
                if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = 1 }
                if let url = run.link, let link = safeLink(url.absoluteString) { attributes[.link] = link }
                let text = String(inline[run.range].characters)
                result.append(NSAttributedString(string: text, attributes: attributes))
            }
        }
        return result
    }

    private static func wrap(_ tag: String, _ value: String) -> String { "<" + tag + ">" + value + "</" + tag + ">" }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private final class Reader: NSObject, XMLParserDelegate {
        let result = NSMutableAttributedString(string: "")
        private var stack: [(tag: String, link: URL?)] = []
        private let allowed = Set(["body", "p", "br", "strong", "b", "em", "i", "u", "s",
                                   "h2", "h3", "ul", "ol", "li", "blockquote", "code", "pre", "a", "img"])

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String]) {
            guard allowed.contains(elementName), stack.count < 40 else { parser.abortParsing(); return }
            stack.append((elementName, attributes["href"].flatMap(UniEditorMarkup.safeLink)))
            let style = attributesForStack()
            if elementName == "br" { result.append(NSAttributedString(string: "\n", attributes: style)) }
            if elementName == "img", let path = attributes["src"], UniEditorMarkup.isImagePath(path) {
                var imageStyle = style
                imageStyle[.uniImage] = path
                result.append(NSAttributedString(string: "［图片］", attributes: imageStyle))
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            let boundary = ["p", "li", "h2", "h3", "blockquote", "pre"].contains(elementName)
            if boundary, !result.string.hasSuffix("\n") || elementName == "p" {
                result.append(NSAttributedString(string: "\n", attributes: attributesForStack()))
            }
            if stack.last?.tag == elementName { stack.removeLast() }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            result.append(NSAttributedString(string: string, attributes: attributesForStack()))
        }

        private func attributesForStack() -> [NSAttributedString.Key: Any] {
            let tags = stack.map(\.tag)
            let block = tags.reversed().compactMap(Block.init(rawValue:)).first ?? .paragraph
            var style = block.attributes
            var font = style[.font] as? NSFont ?? .systemFont(ofSize: 16)
            if tags.contains("code"), block != .code {
                style[.uniCode] = true
                font = .monospacedSystemFont(ofSize: 15, weight: .regular)
            }
            let manager = NSFontManager.shared
            if tags.contains("strong") || tags.contains("b") { font = manager.convert(font, toHaveTrait: .boldFontMask) }
            if tags.contains("em") || tags.contains("i") { font = manager.convert(font, toHaveTrait: .italicFontMask) }
            style[.font] = font
            if tags.contains("u") { style[.underlineStyle] = 1 }
            if tags.contains("s") { style[.strikethroughStyle] = 1 }
            if let link = stack.reversed().compactMap(\.link).first { style[.link] = link }
            return style
        }
    }
}
