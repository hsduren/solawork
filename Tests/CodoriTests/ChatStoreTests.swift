import XCTest
@testable import Codori

final class ChatStoreTests:XCTestCase {
    @MainActor func testThreeIndependentProcessesAndResume() async throws {
        let fs = FileManager.default
        let root = fs.temporaryDirectory.appendingPathComponent("codori-test-"+UUID().uuidString,isDirectory:true)
        try fs.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? fs.removeItem(at:root)}
        let script = #"""
        #!/bin/sh
        set -eu
        friend="${0##*/}"
        case "$friend" in
          c1) id="11111111-1111-4111-8111-111111111111" ;;
          c2) id="22222222-2222-4222-8222-222222222222" ;;
          c3) id="33333333-3333-4333-8333-333333333333" ;;
          *) exit 7 ;;
        esac
        prompt=$(cat)
        if [ "$2" = resume ]; then
          [ "$5" = "$id" ] || exit 8
          prefix=resume
        else
          prefix=new
        fi
        printf '{"type":"thread.started","thread_id":"%s"}\n' "$id"
        sleep 0.2
        printf '{"type":"item.completed","item":{"type":"agent_message","text":"%s:%s:%s"}}\n' "$friend" "$prefix" "$prompt"
        """#
        for id in ["c1","c2","c3"] {
            let f = root.appendingPathComponent(id)
            try script.write(to:f,atomically:true,encoding:.utf8)
            try fs.setAttributes([.posixPermissions:0o700],ofItemAtPath:f.path)
        }
        let history = root.appendingPathComponent("history.json")
        let store = ChatStore(file:history,launcherDirectory:root,modelFor:{_ in nil})
        for id in ["c1","c2","c3"] {store.drafts[id] = "hello-"+id;store.send(id)}
        for _ in 0..<150 {
            if store.status.isEmpty {break}
            try await Task.sleep(nanoseconds:30_000_000)
        }
        XCTAssertTrue(store.status.isEmpty)
        for id in ["c1","c2","c3"] {
            XCTAssertEqual(store.chats[id]?.messages.map(\.text),["hello-"+id,id+":new:hello-"+id])
        }
        XCTAssertEqual(Set(store.chats.values.compactMap(\.session)).count,3)
        XCTAssertTrue(store.unread.contains("c2"))
        store.select("c2")
        XCTAssertFalse(store.unread.contains("c2"))
        store.drafts["c2"] = "again";store.send("c2")
        for _ in 0..<150 {
            if store.status.isEmpty {break}
            try await Task.sleep(nanoseconds:30_000_000)
        }
        XCTAssertEqual(store.chats["c2"]?.messages.last?.text,"c2:resume:again")
        XCTAssertEqual(store.chats["c1"]?.messages.count,2)
        XCTAssertEqual(store.chats["c3"]?.messages.count,2)
        let reopened = ChatStore(file:history,launcherDirectory:root,modelFor:{_ in nil})
        XCTAssertEqual(reopened.chats["c2"]?.messages.last?.text,"c2:resume:again")
        XCTAssertEqual(reopened.chats["c2"]?.session,store.chats["c2"]?.session)
    }
    @MainActor func testCodexStreamingBatchesKeepStableMessageAndFinalText() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=ChatStore(file:root.appendingPathComponent("chats.json"),launcherDirectory:root,interactive:false)
        store.updateLiveMessage(id:"c1",item:"answer",text:"start",replace:false)
        let id=try XCTUnwrap(store.chats["c1"]?.messages.last?.id)
        let initial=try XCTUnwrap(store.liveRevisions["c1"])
        for _ in 0..<40 {store.updateLiveMessage(id:"c1",item:"answer",text:"x",replace:false)}
        XCTAssertEqual(store.liveRevisions["c1"],initial)
        try await Task.sleep(nanoseconds:140_000_000)
        XCTAssertEqual(store.liveRevisions["c1"],initial+1)
        XCTAssertEqual(store.chats["c1"]?.messages.last?.text,"start"+String(repeating:"x",count:40))
        store.updateLiveMessage(id:"c1",item:"answer",text:"pending",replace:false)
        store.updateLiveMessage(id:"c1",item:"answer",text:"final result",replace:true)
        try await Task.sleep(nanoseconds:140_000_000)
        XCTAssertEqual(store.chats["c1"]?.messages.map(\.id),[id])
        XCTAssertEqual(store.chats["c1"]?.messages.last?.text,"final result")
        let revision=store.liveRevisions["c1"]
        store.updateLiveMessage(id:"c1",item:"answer",text:"final result",replace:true)
        XCTAssertEqual(store.liveRevisions["c1"],revision)
        let reopened=ChatStore(file:root.appendingPathComponent("chats.json"),launcherDirectory:root,interactive:false)
        XCTAssertEqual(reopened.chats["c1"]?.messages.last?.text,"final result")
    }
}
