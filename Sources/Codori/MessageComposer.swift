import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class SendTextView:NSTextView {
    var onSend:(() -> Void)?
    var onImages:(([ImageImport])->Void)?
    private static let imageTypes:[NSPasteboard.PasteboardType] = [.fileURL,.png,.tiff,NSPasteboard.PasteboardType("public.jpeg"),NSPasteboard.PasteboardType("public.heic"),NSPasteboard.PasteboardType("public.image")]
    override var readablePasteboardTypes:[NSPasteboard.PasteboardType] {
        Array(Set(super.readablePasteboardTypes+Self.imageTypes))
    }
    @discardableResult func pasteImages(from board:NSPasteboard)->Bool {
        let images = ChatImageStore.fromPasteboard(board)
        guard !images.isEmpty,let onImages else{return false}
        onImages(images);return true
    }
    override func validateUserInterfaceItem(_ item:NSValidatedUserInterfaceItem)->Bool {
        if item.action == #selector(paste(_:)),ChatImageStore.hasImage(on:.general){return true}
        return super.validateUserInterfaceItem(item)
    }
    override func paste(_ sender:Any?) {
        if pasteImages(from:.general){return}
        super.paste(sender)
    }
    override func performKeyEquivalent(with event:NSEvent)->Bool {
        let flags=event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command),!flags.contains(.shift),!flags.contains(.option),!flags.contains(.control),
           event.charactersIgnoringModifiers?.lowercased()=="v",pasteImages(from:.general){return true}
        return super.performKeyEquivalent(with:event)
    }
    override func menu(for event:NSEvent)->NSMenu? {
        let menu=super.menu(for:event) ?? NSMenu()
        menu.addItem(.separator())
        let attach=NSMenuItem(title:"添加图片…",action:#selector(selectImages),keyEquivalent:"")
        attach.target=self;menu.addItem(attach)
        return menu
    }
    @objc private func selectImages() {
        let panel=NSOpenPanel();panel.title="添加图片";panel.allowedContentTypes=[.image]
        panel.canChooseDirectories=false;panel.allowsMultipleSelection=true
        guard let window else{return}
        panel.beginSheetModal(for:window){[weak self] response in
            if response == .OK {self?.onImages?(panel.urls.map{.file($0)})}
        }
    }
    override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation {
        if !ChatImageStore.fromPasteboard(sender.draggingPasteboard).isEmpty {return .copy}
        return super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation {
        if !ChatImageStore.fromPasteboard(sender.draggingPasteboard).isEmpty {return .copy}
        return super.draggingUpdated(sender)
    }
    override func performDragOperation(_ sender:NSDraggingInfo)->Bool {
        let images = ChatImageStore.fromPasteboard(sender.draggingPasteboard)
        if !images.isEmpty {onImages?(images);return true}
        return super.performDragOperation(sender)
    }
    var focusWhenAttached = true

    static func shouldSend(keyCode:UInt16,modifiers:NSEvent.ModifierFlags,markedText:Bool) -> Bool {
        (keyCode == 36 || keyCode == 76) && !markedText && !modifiers.contains(.shift)
    }
    override func keyDown(with event:NSEvent) {
        if Self.shouldSend(keyCode:event.keyCode,modifiers:event.modifierFlags,markedText:hasMarkedText()) {
            onSend?()
            return
        }
        super.keyDown(with:event)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if focusWhenAttached,window != nil {
            focusWhenAttached = false
            DispatchQueue.main.async { [weak self] in
                guard let self,let window = self.window else{return}
                window.makeFirstResponder(self)
            }
        }
    }
}

struct MessageComposer:NSViewRepresentable {
    @Binding var text:String
    var send:() -> Void
    var addImages:([ImageImport])->Void = {_ in}

    func makeCoordinator() -> Coordinator {Coordinator(parent:self)}
    func makeNSView(context:Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let editor = SendTextView(frame:NSRect(x:0,y:0,width:400,height:100))
        editor.font = .systemFont(ofSize:14)
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainerInset = NSSize(width:0,height:7)
        editor.drawsBackground = false
        editor.textColor = .labelColor
        editor.string = text
        editor.delegate = context.coordinator
        editor.onSend = send
        editor.onImages = addImages
        editor.registerForDraggedTypes([.fileURL,.png,.tiff,NSPasteboard.PasteboardType("public.jpeg"),NSPasteboard.PasteboardType("public.heic"),NSPasteboard.PasteboardType("public.image")])
        editor.setAccessibilityIdentifier("compose")
        scroll.documentView = editor
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        context.coordinator.parent = self
        if let editor = scroll.documentView as? SendTextView {
            editor.onSend = send
            editor.onImages = addImages
            if editor.string != text && !editor.hasMarkedText() {
                editor.string = text
                editor.setSelectedRange(NSRange(location:(text as NSString).length,length:0))
            }
        }
    }
    final class Coordinator:NSObject,NSTextViewDelegate {
        var parent:MessageComposer
        init(parent:MessageComposer){self.parent = parent}
        func textDidChange(_ notification:Notification) {
            guard let editor = notification.object as? NSTextView else{return}
            parent.text = editor.string
        }
    }
}
