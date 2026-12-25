import XCTest
@testable import Codori

final class TaskForwardTests:XCTestCase {
    @MainActor func testAllRecipientAvatarsRender() {
        for friend in Friend.all {
            let image=Avatar.menuImage(for:friend)
            XCTAssertTrue(image.isValid)
            XCTAssertEqual(image.size.width,20)
            XCTAssertEqual(image.size.height,20)
            XCTAssertFalse(image.isTemplate)
        }
    }
    func testHistoryModesAndReference() {
        let history=(1...25).map{ChatMessage(mine:$0%2==1,text:"消息-\($0)")}
        var chat=Chat(session:"source-session",folder:"/project/example",messages:history)
        chat.messages.append(.init(mine:true,text:"发送未确认",deliveryState:"unconfirmed"))
        let full=TaskForwardPayload.text(chat:chat,sourceTitle:"C1",reference:chat.session,includeFolder:true,mode:.full)
        XCTAssertTrue(full.contains("source-session"));XCTAssertTrue(full.contains("/project/example"))
        XCTAssertTrue(full.contains("消息-1\n"));XCTAssertTrue(full.contains("消息-25"))
        XCTAssertTrue(full.contains("发送未确认"))
        let recent=TaskForwardPayload.text(chat:chat,sourceTitle:"C1",reference:chat.session,includeFolder:true,mode:.recent)
        XCTAssertFalse(recent.contains("消息-1\n"));XCTAssertTrue(recent.contains("消息-25"))
        XCTAssertTrue(recent.contains("已省略更早的 6 条消息"))
        let ref=TaskForwardPayload.text(chat:chat,sourceTitle:"C1",reference:chat.session,includeFolder:false,mode:.reference)
        XCTAssertTrue(ref.contains("source-session"));XCTAssertFalse(ref.contains("消息-25"));XCTAssertFalse(ref.contains("/project/example"))
    }
    @MainActor func testLocalIDMigrationReferenceAndFrozenSnapshot() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let file=root.appendingPathComponent("chats.json")
        // Old chat files lack localID; keep their contents and assign a persistent ID.
        try Data(#"{"c1":{"session":"old-platform-id","folder":"/tmp/example","messages":[]}}"#.utf8).write(to:file)
        let store=ChatStore(file:file,launcherDirectory:root,interactive:false)
        let id=try XCTUnwrap(store.chats["c1"]?.localID)
        XCTAssertEqual(ChatStore(file:file,launcherDirectory:root,interactive:false).chats["c1"]?.localID,id)
        let approved="approved historical content unique marker"
        XCTAssertNil(store.forwardTask(source:"c1",target:"c2",text:approved,sendNow:false,mode:.localReference))
        let wire=try XCTUnwrap(store.drafts["c2"])
        XCTAssertTrue(wire.contains(id.uuidString))
        XCTAssertFalse(wire.contains(approved))
        let dir=root.appendingPathComponent("TaskHandoffs").appendingPathComponent(id.uuidString)
        let paths=try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil)
        XCTAssertEqual(paths.count,1)
        let path=try XCTUnwrap(paths.first)
        XCTAssertTrue(wire.contains(path.resolvingSymlinksInPath().path))
        XCTAssertEqual(try String(contentsOf:path,encoding:.utf8),approved)
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath:path.path)[.posixPermissions] as? NSNumber)?.intValue,0o600)
        // Existing reference must survive new chat and remain frozen.
        store.newChat("c1")
        XCTAssertNotEqual(store.chats["c1"]?.localID,id)
        XCTAssertEqual(try String(contentsOf:path,encoding:.utf8),approved)
        XCTAssertEqual(ChatStore(file:file,launcherDirectory:root,interactive:false).chats["c1"]?.localID,store.chats["c1"]?.localID)
    }
    @MainActor func testDraftTransferPreservesSourceAndDestinationSession() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=ChatStore(file:root.appendingPathComponent("chats.json"),launcherDirectory:root,interactive:false)
        store.chats["c1"]=Chat(session:"source-id",messages:[.init(mine:true,text:"continue work")])
        store.chats["c2"]=Chat(session:"target-id",messages:[.init(mine:true,text:"other task")])
        let payload=store.taskForwardText(source:"c1",title:"Maintenance",mode:.full)
        store.drafts["c2"]="unrelated draft"
        XCTAssertNotNil(store.forwardTask(source:"c1",target:"c2",text:payload,sendNow:false))
        XCTAssertEqual(store.drafts["c2"],"unrelated draft")
        store.drafts["c2"]=""
        XCTAssertNil(store.forwardTask(source:"c1",target:"c2",text:payload,sendNow:false))
        XCTAssertEqual(store.selected,"c2")
        XCTAssertEqual(store.drafts["c2"],payload)
        XCTAssertEqual(store.chats["c1"]?.session,"source-id")
        XCTAssertEqual(store.chats["c2"]?.session,"target-id")
        XCTAssertEqual(store.chats["c1"]?.messages.count,1)
        XCTAssertEqual(store.chats["c2"]?.messages.count,1)
        XCTAssertNotNil(store.forwardTask(source:"c1",target:"c1",text:payload,sendNow:false))
    }
    @MainActor func testPublicHandoffNeverSendsWithoutComposerAction() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=ChatStore(file:root.appendingPathComponent("chats.json"),launcherDirectory:root,interactive:false)
        store.chats["c1"]=Chat(messages:[.init(mine:true,text:"source task")])
        XCTAssertTrue(store.forwardReference(source:"c1",title:"Workspace 1",target:"c2").contains("草稿"))
        XCTAssertTrue(store.drafts["c2"]?.contains("source task")==true)
        XCTAssertTrue(store.chats["c2"]?.messages.isEmpty==true)
        XCTAssertNil(store.status["c2"])
    }
}
