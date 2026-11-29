import AppKit
import SwiftUI

@MainActor
public final class UniEditorFormatting: ObservableObject {
    public enum Format: String, CaseIterable, Identifiable {
        case bold = "粗体", italic = "斜体", underline = "下划线", strike = "删除线"
        public var id: Self { self }
        public var label: String {
            switch self {
            case .bold: "B"
            case .italic: "I"
            case .underline: "U"
            case .strike: "S"
            }
        }
    }

    weak var editor: NSTextView?

    public init() {}

    public func toggle(_ format: Format) {
        guard let editor, let storage = editor.textStorage else { return }
        editor.window?.makeFirstResponder(editor)
        let selection = editor.selectedRange()
        if selection.length == 0 {
            editor.typingAttributes = apply(format, to: editor.typingAttributes)
            return
        }
        guard NSMaxRange(selection) <= storage.length else { return }
        edit(selection) { _, attributes in attributes = self.apply(format, to: attributes) }
    }

    public func setBlock(_ block: UniEditorMarkup.Block) {
        guard let editor, let storage = editor.textStorage else { return }
        let paragraph = (storage.string as NSString).paragraphRange(for: editor.selectedRange())
        guard paragraph.length > 0 else {
            editor.typingAttributes.merge(block.attributes) { _, latest in latest }
            return
        }
        edit(paragraph) { _, attributes in
            attributes.merge(block.attributes) { _, latest in latest }
        }
    }

    public func setAlignment(_ alignment: NSTextAlignment) {
        guard let editor, let storage = editor.textStorage else { return }
        editor.window?.makeFirstResponder(editor)
        let selection = editor.selectedRange()
        let paragraph = (storage.string as NSString).paragraphRange(for: selection)
        if paragraph.length > 0 {
            edit(paragraph) { _, attributes in
                attributes = self.aligned(attributes, to: alignment)
            }
        }
        editor.typingAttributes = aligned(editor.typingAttributes, to: alignment)
    }

    public func clearInlineFormatting() {
        guard let editor else { return }
        editor.window?.makeFirstResponder(editor)
        let selection = editor.selectedRange()
        guard selection.length > 0 else { return }
        edit(selection) { _, attributes in
            let block = (attributes[.uniBlock] as? String)
                .flatMap(UniEditorMarkup.Block.init(rawValue:)) ?? .paragraph
            attributes[.font] = block.attributes[.font]
            attributes[.underlineStyle] = nil
            attributes[.strikethroughStyle] = nil
            attributes[.uniCode] = nil
        }
    }

    private func aligned(_ attributes: [NSAttributedString.Key: Any],
                         to alignment: NSTextAlignment) -> [NSAttributedString.Key: Any] {
        let current = attributes[.paragraphStyle] as? NSParagraphStyle
        let paragraph = current?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        paragraph.alignment = alignment
        var adjusted = attributes
        adjusted[.paragraphStyle] = paragraph
        return adjusted
    }

    public func setLink(_ value: String) -> Bool {
        guard let url = UniEditorMarkup.safeLink(value), let editor, editor.selectedRange().length > 0 else { return false }
        edit(editor.selectedRange()) { _, attributes in attributes[.link] = url }
        return true
    }

    public func insertImage(path: String) {
        guard let editor, UniEditorMarkup.isImagePath(path) else { return }
        let fragment = NSAttributedString(string: "［图片］", attributes: [.uniImage: path, .font: NSFont.systemFont(ofSize: 16)])
        editor.insertText(fragment, replacementRange: editor.selectedRange())
    }

    public func insertMarkdown(_ markdown: String) {
        guard let editor else { return }
        editor.insertText(UniEditorMarkup.importMarkdown(markdown), replacementRange: editor.selectedRange())
    }

    public func undo() { editor?.undoManager?.undo() }
    public func redo() { editor?.undoManager?.redo() }

    private func edit(_ range: NSRange, _ update: (NSRange, inout [NSAttributedString.Key: Any]) -> Void) {
        guard let editor, let storage = editor.textStorage,
              NSMaxRange(range) <= storage.length else { return }
        let updated = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        let original = NSAttributedString(attributedString: updated)
        original.enumerateAttributes(in: NSRange(location: 0, length: original.length)) { attributes, span, _ in
            var attributes = attributes
            update(span, &attributes)
            updated.setAttributes(attributes, range: span)
        }
        applyEdit(range, replacement: updated)
    }

    private func applyEdit(_ range: NSRange, replacement: NSAttributedString) {
        guard let editor, let storage = editor.textStorage, NSMaxRange(range) <= storage.length,
              editor.shouldChangeText(in: range, replacementString: nil) else { return }
        let previous = storage.attributedSubstring(from: range)
        let selections = editor.selectedRanges
        editor.undoManager?.registerUndo(withTarget: self) { owner in
            owner.applyEdit(range, replacement: previous)
        }
        storage.replaceCharacters(in: range, with: replacement)
        editor.didChangeText()
        editor.selectedRanges = selections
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

public struct UniRichEditor: NSViewRepresentable {
    @ObservedObject var formatting: UniEditorFormatting
    @Binding var plain: String
    @Binding var html: String

    public init(formatting: UniEditorFormatting, plain: Binding<String>, html: Binding<String>) {
        self.formatting = formatting
        self._plain = plain
        self._html = html
    }

    public func makeCoordinator() -> Coordinator { Coordinator(self) }

    public func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let editor = PlainPasteRichEditor(usingTextLayoutManager: true)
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

    public func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = view.documentView as? NSTextView, !editor.hasMarkedText(),
              editor.string != plain || context.coordinator.installedHTML != html else { return }
        context.coordinator.installedHTML = html
        let restored: NSAttributedString
        if let parsed = UniEditorMarkup.native(html), parsed.string == plain || parsed.string == plain + "\n" {
            restored = parsed.attributedSubstring(from: NSRange(location: 0, length: plain.utf16.count))
        } else {
            restored = NSAttributedString(string: plain, attributes: [.font: NSFont.systemFont(ofSize: 16)])
        }
        editor.textStorage?.setAttributedString(restored)
    }

    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: UniRichEditor
        var installedHTML: String?
        init(_ parent: UniRichEditor) { self.parent = parent }
        public func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.plain = editor.string
            installedHTML = UniEditorMarkup.encode(editor.attributedString())
            parent.html = installedHTML ?? ""
        }
    }
}

private final class PlainPasteRichEditor: NSTextView {
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
}
