import XCTest
@testable import Codori
final class LastSelectionTests:XCTestCase {
    @MainActor func testSelectedContactSurvivesRestartAndBackgroundReply() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let file=root.appendingPathComponent("chats.json")
        let store=ChatStore(file:file,launcherDirectory:root,interactive:false)
        let id=store.chats["c3"]?.localID
        store.select("c3")
        store.append("c2",.init(mine:false,text:"background reply"))
        let second=ChatStore(file:file,launcherDirectory:root,interactive:false)
        XCTAssertEqual(second.selected,"c3")
        XCTAssertEqual(second.chats["c3"]?.localID,id)
        second.select("c2")
        XCTAssertEqual(ChatStore(file:file,launcherDirectory:root,interactive:false).selected,"c2")
        second.select("unknown")
        XCTAssertEqual(second.selected,"c2")
    }
    @MainActor func testLegacyFileRestoresMostRecentUserInteraction() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let file=root.appendingPathComponent("chats.json")
        let chats=["c1":Chat(messages:[.init(mine:true,text:"older",date:Date(timeIntervalSince1970:10))]),
                   "c3":Chat(messages:[.init(mine:true,text:"recent",date:Date(timeIntervalSince1970:20))]),
                   "c2":Chat(messages:[.init(mine:false,text:"background",date:Date(timeIntervalSince1970:30))])]
        try JSONEncoder().encode(chats).write(to:file)
        XCTAssertEqual(ChatStore(file:file,launcherDirectory:root,interactive:false).selected,"c3")
    }
}
