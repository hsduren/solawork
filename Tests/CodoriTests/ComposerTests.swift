import XCTest
import AppKit
@testable import Codori
final class ComposerTests:XCTestCase {
    @MainActor func testReturnAndIME() {
        XCTAssertTrue(SendTextView.shouldSend(keyCode:36,modifiers:[],markedText:false))
        XCTAssertTrue(SendTextView.shouldSend(keyCode:76,modifiers:[],markedText:false))
        XCTAssertFalse(SendTextView.shouldSend(keyCode:36,modifiers:[.shift],markedText:false))
        XCTAssertFalse(SendTextView.shouldSend(keyCode:36,modifiers:[],markedText:true))
        XCTAssertFalse(SendTextView.shouldSend(keyCode:49,modifiers:[],markedText:false))
    }
}
