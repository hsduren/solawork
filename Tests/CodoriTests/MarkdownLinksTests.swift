import XCTest
@testable import Codori
final class MarkdownLinksTests:XCTestCase {
    func testChineseSpacesAndLocalFolder() {
        let source = "- [短版 V2 · 24.47 秒](/Users/example/Documents/短版 V2/短版.mp4)\n- [横竖版封面及分发文案](/Users/example/Documents/分发)"
        let doc = MarkdownDocument(source,folder:"/tmp")
        XCTAssertEqual(doc.blocks.count,2)
        guard case let .line(text,_,_,_,_) = doc.blocks[0] else{XCTFail("expected line");return}
        XCTAssertEqual(text.runs.first?.link?.path,"/Users/example/Documents/短版 V2/短版.mp4")
        XCTAssertTrue(text.runs.first?.link?.isFileURL == true)
        guard case let .line(folder,_,_,_,_) = doc.blocks[1] else{XCTFail("expected folder");return}
        XCTAssertEqual(folder.runs.first?.link?.path,"/Users/example/Documents/分发")
    }
    func testImagesAndParenthesizedFilename() {
        let doc = MarkdownDocument("![预览](/tmp/截图 (1).png)\n\n![Remote](https://example.com/image.png)")
        XCTAssertEqual(doc.blocks.count,2)
        guard case let .image(url,alt) = doc.blocks[0] else{XCTFail("expected local image");return}
        XCTAssertEqual(url.path,"/tmp/截图 (1).png");XCTAssertEqual(alt,"预览")
        guard case let .image(remote,_) = doc.blocks[1] else{XCTFail("expected remote image");return}
        XCTAssertEqual(remote.scheme,"https")
    }
    func testNoRewriteCode() {
        let source = "```md\n[x](/tmp/folder file.png)\n```"
        XCTAssertEqual(MarkdownLinks.normalize(source,folder:"/tmp"),source)
    }
    func testFullAccessCLIArguments() {
        let args = CLIEvent.arguments(session:"id",model:CodoriDefaults.model,effort:CodoriDefaults.effort)
        XCTAssertFalse(args.contains("sandbox_mode=\"danger-full-access\""))
        XCTAssertFalse(args.contains("--dangerously-bypass-approvals-and-sandbox"))
    }
}
