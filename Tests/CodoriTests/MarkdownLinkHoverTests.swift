import XCTest
import AppKit
import SwiftUI
@testable import Codori

final class MarkdownLinkHoverTests: XCTestCase {
    @MainActor func testPreciseLinkHitTestingAndUnderline() throws {
        let source = try AttributedString(markdown: "普通文本 [点击文件](/tmp/demo.mp4) 后续文字 [网站](https://example.com)")
        let rendered = MarkdownLinkText.render(source, fontSize: 14, bold: false)
        let view = MarkdownLinkTextView()
        view.textStorage?.setAttributedString(rendered)
        let size = view.measure(maxWidth: 480)
        view.setFrameSize(size)
        let regions = view.linkRegions()
        XCTAssertEqual(regions.count, 2)
        let local = try XCTUnwrap(regions.first)
        let remote = try XCTUnwrap(regions.last)
        XCTAssertNotEqual(local.0, remote.0)
        XCTAssertEqual(view.linkRange(at: NSPoint(x: local.1.midX, y: local.1.midY)), local.0)
        XCTAssertEqual(view.linkRange(at: NSPoint(x: remote.1.midX, y: remote.1.midY)), remote.0)
        XCTAssertNil(view.linkRange(at: NSPoint(x: 1, y: local.1.midY)))
        XCTAssertNil(rendered.attribute(.underlineStyle, at: local.0.location, effectiveRange: nil))
        view.updateHoveredLink(local.0)
        XCTAssertEqual(view.layoutManager?.temporaryAttribute(.underlineStyle, atCharacterIndex: local.0.location, effectiveRange: nil) as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertNil(view.layoutManager?.temporaryAttribute(.underlineStyle, atCharacterIndex: remote.0.location, effectiveRange: nil))
        view.updateHoveredLink(remote.0)
        XCTAssertNil(view.layoutManager?.temporaryAttribute(.underlineStyle, atCharacterIndex: local.0.location, effectiveRange: nil))
        view.updateHoveredLink(nil)
        XCTAssertNil(view.layoutManager?.temporaryAttribute(.underlineStyle, atCharacterIndex: remote.0.location, effectiveRange: nil))
    }

    @MainActor func testWrappedLinkMultipleHitRegions() throws {
        let source = try AttributedString(markdown: "前文 [这是一条非常长的链接文字需要换行显示](https://example.com) 后文")
        let view = MarkdownLinkTextView()
        view.textStorage?.setAttributedString(MarkdownLinkText.render(source, fontSize: 14, bold: false))
        view.setFrameSize(view.measure(maxWidth: 100))
        let regions = view.linkRegions()
        XCTAssertGreaterThan(regions.count, 1)
        for (range, rect) in regions {
            XCTAssertEqual(view.linkRange(at: NSPoint(x: rect.midX, y: rect.midY)), range)
        }
        XCTAssertNil(view.linkRange(at: NSPoint(x: 1, y: regions[0].1.midY)))
    }
}
