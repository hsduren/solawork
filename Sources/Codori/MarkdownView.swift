import Foundation
import SwiftUI
import AppKit

enum MarkdownAlignment {case left,center,right}
struct MarkdownTable {
    var alignments:[MarkdownAlignment]
    var rows:[[AttributedString]]
}
enum MarkdownBlock {
    case line(AttributedString, heading:Int?, listPrefix:String?, indent:Int, quote:Bool)
    case code(language:String?,text:String)
    case table(MarkdownTable)
    case divider
    case image(URL,alt:String)
    case file(URL,title:String)
}
struct MarkdownDocument {
    var blocks:[MarkdownBlock] = []
    private struct Leaf {
        var components:[PresentationIntent.IntentType]
        var text:AttributedString
    }
    init(_ markdown:String,folder:String = NSHomeDirectory()) {
        let base = URL(fileURLWithPath:folder,isDirectory:true)
        guard let parsed = try? AttributedString(markdown:MarkdownLinks.normalize(markdown,folder:folder),options:.init(interpretedSyntax:.full),baseURL:base) else {
            blocks = [.line(AttributedString(markdown),heading:nil,listPrefix:nil,indent:0,quote:false)]
            return
        }
        var leaves:[Leaf] = []
        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            var piece = AttributedString(parsed[run.range])
            piece.presentationIntent = nil
            if let url = run.link {
                // Links are never loaded automatically. Local file paths are opened only on an explicit click.
                let absolute = url.absoluteURL
                if ["https","http","file","mailto"].contains(absolute.scheme?.lowercased() ?? "") {piece.link = absolute}
                else {piece.link = nil}
            }
            if let last = leaves.last,last.components.first?.identity == components.first?.identity {
                leaves[leaves.count-1].text.append(piece)
            } else {leaves.append(.init(components:components,text:piece))}
        }
        var cursor = 0
        var shownListItems = Set<Int>()
        while cursor < leaves.count {
            let leaf = leaves[cursor]
            if let t = leaf.components.first(where:{if case .table = $0.kind{return true};return false}),
               case let .table(columns) = t.kind {
                let alignments = columns.map { column -> MarkdownAlignment in
                    switch column.alignment {case .left:return .left;case .center:return .center;case .right:return .right;@unknown default:return .left}
                }
                var rows:[[AttributedString]] = []
                var rowIDs:[Int] = []
                while cursor < leaves.count,leaves[cursor].components.contains(where:{$0.identity == t.identity}) {
                    let cell = leaves[cursor]
                    if let row = cell.components.first(where:{ c in
                        switch c.kind {case .tableHeaderRow,.tableRow:return true;default:return false}
                    }),let col = cell.components.first,case let .tableCell(index) = col.kind,index >= 0,index < alignments.count {
                        if !rowIDs.contains(row.identity) {
                            rowIDs.append(row.identity)
                            rows.append(Array(repeating:AttributedString(""),count:alignments.count))
                        }
                        let r = rowIDs.firstIndex(of:row.identity)!
                        rows[r][index].append(cell.text)
                    }
                    cursor += 1
                }
                blocks.append(.table(.init(alignments:alignments,rows:rows)));continue
            }
            cursor += 1
            if let kind = leaf.components.first?.kind {
                switch kind {
                case let .codeBlock(language):
                    let raw = String(leaf.text.characters)
                    blocks.append(.code(language:language,text:raw.hasSuffix("\n") ? String(raw.dropLast()):raw))
                    continue
                case .thematicBreak:blocks.append(.divider);continue
                default:break
                }
            }
            var heading:Int?,prefix:String?,indent = 0,quote = false
            if let kind = leaf.components.first?.kind,case let .header(level) = kind {heading = level}
            let listItems = leaf.components.filter {if case .listItem = $0.kind {return true};return false}
            if let nearest = listItems.first,case let .listItem(ordinal) = nearest.kind {
                indent = max(0,listItems.count-1)
                if shownListItems.insert(nearest.identity).inserted {
                    let i = leaf.components.firstIndex(where:{$0.identity == nearest.identity})!
                    let following = leaf.components.dropFirst(i+1).first
                    if let following,case .orderedList = following.kind {prefix = "\(ordinal)."}
                    else {prefix = "•"}
                } else {prefix = " "}
            }
            quote = leaf.components.contains {if case .blockQuote = $0.kind{return true};return false}
            var part = AttributedString()
            var firstPart = true
            func flush() {
                if !part.characters.isEmpty {
                    blocks.append(.line(part,heading:heading,listPrefix:firstPart ? prefix:nil,indent:indent,quote:quote))
                    firstPart = false;part = AttributedString()
                }
            }
            for run in leaf.text.runs {
                if let url = run.imageURL?.absoluteURL {
                    flush()
                    if ["file","http","https"].contains(url.scheme?.lowercased() ?? "") {
                        blocks.append(.image(url,alt:String(leaf.text.characters[run.range])))
                    } else {part.append(AttributedString(String(leaf.text.characters[run.range])))}
                    firstPart = false
                } else {part.append(AttributedString(leaf.text[run.range]))}
            }
            flush()
            // Preview every distinct local image explicitly linked in the reply, even in a mixed paragraph.
            var previewed = Set<URL>()
            for run in leaf.text.runs {
                guard let url = run.link?.absoluteURL,url.isFileURL,MarkdownLinks.isImage(url),
                      FileManager.default.fileExists(atPath:url.path),previewed.insert(url).inserted else{continue}
                blocks.append(.image(url,alt:""))
            }
            // An absolute image path on its own is also a displayable local asset.
            let raw = String(leaf.text.characters).trimmingCharacters(in:.whitespacesAndNewlines)
            if raw.hasPrefix("/"),let url = MarkdownLinks.normalizeDestination(raw,folder:folder),
               MarkdownLinks.isImage(url),FileManager.default.fileExists(atPath:url.path),previewed.insert(url).inserted {
                blocks.append(.image(url,alt:""))
            }
            // A delivered document, archive or media file gets an openable asset card.
            let assets:Set<String> = ["pdf","doc","docx","ppt","pptx","xls","xlsx","zip","7z","tar","gz","mp4","mov","m4v","webm","mp3","wav","m4a","flac","aac","stl","obj","glb","usdz","dmg","pkg"]
            for run in leaf.text.runs {
                guard let url = run.link?.absoluteURL,url.isFileURL,assets.contains(url.pathExtension.lowercased()),
                      FileManager.default.fileExists(atPath:url.path),previewed.insert(url).inserted else{continue}
                blocks.append(.file(url,title:String(leaf.text.characters[run.range])))
            }
        }
        if blocks.isEmpty && !markdown.isEmpty {blocks = [.line(AttributedString(markdown),heading:nil,listPrefix:nil,indent:0,quote:false)]}
    }
}
struct MarkdownInline:View {
    let attributed:AttributedString
    var fontSize:CGFloat = 14
    var bold = false
    private var formatted:AttributedString {
        var result = AttributedString()
        for run in attributed.runs {
            var part = AttributedString(attributed[run.range])
            if run.inlinePresentationIntent?.contains(.code) == true {
                part.font = .system(size:fontSize-0.5,design:.monospaced)
                part.backgroundColor = Color.secondary.opacity(0.12)
            }
            result.append(part)
        }
        return result
    }
    var body:some View {
        if attributed.runs.contains(where: { $0.link != nil }) {
            MarkdownLinkText(attributed:attributed,fontSize:fontSize,bold:bold)
                .fixedSize(horizontal:false,vertical:true)
        } else {
            Text(formatted)
                .font(.system(size:fontSize,weight:bold ? .semibold:.regular))
                .textSelection(.enabled)
                .fixedSize(horizontal:false,vertical:true)
        }
    }
}
struct MarkdownMessage:View {
    let document:MarkdownDocument
    init(_ source:String,folder:String){document = MarkdownDocument(source,folder:folder)}
    var body:some View {
        VStack(alignment:.leading,spacing:11) {
            ForEach(document.blocks.indices,id:\.self) { i in render(document.blocks[i])}
        }
         .environment(\.openURL,OpenURLAction { url in
             let scheme = url.scheme?.lowercased() ?? ""
             if scheme == "file" {
                 guard FileManager.default.fileExists(atPath:url.path) else{return .discarded}
                 return NSWorkspace.shared.open(url) ? .handled : .discarded
             }
             return ["https","http","mailto"].contains(scheme) ? .systemAction:.discarded
         })
    }
    @ViewBuilder private func render(_ block:MarkdownBlock) -> some View {
        switch block {
        case let .line(text,heading,prefix,indent,quote):
            HStack(alignment:.top,spacing:8) {
                if quote {RoundedRectangle(cornerRadius:1.5).fill(.secondary.opacity(0.4)).frame(width:3)}
                if let prefix {Text(prefix).font(.system(size:14,weight:.medium)).foregroundStyle(.secondary).frame(minWidth:12,alignment:.trailing)}
                MarkdownInline(attributed:text,fontSize:heading.map{CGFloat(max(15,22-2*($0-1)))} ?? 14,bold:heading != nil)
                if prefix != nil || quote {Spacer(minLength:0)}
            }.padding(.leading,CGFloat(indent)*14).fixedSize(horizontal:false,vertical:true)
        case let .code(language,text):
            MarkdownCodeBlock(language:language,code:text)
        case let .table(table):
            MarkdownTableView(table:table)
        case .divider:
            Divider().padding(.vertical,2)
        case let .image(url,alt):
            MarkdownImagePreview(url:url,alt:alt)
        case let .file(url,title):
            MarkdownFileCard(url:url,title:title)
        }
    }
}
struct MarkdownCodeBlock:View {
    let language:String?
    let code:String
    @State private var copied = false
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack{
                Text(language?.isEmpty == false ? language!:"代码").font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code,forType:.string);copied = true
                    Task {try? await Task.sleep(nanoseconds:1_200_000_000);copied = false}
                }label:{Label(copied ? "已复制":"复制",systemImage:copied ? "checkmark":"doc.on.doc").font(.caption)}
                    .buttonStyle(.borderless).help("复制完整代码")
            }.padding(.horizontal,10).padding(.vertical,7)
            Divider()
            ViewThatFits(in:.horizontal) {
                codeText
                ScrollView(.horizontal){codeText}
            }
        }.background(Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:8))
        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Color.secondary.opacity(0.19),lineWidth:1))
    }
    private var codeText:some View {
        Text(code).font(.system(size:12,design:.monospaced)).textSelection(.enabled)
            .fixedSize(horizontal:true,vertical:false).padding(10)
    }
}
struct MarkdownTableView:View {
    let table:MarkdownTable
    private func align(_ column:Int)->Alignment {
        guard table.alignments.indices.contains(column) else{return .leading}
        switch table.alignments[column] {case .left:return .leading;case .center:return .center;case .right:return .trailing}
    }
    private func textAlign(_ column:Int)->TextAlignment {
        switch align(column){case .trailing:return .trailing;case .center:return .center;default:return .leading}
    }
    private func width(_ column:Int)->CGFloat {
        var units:Int = 0
        for row in table.rows {
            guard row.indices.contains(column) else {continue}
            let size:Int = String(row[column].characters).unicodeScalars.reduce(0) {count,scalar in count + (scalar.value > 255 ? 2 : 1)}
            units = Swift.max(units,size)
        }
        return min(310,max(72,CGFloat(units)*7.2+24))
    }
    var body:some View {
        ViewThatFits(in:.horizontal) {
            tableContent
            ScrollView(.horizontal){tableContent}.scrollIndicators(.automatic)
        }
    }
    private var tableContent:some View {
            VStack(alignment:.leading,spacing:0){
                ForEach(table.rows.indices,id:\.self){r in
                    HStack(spacing:0){
                        ForEach(table.alignments.indices,id:\.self){c in
                            MarkdownInline(attributed:table.rows[r][c],fontSize:13,bold:r == 0)
                                .multilineTextAlignment(textAlign(c))
                                .padding(.horizontal,10).padding(.vertical,8)
                                .frame(width:width(c),alignment:align(c))
                            if c < table.alignments.count-1 {Rectangle().fill(.secondary.opacity(0.17)).frame(width:1)}
                        }
                    }.background(r == 0 ? Color.secondary.opacity(0.10):Color.clear)
                    if r < table.rows.count-1 {Rectangle().fill(.secondary.opacity(0.17)).frame(height:1)}
                }
            }.fixedSize(horizontal:true,vertical:true)
            .clipShape(RoundedRectangle(cornerRadius:7))
            .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(Color.secondary.opacity(0.22),lineWidth:1))
            .padding(1)
    }
}


struct MarkdownFileCard:View {
    let url:URL
    let title:String
    @State private var hovering = false
    var body:some View {
        Button {
            guard FileManager.default.fileExists(atPath:url.path) else{return}
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing:10) {
                Image(nsImage:NSWorkspace.shared.icon(forFile:url.path)).resizable().frame(width:38,height:38)
                VStack(alignment:.leading,spacing:3) {
                    Text(title.isEmpty ? url.lastPathComponent:title)
                        .font(.system(size:13,weight:.medium)).lineLimit(1)
                        .underline(hovering)
                    Text(url.lastPathComponent).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength:12)
                Image(systemName:"arrow.up.right").font(.caption).foregroundStyle(.secondary)
            }.padding(9).frame(maxWidth:340,alignment:.leading)
             .background(Color.secondary.opacity(hovering ? 0.12:0.07),in:RoundedRectangle(cornerRadius:8))
        }.buttonStyle(.plain).onHover{hovering = $0}.help("打开 "+url.lastPathComponent)
    }
}
