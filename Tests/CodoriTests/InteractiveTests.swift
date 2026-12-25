import XCTest
@testable import Codori
final class InteractiveTests:XCTestCase {
    @MainActor func testSteerSameTurnAndParallelBatch() async throws {
        let fs = FileManager.default
        let root = fs.temporaryDirectory.appendingPathComponent("codori-steer-test-"+UUID().uuidString,isDirectory:true)
        try fs.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? fs.removeItem(at:root)}
        let mock = #"""
        #!/usr/bin/python3
        import json,sys
        thread="33333333-3333-4333-8333-333333333333"
        turn="active-turn-1"
        def send(o):
          print(json.dumps(o,ensure_ascii=False),flush=True)
        def reply(req,result):send({"id":req["id"],"result":result})
        def notify(method,params):send({"method":method,"params":dict(threadId=thread,**params)})
        def tool(id,stage,status,output=""):
          notify("item/"+stage,{"turnId":turn,"item":{"id":id,"type":"commandExecution","command":"echo "+id,"status":status,"aggregatedOutput":output,"exitCode":0 if status=="completed" else None}})
        for line in sys.stdin:
          try:
            req=json.loads(line);m=req.get("method");p=req.get("params",{})
            if m=="initialize":reply(req,{"ok":True})
            elif m=="thread/start" or m=="thread/resume":reply(req,{"thread":{"id":thread},"model":"gpt-6.3-astra"})
            elif m=="turn/start":
              if p["input"][0]["text"]!="first":
                send({"id":req["id"],"error":{"message":"Unexpected new turn (steer did not happen)"}});continue
              reply(req,{"turn":{"id":turn,"status":"inProgress"}})
              notify("turn/started",{"turn":{"id":turn,"status":"inProgress"}})
              tool("one","started","inProgress")
              tool("two","started","inProgress")
            elif m=="turn/steer":
              if p["expectedTurnId"]!=turn or p["input"][0]["text"]!="追加：\n不要删除任何文件":
                send({"id":req["id"],"error":{"message":"Incorrect steer precondition or content"}});continue
              reply(req,{"turnId":turn})
              tool("one","completed","completed","one output")
              tool("two","completed","completed","two output")
              tool("three","started","inProgress")
              # Delayed update from previous group must not replace current one.
              notify("item/commandExecution/outputDelta",{"turnId":turn,"itemId":"one","delta":"late old"})
              tool("three","completed","completed","three output")
              notify("item/agentMessage/delta",{"turnId":turn,"itemId":"final","delta":"steered "})
              notify("item/agentMessage/delta",{"turnId":turn,"itemId":"final","delta":"success"})
              notify("item/completed",{"turnId":turn,"item":{"id":"final","type":"agentMessage","text":"steered success"}})
              notify("turn/completed",{"turn":{"id":turn,"status":"completed"}})
            elif m=="turn/interrupt":reply(req,{})
          except Exception as e:
            print(str(e),file=sys.stderr);sys.exit(1)
        """#
        // Keep the script's expected multi-line string as an escaped Python newline.
        let script = mock
        let launcher = root.appendingPathComponent("c3")
        try script.write(to:launcher,atomically:true,encoding:.utf8)
        try fs.setAttributes([.posixPermissions:0o700],ofItemAtPath:launcher.path)
        let store = ChatStore(file:root.appendingPathComponent("history.json"),launcherDirectory:root,interactive:true)
        store.drafts["c3"] = "first";store.send("c3")
        for _ in 0..<200 {
            if store.currentBatches["c3"]?.running == 2{break}
            try await Task.sleep(nanoseconds:25_000_000)
        }
        XCTAssertEqual(store.currentBatches["c3"]?.running,2)
        XCTAssertNotNil(store.status["c3"])
        store.drafts["c3"] = "追加：\n不要删除任何文件";store.send("c3")
        for _ in 0..<200 {
            if store.status["c3"] == nil{break}
            try await Task.sleep(nanoseconds:25_000_000)
        }
        XCTAssertNil(store.status["c3"])
        XCTAssertEqual(store.chats["c3"]?.messages.map(\.text),["first","追加：\n不要删除任何文件","steered success"])
        XCTAssertEqual(store.currentBatches["c3"]?.items.map(\.itemID),["three"])
        XCTAssertEqual(store.currentBatches["c3"]?.items.first?.output,"three output")
        XCTAssertEqual(store.currentBatches["c3"]?.running,0)
        XCTAssertEqual(store.currentBatches["c3"]?.completed,3)
        XCTAssertEqual(store.currentBatches["c3"]?.total,3)
    }
    func testConcurrentBatchIgnoresOldCompletion() {
        func feedback(_ id:String,_ state:String)->ToolFeedback {
            .init(itemID:id,kind:"command_execution",title:"执行命令",detail:id,output:"",state:state,exitCode:nil)
        }
        var b = ToolBatch()
        b.apply(feedback("a","running"));b.apply(feedback("b","running"));XCTAssertEqual(b.running,2)
        b.apply(feedback("a","completed"));XCTAssertEqual(b.running,1)
        b.apply(feedback("b","completed"));XCTAssertEqual(b.completed,2)
        b.apply(feedback("c","running"));b.apply(feedback("a","completed"))
        XCTAssertEqual(b.items.map(\.itemID),["c"])
    }
    func testCumulativeProgressAndDistinctSummaries() {
        func tool(_ id:String,_ state:String,_ command:String)->ToolFeedback {
            .init(itemID:id,kind:"command_execution",title:"执行命令",detail:command,output:"",state:state,exitCode:nil)
        }
        var batch = ToolBatch()
        batch.apply(tool("one","running",#"/bin/zsh -lc "rg -n foo Sources""#))
        XCTAssertEqual(batch.currentSummary,"rg -n foo Sources")
        batch.apply(tool("one","completed","rg -n foo Sources"))
        batch.apply(tool("two","running",#"/bin/zsh -lc "swift build""#))
        XCTAssertEqual(batch.completed,1)
        XCTAssertEqual(batch.currentSummary,"swift build")
        batch.apply(tool("three","running","git status"))
        XCTAssertEqual(batch.running,2)
        XCTAssertEqual(batch.total,3)
        XCTAssertEqual(batch.currentSummary,"git status")
        batch.apply(tool("one","completed","rg -n foo Sources"))
        batch.apply(tool("one","running","rg -n foo Sources"))
        XCTAssertEqual(batch.total,3)
        XCTAssertEqual(batch.running,2)
        batch.apply(tool("three","failed","git status"))
        XCTAssertEqual(batch.failed,1)
        XCTAssertEqual(batch.currentSummary,"swift build")
        batch.apply(tool("two","completed","swift build"))
        XCTAssertEqual(batch.completed,2)
        batch.apply(tool("four","running","echo hello"))
        XCTAssertEqual(batch.items.map(\.itemID),["four"])
        XCTAssertEqual(batch.completed,2)
        XCTAssertEqual(batch.failed,1)
        batch.end()
        XCTAssertEqual(batch.running,0)
        XCTAssertEqual(batch.interrupted,1)
        XCTAssertEqual(batch.total,4)
    }
}
