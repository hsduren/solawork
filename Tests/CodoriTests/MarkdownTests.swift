import XCTest
@testable import Codori
final class MarkdownTests:XCTestCase {
    func testScreenshotLikeReply() {
        let source = """
        **智力测试完成，综合得分 50/100。**

        | 测试项目 | 成绩 |
        |---|---:|
        | SVG 主体与结构 | 6/6 |
        | **SVG 总分** | **100/100** |
        | 糖果推理 | **0/5 (0%)** |

        **结论：** 生成能力满分。

        [查看动画](/tmp/animation.html)

        - 测试版本：v7.3
        - 回执：`v7-123`
        """
        let d = MarkdownDocument(source,folder:"/tmp")
        XCTAssertEqual(d.blocks.count,6)
        guard case let .table(t) = d.blocks[1] else {XCTFail("expected table");return}
        XCTAssertEqual(t.rows.count,4)
        XCTAssertEqual(String(t.rows[2][1].characters),"100/100")
        XCTAssertTrue(t.rows[2][1].runs.contains{$0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true})
        guard case let .line(link,_,_,_,_) = d.blocks[3] else{XCTFail("expected link");return}
        XCTAssertEqual(link.runs.first?.link?.path,"/tmp/animation.html")
        XCTAssertTrue(link.runs.first?.link?.isFileURL == true)
        guard case let .line(_,_,prefix,_,_) = d.blocks[4] else{XCTFail("expected list");return}
        XCTAssertEqual(prefix,"•")
    }
    func testHeadingsCodeAndOrderedLists() {
        let d = MarkdownDocument("# Heading\n\n1. First\n2. Second\n\n```swift\nlet value = 1\n```")
        guard case let .line(_,heading,_,_,_) = d.blocks[0] else{XCTFail("expected heading");return}
        XCTAssertEqual(heading,1)
        guard case let .line(_,_,prefix,_,_) = d.blocks[2] else{XCTFail("expected ordered list");return}
        XCTAssertEqual(prefix,"2.")
        guard case let .code(language,code) = d.blocks[3] else{XCTFail("expected code");return}
        XCTAssertEqual(language,"swift");XCTAssertEqual(code,"let value = 1")
    }
}
