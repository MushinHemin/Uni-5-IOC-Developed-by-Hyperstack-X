import AppKit
import Testing
@testable import UniNativeEditor

struct EditorConvergenceTests {
    @Test @MainActor
    func testEditorAlignmentAndInlineClearPreserveWebMarkupContract() throws {
        let formatting = UniEditorFormatting()
        let editor = NSTextView(usingTextLayoutManager: true)
        editor.isRichText = true
        formatting.editor = editor
        let original = try #require(UniEditorMarkup.native(
            "<p><strong><em>对照段落</em></strong> <a href=\"https://example.org/\"><u>链接</u></a></p><p>第二段</p>"
        ))
        let storage = try #require(editor.textStorage)
        storage.setAttributedString(original)
        let firstLine = (editor.string as NSString).lineRange(for: .init(location: 0, length: 0))
        let selection = NSRange(location: 0, length: firstLine.length - 1)
        for alignment: NSTextAlignment in [.center, .right, .left] {
            editor.setSelectedRange(selection)
            formatting.setAlignment(alignment)
            #expect(editor.selectedRange() == selection)
            #expect((storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment == alignment)
            #expect((storage.attribute(.paragraphStyle, at: firstLine.length, effectiveRange: nil) as? NSParagraphStyle)?.alignment != .right)
            #expect(UniEditorMarkup.encode(storage) == UniEditorMarkup.encode(original))
        }
        editor.setSelectedRange(selection)
        formatting.clearInlineFormatting()
        #expect(editor.selectedRange() == selection)
        #expect(editor.string == original.string)
        #expect(UniEditorMarkup.encode(storage) == "<p>对照段落 <a href=\"https://example.org/\">链接</a></p><p>第二段</p>")
    }
}
