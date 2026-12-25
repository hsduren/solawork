import XCTest
@testable import Codori
final class ModelsTests:XCTestCase {
    func testArguments() {XCTAssertEqual(CLIEvent.arguments(session:nil),["exec","--json","--skip-git-repo-check","-"]);XCTAssertEqual(CLIEvent.arguments(session:"id"),["exec","resume","--json","--skip-git-repo-check","id","-"])}
    func testProfileModelSelection() {
        XCTAssertEqual(ProfileModel.parse("model = \"example-model\" # profile\n[profiles.other]\nmodel = \"other-model\""),"example-model")
        XCTAssertNil(ProfileModel.parse("[project]\nmodel = \"other-model\""))
        XCTAssertEqual(CLIEvent.arguments(session:"id",model:"example-model"),["exec","resume","--json","--skip-git-repo-check","--model","example-model","id","-"])
    }
    func testDefaultModelAndEffort() {
        XCTAssertEqual(CLIEvent.arguments(session:nil,model:CodoriDefaults.model,effort:CodoriDefaults.effort),["exec","--json","--skip-git-repo-check","--model","example-model","--effort","medium","-"])
        XCTAssertEqual(CLIEvent.arguments(session:"id",model:CodoriDefaults.model,effort:CodoriDefaults.effort),["exec","resume","--json","--skip-git-repo-check","--model","example-model","--effort","medium","id","-"])
    }
    func testChunkedJSONL() {
        var lines = JSONLines()
        XCTAssertTrue(lines.receive(Data("{\"type\":\"thread.".utf8)).isEmpty)
        let events = lines.receive(Data("started\",\"thread_id\":\"id\"}\n{\"type\":\"item.completed\",\"item\":{\"type\":\"agent_message\",\"text\":\"你好\"}}\n".utf8))
        XCTAssertEqual(events.count,2);XCTAssertEqual(events[0].thread,"id");XCTAssertEqual(events[1].message,"你好")
    }
    func testErrorAndProgress() {
        XCTAssertEqual(CLIEvent.parse(Data(#"{"type":"turn.failed","error":{"message":"quota"}}"#.utf8))?.error,"quota")
        XCTAssertEqual(CLIEvent.parse(Data(#"{"type":"item.started","item":{"type":"command_execution"}}"#.utf8))?.progress,"正在执行命令…")
        XCTAssertNil(CLIEvent.parse(Data("not JSON".utf8)))
    }
    func testChatRoundTrip() throws {
        let chat = Chat(session:"123",folder:"/tmp",messages:[.init(mine:true,text:"你好")])
        let restored = try JSONDecoder().decode(Chat.self,from:JSONEncoder().encode(chat))
        XCTAssertEqual(restored.session,chat.session);XCTAssertEqual(restored.messages,chat.messages)
    }
}
