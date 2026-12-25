import AppKit
import SwiftUI

/// A distinct revision requests following; rendering changes (such as an image
/// replacing its spinner) keep the same revision and must preserve the bottom.
struct TranscriptScrollRequest: Equatable {
    let conversation: String
    let messageCount: Int
    let liveRevision: Int?
    let waiting: String?
    let batchTotal: Int?
    var lastUserMessageID: UUID? = nil
}

@MainActor enum TranscriptScrollGeometry {
    static func distanceToBottom(_ scroll: NSScrollView) -> CGFloat {
        let clip = scroll.contentView
        let document = clip.documentRect
        return max(0, clip.isFlipped ? document.maxY - clip.bounds.maxY : clip.bounds.minY - document.minY)
    }

    @discardableResult static func scrollToBottom(_ scroll: NSScrollView) -> Bool {
        let clip = scroll.contentView
        guard scroll.documentView != nil, clip.bounds.height > 0 else { return false }
        let document = clip.documentRect
        let y = clip.isFlipped ? max(document.minY, document.maxY - clip.bounds.height) : document.minY
        let constrained = clip.constrainBoundsRect(NSRect(origin:NSPoint(x:clip.bounds.minX,y:y),size:clip.bounds.size))
        guard abs(clip.bounds.minY-constrained.minY)>0.5 else { return true }
        clip.scroll(to:constrained.origin)
        scroll.reflectScrolledClipView(clip)
        return distanceToBottom(scroll) <= 1
    }
}

/// Attach to the actual AppKit scroll view. LazyVStack estimates and image
/// decoding can change document height after SwiftUI scrollTo has returned.
/// Follow document geometry while at the bottom, but stop when the user scrolls
/// up to read history. All notifications and delayed work belong to this one
/// transcript view and are disconnected when its identity is replaced.
struct TranscriptBottomPin: NSViewRepresentable {
    let request: TranscriptScrollRequest
    func makeNSView(context: Context) -> TranscriptBottomPinView {
        let v = TranscriptBottomPinView(frame:.zero)
        v.update(request)
        return v
    }
    func updateNSView(_ view: TranscriptBottomPinView, context: Context) { view.update(request) }
    static func dismantleNSView(_ view: TranscriptBottomPinView, coordinator: ()) { view.disconnect() }
}

@MainActor final class TranscriptBottomPinView: NSView {
    private weak var scroll: NSScrollView?
    private weak var document: NSView?
    private var request: TranscriptScrollRequest?
    private var following = false
    private var pending = false
    private var settling: Task<Void,Never>?
    private var liveScroll = false
    private var readingOrigin: NSPoint?
    private var detached = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { disconnect() }
        else { detached = false; bindIfNeeded(); schedule() }
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if superview == nil { disconnect() }
        else { detached = false; bindIfNeeded(); schedule() }
    }
    override func layout() {
        super.layout()
        bindIfNeeded()
        schedule()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(_ newRequest: TranscriptScrollRequest) {
        guard request != newRequest else { return }
        let oldRequest = request
        let newConversation = oldRequest?.conversation != newRequest.conversation
        let userSent = newRequest.lastUserMessageID != nil && oldRequest?.lastUserMessageID != newRequest.lastUserMessageID
        request = newRequest
        // Streaming revisions must never re-enable bottom following once the user
        // has scrolled up. Only a new conversation or an outgoing message does.
        if newConversation || userSent {
            following = newRequest.messageCount > 0 || newRequest.waiting != nil || (newRequest.batchTotal ?? 0) > 0
            liveScroll = false
            readingOrigin = nil
            settling?.cancel()
            settling = Task { @MainActor [weak self] in
                for delay in [50, 120, 250, 500] {
                    do { try await Task.sleep(nanoseconds:UInt64(delay)*1_000_000) } catch { return }
                    guard let self, !Task.isCancelled, self.request?.conversation == newRequest.conversation, self.following else { return }
                    self.schedule()
                }
            }
        } else if oldRequest?.messageCount == 0 && newRequest.messageCount > 0 && !liveScroll {
            following = true
        }
        bindIfNeeded()
        schedule()
    }
    func disconnect() {
        detached = true
        NotificationCenter.default.removeObserver(self)
        settling?.cancel(); settling = nil
        scroll = nil; document = nil; pending = false
    }
    private func bindIfNeeded() {
        guard !detached, let next = enclosingScrollView, let doc=next.documentView else { return }
        guard next !== scroll || doc !== document else { return }
        NotificationCenter.default.removeObserver(self)
        scroll = next; document = doc
        let nc=NotificationCenter.default
        doc.postsFrameChangedNotifications=true
        next.contentView.postsFrameChangedNotifications=true
        next.contentView.postsBoundsChangedNotifications=true
        nc.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSView.boundsDidChangeNotification,object:next.contentView)
        nc.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSView.frameDidChangeNotification,object:doc)
        nc.addObserver(self,selector:#selector(geometryChanged(_:)),name:NSView.frameDidChangeNotification,object:next.contentView)
        nc.addObserver(self,selector:#selector(userScrollStarted(_:)),name:NSScrollView.willStartLiveScrollNotification,object:next)
        nc.addObserver(self,selector:#selector(userScrollStarted(_:)),name:NSScrollView.didLiveScrollNotification,object:next)
        nc.addObserver(self,selector:#selector(userScrollEnded(_:)),name:NSScrollView.didEndLiveScrollNotification,object:next)
    }
    @objc private func geometryChanged(_ note: Notification) { schedule() }
    @objc private func userScrollStarted(_ note: Notification) {
        liveScroll=true; following=false; readingOrigin=nil; settling?.cancel()
    }
    @objc private func userScrollEnded(_ note: Notification) {
        liveScroll=false
        if let scroll {
            following = TranscriptScrollGeometry.distanceToBottom(scroll)<=4
            readingOrigin = following ? nil : scroll.contentView.bounds.origin
        }
    }
    private func schedule() {
        guard !detached, (following || readingOrigin != nil), !liveScroll, !pending else { return }
        pending=true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending=false
            guard !self.detached, !self.liveScroll else{return}
            self.bindIfNeeded()
            guard let scroll=self.scroll else{return}
            if self.following { TranscriptScrollGeometry.scrollToBottom(scroll) }
            else if let origin=self.readingOrigin {
                let clip=scroll.contentView
                let constrained=clip.constrainBoundsRect(NSRect(origin:origin,size:clip.bounds.size))
                if abs(clip.bounds.minY-constrained.minY)>0.5 {
                    clip.scroll(to:constrained.origin)
                    scroll.reflectScrolledClipView(clip)
                }
            }
        }
    }
}
