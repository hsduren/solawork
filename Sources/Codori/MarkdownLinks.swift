import Foundation
import SwiftUI
import AppKit
import ImageIO

enum MarkdownLinks {
    /// Codex frequently emits absolute file destinations with literal spaces and Unicode.
    /// Turn those into standard file URLs before the CommonMark parser runs; never alter a code fence.
    static func normalize(_ source:String,folder:String)->String {
        var fence:Character?
        return source.components(separatedBy:"\n").map { line in
            let trimmed = line.trimmingCharacters(in:.whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let symbol = trimmed.first!
                if fence == symbol {fence = nil}else if fence == nil {fence = symbol}
                return line
            }
            if fence != nil{return line}
            var result = "",i = line.startIndex,inlineCode = false
            while i < line.endIndex {
                let ch = line[i]
                if ch == "`" {inlineCode.toggle();result.append(ch);i = line.index(after:i);continue}
                guard ch == "[",!inlineCode,
                      let labelEnd = line[i...].range(of:"](")?.lowerBound else {
                    result.append(ch);i = line.index(after:i);continue
                }
                let start = line.index(labelEnd,offsetBy:2)
                var j = start,depth = 1,escaped = false
                while j < line.endIndex {
                    let c = line[j]
                    if escaped {escaped = false}
                    else if c == "\\" {escaped = true}
                    else if c == "(" {depth += 1}
                    else if c == ")" {depth -= 1;if depth == 0 {break}}
                    j = line.index(after:j)
                }
                guard depth == 0 else {result.append(ch);i = line.index(after:i);continue}
                let raw = String(line[start..<j])
                if let url = normalizeDestination(raw,folder:folder) {
                    result += String(line[i..<start])+url.absoluteString+")"
                } else {result += String(line[i...j])}
                i = line.index(after:j)
            }
            return result
        }.joined(separator:"\n")
    }
    static func normalizeDestination(_ raw:String,folder:String)->URL? {
        var value = raw.trimmingCharacters(in:.whitespaces)
        if value.hasPrefix("<") && value.hasSuffix(">"){value = String(value.dropFirst().dropLast())}
        if value.range(of:#"^file://"#,options:.caseInsensitive) != nil {return URL(string:value)?.absoluteURL}
        guard (value.hasPrefix("/") && !value.hasPrefix("//")) || value.hasPrefix("~/") || value.hasPrefix("./") || value.hasPrefix("../") else{return nil}
        // Preserve literal % in existing filenames, decode common already-escaped destinations otherwise.
        let path = value.replacingOccurrences(of:"\\(",with:"(").replacingOccurrences(of:"\\)",with:")")
        let expanded = (path as NSString).expandingTildeInPath
        let base = URL(fileURLWithPath:folder,isDirectory:true)
        let url = URL(fileURLWithPath:expanded,relativeTo:base).standardizedFileURL
        if FileManager.default.fileExists(atPath:url.path){return url}
        let decoded = expanded.removingPercentEncoding ?? expanded
        return URL(fileURLWithPath:decoded,relativeTo:base).standardizedFileURL
    }
    static func isImage(_ url:URL)->Bool {
        ["png","jpg","jpeg","gif","webp","heic","heif","tif","tiff","bmp","ico","icns","avif","svg"].contains(url.pathExtension.lowercased())
    }
}
struct MarkdownImagePreview:View {
    let url:URL
    let alt:String
    @State private var image:NSImage?
    @State private var tried = false
    @State private var loadRemote = false
    var body:some View {
        VStack(alignment:.leading,spacing:5){
            if url.isFileURL {
                if let image {
                    Button {NSWorkspace.shared.open(url)}label:{
                        Image(nsImage:image).resizable().interpolation(.high).scaledToFit().frame(maxWidth:560,maxHeight:380)
                            .clipShape(RoundedRectangle(cornerRadius:7))
                    }.buttonStyle(.plain).help("点击打开图片")
                } else if tried {
                    linkLabel("无法预览图片 · "+(alt.isEmpty ? url.lastPathComponent:alt))
                } else {ProgressView().controlSize(.small)}
            } else if ["http","https"].contains(url.scheme?.lowercased() ?? "") {
                if loadRemote {
                    AsyncImage(url:url){phase in
                        switch phase {
                        case let .success(image):
                            Link(destination:url){image.resizable().scaledToFit().frame(maxWidth:560,maxHeight:380).clipShape(RoundedRectangle(cornerRadius:7))}
                        case .failure:linkLabel("图片加载失败 · "+alt)
                        case .empty:ProgressView().controlSize(.small)
                        @unknown default:linkLabel(alt)
                        }
                    }
                } else {
                    HStack(spacing:8){
                        Image(systemName:"photo").foregroundStyle(.secondary)
                        Text(alt.isEmpty ? "远程图片":alt).font(.caption)
                        Button("加载图片"){loadRemote = true}.buttonStyle(.borderless).font(.caption)
                        Link("打开",destination:url).font(.caption)
                    }.padding(8).background(.secondary.opacity(0.09),in:RoundedRectangle(cornerRadius:6))
                }
            } else {Text(alt).font(.caption).foregroundStyle(.secondary)}
            if !alt.isEmpty,image != nil {Text(alt).font(.caption).foregroundStyle(.secondary)}
        }.task(id:url){
            guard url.isFileURL else{return}
            tried = false;image = nil
            let preview = await Task.detached(priority:.utility){Self.thumbnail(url)}.value
            if !Task.isCancelled {image = preview;tried = true}
        }
    }
    private func linkLabel(_ title:String)->some View {
        Button {if url.isFileURL{NSWorkspace.shared.open(url)}else{NSWorkspace.shared.open(url)}} label:{
            Label(title,systemImage:"photo").font(.caption)
        }.buttonStyle(.borderless)
    }
    nonisolated static func thumbnail(_ url:URL)->NSImage? {
        guard url.isFileURL,MarkdownLinks.isImage(url),
              let src = CGImageSourceCreateWithURL(url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary) else{return nil}
        let options:[CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:1200,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceShouldCacheImmediately:true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src,0,options as CFDictionary) else{return nil}
        return NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
    }
}
