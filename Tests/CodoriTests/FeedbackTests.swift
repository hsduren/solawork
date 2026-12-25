import XCTest
@testable import Codori
final class FeedbackTests:XCTestCase {
    func testCommandFeedbackAndCompletion() {
        let start = CLIEvent.parse(Data(#"{"type":"item.started","item":{"type":"command_execution","id":"item_1","command":"ls -la","aggregated_output":"","status":"in_progress"}}"#.utf8))?.activity
        XCTAssertEqual(start?.title,"执行命令");XCTAssertEqual(start?.detail,"ls -la");XCTAssertTrue(start?.running == true)
        let done = CLIEvent.parse(Data(#"{"type":"item.completed","item":{"type":"command_execution","id":"item_1","command":"ls -la","aggregated_output":"file.txt","exit_code":0,"status":"completed"}}"#.utf8))?.activity
        XCTAssertEqual(done?.state,"completed");XCTAssertEqual(start?.merged(with:done!).output,"file.txt")
    }
    func testFailureAndRedaction(){
        let f = CLIEvent.parse(Data(#"{"type":"item.completed","item":{"type":"command_execution","id":"item_2","command":"test","aggregated_output":"api_key=sk-abcdefghijklmnop","exit_code":1,"status":"failed"}}"#.utf8))?.activity
        XCTAssertEqual(f?.state,"failed");XCTAssertFalse(f?.output.contains("abcdefghijklmnop") == true)
    }
}
