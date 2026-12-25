import XCTest
import SwiftUI
import AppKit
@testable import Codori
final class MarkdownRenderTests:XCTestCase {
    @MainActor func testNativePreviewRaster() throws {
        let markdown = """
        **智力测试完成，综合得分 50/100。**

        | 测试项目 | 成绩 |
        |---|---:|
        | SVG 主体与结构 | 6/6 |
        | 动画覆盖 | 7/7 |
        | 视觉工艺与可访问性 | 7/7 |
        | **SVG 总分** | **100/100** |
        | 糖果推理 | **0/5 (0%)** |

        5 个独立子智能体全部回答 **29**，均未命中基准答案 **21**。

        **结论：生成能力满分。**

        [查看动画](/tmp/animation.html)

        - 测试版本：v7.3
        - 回执：`v7-123`

        ```swift
        let test = "hello"
        ```
        """
        let view = MarkdownMessage(markdown,folder:"/tmp")
            .frame(width:560,alignment:.leading)
            .padding(18).background(Color.white).foregroundStyle(Color.black)
            .environment(\.colorScheme,.light)
        let renderer = ImageRenderer(content:view);renderer.scale = 2
        guard let cg = renderer.cgImage else {XCTFail("render unavailable");return}
        XCTAssertGreaterThan(cg.height,300)
        let bitmap = NSBitmapImageRep(cgImage:cg)
        guard let png = bitmap.representation(using:.png,properties:[:]) else {XCTFail("PNG encode");return}
        let out = URL(fileURLWithPath:FileManager.default.temporaryDirectory.appendingPathComponent("SolaWork-MarkdownPreview.png").path)
        try png.write(to:out)
    }
}
