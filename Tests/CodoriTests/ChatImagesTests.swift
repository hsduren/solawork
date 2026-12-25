import XCTest
import AppKit
@testable import Codori

final class ChatImagesTests:XCTestCase {
    private func png() throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:8,pixelsHigh:8,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
        for y in 0..<8 {for x in 0..<8 {bitmap.setColor(NSColor(deviceRed:0.1,green:0.3,blue:0.8,alpha:1),atX:x,y:y)}}
        return try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
    }
    @MainActor func testPasteImageEntersWorkspaceComposerDraft() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=ChatStore(file:root.appendingPathComponent("chats.json"),launcherDirectory:root,interactive:false)
        let editor=SendTextView(frame:NSRect(x:0,y:0,width:400,height:100))
        editor.isRichText=false
        editor.string="保留原来的文字"
        editor.onImages={store.importImages($0,id:"c1")}
        let board=NSPasteboard.withUniqueName()
        defer{board.releaseGlobally()}
        board.clearContents();board.setData(try png(),forType:.png)
        XCTAssertTrue(ChatImageStore.hasImage(on:board))
        XCTAssertTrue(editor.readablePasteboardTypes.contains(.png))
        XCTAssertTrue(editor.pasteImages(from:board))
        XCTAssertEqual(editor.string,"保留原来的文字")
        let image=try XCTUnwrap(store.draftImages["c1"]?.first)
        XCTAssertNotNil(MarkdownImagePreview.thumbnail(image.url))
        store.removeDraftImage(image,id:"c1")
        XCTAssertTrue(store.draftImages["c1"]?.isEmpty == true)
        board.clearContents();board.setString("普通文本",forType:.string)
        XCTAssertFalse(editor.pasteImages(from:board))
    }
    @MainActor func testClipboardAndImageOnlyPayload() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let board = NSPasteboard.withUniqueName()
        defer {board.releaseGlobally()}
        board.clearContents();board.setData(try png(),forType:.png)
        let imported = ChatImageStore.fromPasteboard(board)
        XCTAssertEqual(imported.count,1)
        let image = try ChatImageStore.store(XCTUnwrap(imported.first),in:root)
        let wire = LiveInput(id:UUID(),text:"",images:[image]).wire
        XCTAssertEqual(wire.count,1)
        XCTAssertEqual(wire[0]["type"] as? String,"localImage")
        XCTAssertEqual(wire[0]["path"] as? String,image.path)
        let message = ChatMessage(mine:true,text:"",images:[image])
        XCTAssertEqual(try JSONDecoder().decode(ChatMessage.self,from:JSONEncoder().encode(message)),message)
        XCTAssertNotNil(MarkdownImagePreview.thumbnail(image.url))
        XCTAssertThrowsError(try ChatImageStore.store(.data(Data("not image".utf8)),in:root))
    }

    @MainActor func testGeneratedImageAndSteerWithImage() async throws {
        let fs = FileManager.default
        let root = fs.temporaryDirectory.appendingPathComponent("codori-images-"+UUID().uuidString,isDirectory:true)
        try fs.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? fs.removeItem(at:root)}
        let expectedFile = root.appendingPathComponent("generated.png")
        try png().write(to:expectedFile)
        let launcher = root.appendingPathComponent("c3")
        let mock = #"""
        #!/usr/bin/python3
        import json,sys,os
        thread="33333333-3333-4333-8333-333333333333"
        turn="turn-img"
        def send(o):print(json.dumps(o),flush=True)
        def reply(r,result):send({"id":r["id"],"result":result})
        def event(m,p):send({"method":m,"params":dict(threadId=thread,**p)})
        for line in sys.stdin:
          r=json.loads(line);m=r.get("method");p=r.get("params",{})
          if m=="initialize":reply(r,{"ok":True})
          elif m=="thread/start":reply(r,{"thread":{"id":thread},"model":"gpt-6.3-astra"})
          elif m=="turn/start":
            assert len(p["input"])==1 and p["input"][0]["type"]=="localImage"
            assert os.path.isfile(p["input"][0]["path"])
            reply(r,{"turn":{"id":turn,"status":"inProgress"}})
            event("turn/started",{"turn":{"id":turn,"status":"inProgress"}})
            event("item/started",{"turnId":turn,"item":{"type":"commandExecution","id":"wait","command":"echo wait","status":"inProgress"}})
          elif m=="turn/steer":
            assert p["expectedTurnId"]==turn
            assert p["input"][0]["text"]=="补充图片"
            assert p["input"][1]["type"]=="localImage" and os.path.isfile(p["input"][1]["path"])
            reply(r,{"turnId":turn})
            image={"type":"imageGeneration","id":"gen","status":"completed","savedPath":os.path.join(os.path.dirname(sys.argv[0]),"generated.png")}
            event("item/completed",{"turnId":turn,"item":image})
            event("item/completed",{"turnId":turn,"item":image})
            event("turn/completed",{"turn":{"id":turn,"status":"completed"}})
        """#
        try mock.write(to:launcher,atomically:true,encoding:.utf8)
        try fs.setAttributes([.posixPermissions:0o700],ofItemAtPath:launcher.path)
        let history = root.appendingPathComponent("chats.json")
        let store = ChatStore(file:history,launcherDirectory:root,interactive:true)
        store.importImages([.file(expectedFile)],id:"c3")
        store.send("c3")
        for _ in 0..<200 {
            if store.currentBatches["c3"]?.running == 1 {break}
            try await Task.sleep(nanoseconds:25_000_000)
        }
        XCTAssertEqual(store.currentBatches["c3"]?.running,1)
        store.importImages([.file(expectedFile)],id:"c3")
        store.drafts["c3"] = "补充图片";store.send("c3")
        for _ in 0..<200 {
            if store.status["c3"] == nil {break}
            try await Task.sleep(nanoseconds:25_000_000)
        }
        XCTAssertNil(store.status["c3"])
        let messages = try XCTUnwrap(store.chats["c3"]?.messages)
        XCTAssertEqual(messages.count,3)
        XCTAssertEqual(messages.map(\.mine),[true,true,false])
        XCTAssertTrue(messages.allSatisfy{ $0.images?.count == 1 })
        XCTAssertTrue(messages.flatMap{$0.images ?? []}.allSatisfy{fs.fileExists(atPath:$0.path)})
        XCTAssertEqual(store.draftImages["c3"]?.count,0)
        let reloaded = ChatStore(file:history,launcherDirectory:root,interactive:true)
        XCTAssertEqual(reloaded.chats["c3"]?.messages,messages)
    }
    func testMixedLinkedLocalImages() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let a = root.appendingPathComponent("封面一.png"),b = root.appendingPathComponent("封面二.png")
        try png().write(to:a);try png().write(to:b)
        let doc = MarkdownDocument("已完成 [第一张](\(a.path))、[第二张](\(b.path))")
        let images = doc.blocks.compactMap{block -> URL? in if case .image(let url,_) = block{return url};return nil}
        XCTAssertEqual(images,[a,b])
    }
}
