import AppKit
import SwiftUI

/// NSTextView preserves native text selection and precise, wrapped link hit regions.
final class MarkdownLinkTextView: NSTextView {
    private var hoverArea: NSTrackingArea?
    private(set) var hoveredLink: NSRange?

    init() {
        // Explicit TextKit 1 objects keep layout measurements and character hit regions consistent.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(containerSize: NSSize(width: 10000, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = true
        drawsBackground = false
        textContainerInset = .zero
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        isHorizontallyResizable = false
        isVerticallyResizable = false
        linkTextAttributes = [.foregroundColor: NSColor.linkColor]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    func measure(maxWidth: CGFloat?) -> CGSize {
        guard let textContainer, let layoutManager else { return .zero }
        textContainer.containerSize = NSSize(width: 10000, height: CGFloat.greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let natural = ceil(layoutManager.usedRect(for: textContainer).width)
        let width = max(1, min(natural + 1, maxWidth ?? natural + 1))
        textContainer.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        return CGSize(width: width, height: ceil(layoutManager.usedRect(for: textContainer).height) + 1)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if let textContainer, newSize.width > 0 {
            textContainer.containerSize = NSSize(width: newSize.width, height: CGFloat.greatestFiniteMagnitude)
            window?.invalidateCursorRects(for: self)
        }
    }

    func linkRegions() -> [(NSRange, NSRect)] {
        guard let storage = textStorage, let layout = layoutManager, let container = textContainer else { return [] }
        layout.ensureLayout(for: container)
        var result: [(NSRange, NSRect)] = []
        storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard value != nil else { return }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            layout.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                result.append((range, rect.offsetBy(dx: self.textContainerOrigin.x, dy: self.textContainerOrigin.y)))
            }
        }
        return result
    }

    func linkRange(at point: NSPoint) -> NSRange? {
        linkRegions().first(where: { $0.1.contains(point) })?.0
    }

    func updateHoveredLink(_ range: NSRange?) {
        guard range != hoveredLink else { return }
        if let old = hoveredLink, old.location + old.length <= (textStorage?.length ?? 0) {
            layoutManager?.removeTemporaryAttribute(.underlineStyle, forCharacterRange: old)
        }
        hoveredLink = range
        if let range {
            layoutManager?.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: range)
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for (_, rect) in linkRegions() { addCursorRect(rect, cursor: .pointingHand) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        hoverArea = area
        addTrackingArea(area)
    }

    private func updateHover(for event: NSEvent) {
        let range = linkRange(at: convert(event.locationInWindow, from: nil))
        updateHoveredLink(range)
        (range == nil ? NSCursor.iBeam : NSCursor.pointingHand).set()
    }

    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); updateHover(for: event) }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); updateHover(for: event) }
    override func cursorUpdate(with event: NSEvent) { updateHover(for: event) }
    override func mouseExited(with event: NSEvent) { updateHoveredLink(nil); super.mouseExited(with: event) }
}

struct MarkdownLinkText: NSViewRepresentable {
    let attributed: AttributedString
    let fontSize: CGFloat
    let bold: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.multilineTextAlignment) private var alignment

    func makeCoordinator() -> Coordinator { Coordinator(openURL: openURL) }
    func makeNSView(context: Context) -> MarkdownLinkTextView {
        let view = MarkdownLinkTextView()
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: MarkdownLinkTextView, context: Context) {
        context.coordinator.openURL = openURL
        let rendered = Self.render(attributed, fontSize: fontSize, bold: bold, alignment: alignment)
        if view.textStorage?.isEqual(to: rendered) != true {
            view.updateHoveredLink(nil)
            if let storage=view.textStorage {
                // Append a matching attributed suffix without clearing text or
                // replacing selection/layout for the already rendered prefix.
                let count=storage.length
                storage.beginEditing()
                if rendered.length>count && storage.isEqual(to:rendered.attributedSubstring(from:NSRange(location:0,length:count))) {
                    storage.append(rendered.attributedSubstring(from:NSRange(location:count,length:rendered.length-count)))
                } else {
                    storage.replaceCharacters(in:NSRange(location:0,length:count),with:rendered)
                }
                storage.endEditing()
            }
            view.window?.invalidateCursorRects(for: view)
            view.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarkdownLinkTextView, context: Context) -> CGSize? {
        nsView.measure(maxWidth: proposal.width)
    }

    static func render(_ source: AttributedString, fontSize: CGFloat, bold: Bool, alignment: TextAlignment = .leading) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "")
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment == .center ? .center : alignment == .trailing ? .right : .left
        paragraph.lineBreakMode = .byWordWrapping
        for run in source.runs {
            let intent = run.inlinePresentationIntent
            let strong = bold || intent?.contains(.stronglyEmphasized) == true
            let code = intent?.contains(.code) == true
            var font = code ? NSFont.monospacedSystemFont(ofSize: fontSize - 0.5, weight: strong ? .semibold : .regular) : NSFont.systemFont(ofSize: fontSize, weight: strong ? .semibold : .regular)
            if intent?.contains(.emphasized) == true { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
            if code { attrs[.backgroundColor] = NSColor.secondaryLabelColor.withAlphaComponent(0.12) }
            if intent?.contains(.strikethrough) == true { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let url = run.link { attrs[.link] = url; attrs[.foregroundColor] = NSColor.linkColor }
            result.append(NSAttributedString(string: String(source.characters[run.range]), attributes: attrs))
        }
        return result
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var openURL: OpenURLAction
        init(openURL: OpenURLAction) { self.openURL = openURL }
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL { openURL(url); return true }
            if let string = link as? String, let url = URL(string: string) { openURL(url); return true }
            return false
        }
    }
}
