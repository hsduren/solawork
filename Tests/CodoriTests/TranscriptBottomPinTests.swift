import AppKit
import XCTest
import SwiftUI
@testable import Codori

final class TranscriptBottomPinTests: XCTestCase {
    final class FlippedDocument: NSView { override var isFlipped: Bool { true } }

    @MainActor func testNativeBottomAfterDocumentExpandsAndManualReading() async throws {
        let scroll=NSScrollView(frame:NSRect(x:0,y:0,width:600,height:360))
        scroll.hasVerticalScroller=true
        let doc=FlippedDocument(frame:NSRect(x:0,y:0,width:580,height:1800))
        scroll.documentView=doc
        let pin=TranscriptBottomPinView(frame:.zero)
        doc.addSubview(pin)
        let initial=TranscriptScrollRequest(conversation:"c3:fixture",messageCount:20,liveRevision:nil,waiting:nil,batchTotal:nil)
        pin.update(initial)
        try await Task.sleep(nanoseconds:180_000_000)
        XCTAssertLessThanOrEqual(TranscriptScrollGeometry.distanceToBottom(scroll),1)
        // A large asynchronous image arrives after the first scroll calculation.
        doc.setFrameSize(NSSize(width:580,height:2700))
        try await Task.sleep(nanoseconds:200_000_000)
        XCTAssertLessThanOrEqual(TranscriptScrollGeometry.distanceToBottom(scroll),1)
        // User scrolls up to read earlier messages; subsequent layout must not jerk back down.
        NotificationCenter.default.post(name:NSScrollView.willStartLiveScrollNotification,object:scroll)
        scroll.contentView.scroll(to:NSPoint(x:0,y:300))
        scroll.reflectScrolledClipView(scroll.contentView)
        NotificationCenter.default.post(name:NSScrollView.didEndLiveScrollNotification,object:scroll)
        // New deltas and waiting/status changes may occur dozens of times
        // while the user is reading. They must not seize the scroll position.
        for revision in 1...8 {
            pin.update(.init(conversation:"c3:fixture",messageCount:20,liveRevision:revision,waiting:"正在回复",batchTotal:revision))
            doc.setFrameSize(NSSize(width:580,height:2700+CGFloat(revision)*75))
            try await Task.sleep(nanoseconds:30_000_000)
            XCTAssertEqual(scroll.contentView.bounds.minY,300,accuracy:2)
            XCTAssertGreaterThan(TranscriptScrollGeometry.distanceToBottom(scroll),500)
        }
        // Sending a new message is an explicit request to follow again.
        pin.update(.init(conversation:"c3:fixture",messageCount:21,liveRevision:9,waiting:nil,batchTotal:nil,lastUserMessageID:UUID()))
        try await Task.sleep(nanoseconds:150_000_000)
        XCTAssertLessThanOrEqual(TranscriptScrollGeometry.distanceToBottom(scroll),1)
        // The destination conversation can have the same message count. The new
        // conversation identity itself must request the real bottom again.
        pin.update(.init(conversation:"workspace:fixture",messageCount:20,liveRevision:nil,waiting:nil,batchTotal:nil))
        try await Task.sleep(nanoseconds:200_000_000)
        XCTAssertLessThanOrEqual(TranscriptScrollGeometry.distanceToBottom(scroll),1)
        pin.disconnect()
    }
    @MainActor final class FixtureState: ObservableObject {
        @Published var conversation="a"
        @Published var imageHeight:CGFloat=18
    }
    struct FixtureTranscript:View {
        @ObservedObject var state:FixtureState
        var body:some View {
            StableConversationDeck(selected:state.conversation,contacts:["a","b"]) { conversation in
                ScrollView {
                    VStack(spacing:8) {
                        ForEach(0..<36,id:\.self) { i in
                            Text("\(conversation) message \(i)").frame(maxWidth:.infinity,minHeight:45)
                            if i == 33 {Color.gray.frame(height:conversation=="b" ? state.imageHeight:18)}
                        }
                        Color.clear.frame(height:1)
                    }.padding(15)
                    .background(TranscriptBottomPin(request:.init(conversation:conversation,messageCount:36,liveRevision:nil,waiting:nil,batchTotal:nil)))
                }.modifier(ConversationInitialAnchor(hasMessages:true))
            }
        }
    }
    @MainActor func testSwiftUITranscriptIntegrationWithDeferredImageHeight() async throws {
        let state=FixtureState()
        let host=NSHostingView(rootView:FixtureTranscript(state:state))
        // Mount a real SwiftUI hierarchy in an unpresented window. No user-facing
        // window is shown, no input events are posted, no account is accessed.
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:360),styleMask:[.borderless],backing:.buffered,defer:true)
        window.isReleasedWhenClosed=false
        window.contentView=host
        host.frame=NSRect(x:0,y:0,width:640,height:360)
        defer { window.contentView=nil; window.close() }
        func allScrolls(_ view:NSView)->[NSScrollView] {
            if let scroll=view as? NSScrollView {return [scroll]}
            return view.subviews.flatMap(allScrolls)
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:300_000_000)
        let initial=try XCTUnwrap(allScrolls(host).first)
        XCTAssertGreaterThan(initial.contentView.documentRect.height,initial.contentView.bounds.height+100)
        XCTAssertLessThanOrEqual(TranscriptScrollGeometry.distanceToBottom(initial),2)
        // After switching, image metadata has not loaded yet, then grows by 650pt.
        state.conversation="b"
        try await Task.sleep(nanoseconds:150_000_000)
        state.imageHeight=668
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:900_000_000)
        let destination=try XCTUnwrap(allScrolls(host).first(where:{$0 !== initial}))
        XCTAssertTrue(allScrolls(host).contains(where:{$0 === initial}))
        XCTAssertGreaterThan(destination.contentView.documentRect.height,destination.contentView.bounds.height+300)
        XCTAssertLessThanOrEqual(TranscriptScrollGeometry.distanceToBottom(destination),2)
    }
    @MainActor func testBottomGeometryForUnflippedDocument() {
        let scroll=NSScrollView(frame:NSRect(x:0,y:0,width:500,height:300))
        scroll.documentView=NSView(frame:NSRect(x:0,y:0,width:480,height:1900))
        XCTAssertTrue(TranscriptScrollGeometry.scrollToBottom(scroll))
        XCTAssertLessThanOrEqual(TranscriptScrollGeometry.distanceToBottom(scroll),1)
    }
    @MainActor final class StreamingFixtureState: ObservableObject {
        @Published var last=ChatMessage(mine:false,text:"开始回复")
        let history=(0..<25).map{ChatMessage(mine:false,text:"历史消息 \($0)")}
    }
    struct StreamingFixture: View {
        @ObservedObject var state:StreamingFixtureState
        var body:some View {
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    ForEach(state.history) {m in
                        TranscriptMessageRow(message:m,friend:Friend.all[2],folder:"/tmp").equatable()
                    }
                    TranscriptMessageRow(message:state.last,friend:Friend.all[2],folder:"/tmp").equatable()
                    Color.clear.frame(height:1)
                }.padding(22)
                .background(TranscriptBottomPin(request:.init(conversation:"stream",messageCount:26,liveRevision:state.last.text.count,waiting:"正在回复",batchTotal:nil)))
            }.modifier(ConversationInitialAnchor(hasMessages:true))
             .transaction {$0.animation=nil;$0.disablesAnimations=true}
        }
    }
    @MainActor func testRealMarkdownRowGrowthFollowsBottomButNeverInterruptsHistory() async throws {
        let state=StreamingFixtureState()
        let host=NSHostingView(rootView:StreamingFixture(state:state))
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:360),styleMask:[.borderless],backing:.buffered,defer:true)
        window.isReleasedWhenClosed=false
        window.contentView=host
        host.frame=NSRect(x:0,y:0,width:640,height:360)
        defer {window.contentView=nil;window.close()}
        func find(_ view:NSView)->NSScrollView? {
            if let view=view as? NSScrollView{return view}
            for child in view.subviews {if let scroll=find(child){return scroll}}
            return nil
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:300_000_000)
        let scroll=try XCTUnwrap(find(host))
        let id=state.last.id
        var priorHeight=scroll.contentView.documentRect.height
        for i in 1...5 {
            state.last.text+="\n\n第 \(i) 段：这是持续生成的一段较长的中文内容，**重点**会逐步显示。[链接](https://example.com)"
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds:150_000_000)
            XCTAssertEqual(state.last.id,id)
            XCTAssertGreaterThanOrEqual(scroll.contentView.documentRect.height,priorHeight-2)
            XCTAssertLessThanOrEqual(TranscriptScrollGeometry.distanceToBottom(scroll),2)
            priorHeight=scroll.contentView.documentRect.height
        }
        NotificationCenter.default.post(name:NSScrollView.willStartLiveScrollNotification,object:scroll)
        let origin=NSPoint(x:0,y:250)
        scroll.contentView.scroll(to:origin);scroll.reflectScrolledClipView(scroll.contentView)
        NotificationCenter.default.post(name:NSScrollView.didEndLiveScrollNotification,object:scroll)
        let initialDistance=TranscriptScrollGeometry.distanceToBottom(scroll)
        XCTAssertGreaterThan(initialDistance,300)
        for _ in 1...4 {
            state.last.text+="\n\n继续输出更多内容，不打断上方阅读。"
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds:150_000_000)
            XCTAssertEqual(scroll.contentView.bounds.minY,origin.y,accuracy:3)
            XCTAssertGreaterThan(TranscriptScrollGeometry.distanceToBottom(scroll),300)
        }
    }
    @MainActor final class SwitchFixtureState:ObservableObject {
        @Published var selected="long"
        let messages:[String:[ChatMessage]]=[
            "long":(0..<38).map{ChatMessage(mine:false,text:"长会话 \($0) **内容**")},
            "short":[ChatMessage(mine:false,text:"短消息")],
            "empty":[]
        ]
    }
    struct SwitchFixture:View {
        @ObservedObject var state:SwitchFixtureState
        var body:some View {
            VStack(spacing:0) {
                Text("Header").frame(height:58)
                StableConversationDeck(selected:state.selected,contacts:["long","short","empty"]) { id in
                    ScrollView {
                        VStack(alignment:.leading,spacing:18) {
                            ForEach(state.messages[id] ?? []) {m in
                                TranscriptMessageRow(message:m,friend:Friend.all[2],folder:"/tmp").equatable()
                            }
                            if state.messages[id]?.isEmpty==true {Text("开始对话").padding(.top,100)}
                            Color.clear.frame(height:1)
                        }.padding(22).frame(maxWidth:.infinity,alignment:.topLeading)
                        .background(TranscriptBottomPin(request:.init(conversation:id,messageCount:state.messages[id]?.count ?? 0,liveRevision:nil,waiting:nil,batchTotal:nil)))
                    }.modifier(ConversationInitialAnchor(hasMessages:state.messages[id]?.isEmpty==false))
                     .frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                Text("Composer").frame(height:108)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    @MainActor func testBotSwitchKeepsMountedScrollViewsAndFixedViewport() async throws {
        let state=SwitchFixtureState()
        let host=NSHostingView(rootView:SwitchFixture(state:state))
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:720,height:580),styleMask:[.borderless],backing:.buffered,defer:true)
        window.isReleasedWhenClosed=false
        window.contentView=host
        host.frame=NSRect(x:0,y:0,width:720,height:580)
        defer {window.contentView=nil;window.close()}
        func scrolls(_ view:NSView)->[NSScrollView] {
            if let scroll=view as? NSScrollView{return [scroll]}
            return view.subviews.flatMap(scrolls)
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:300_000_000)
        XCTAssertEqual(scrolls(host).count,1)
        let long=try XCTUnwrap(scrolls(host).first)
        let viewport=long.frame.size
        XCTAssertGreaterThan(viewport.height,300)
        XCTAssertLessThanOrEqual(TranscriptScrollGeometry.distanceToBottom(long),2)
        NotificationCenter.default.post(name:NSScrollView.willStartLiveScrollNotification,object:long)
        long.contentView.scroll(to:NSPoint(x:0,y:200));long.reflectScrolledClipView(long.contentView)
        NotificationCenter.default.post(name:NSScrollView.didEndLiveScrollNotification,object:long)
        state.selected="short";host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:200_000_000)
        XCTAssertEqual(scrolls(host).count,2)
        let short=try XCTUnwrap(scrolls(host).first(where:{$0 !== long}))
        XCTAssertEqual(short.frame.size,viewport)
        state.selected="empty";host.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds:200_000_000)
        XCTAssertEqual(scrolls(host).count,3)
        let empty=try XCTUnwrap(scrolls(host).first(where:{$0 !== long && $0 !== short}))
        XCTAssertEqual(empty.frame.size,viewport)
        for id in ["long","short","empty","short","long","empty","long","short","long"] {
            state.selected=id;host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds:50_000_000)
            let mounted=scrolls(host)
            XCTAssertEqual(Set(mounted.map(ObjectIdentifier.init)),Set([long,short,empty].map(ObjectIdentifier.init)))
            for scroll in mounted {XCTAssertEqual(scroll.frame.size,viewport)}
        }
        XCTAssertEqual(long.contentView.bounds.minY,200,accuracy:3)
    }
}
