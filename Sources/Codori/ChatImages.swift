import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

struct ChatImage: Codable, Identifiable, Equatable {
    var id = UUID()
    let path: String
    let name: String
    var url: URL { URL(fileURLWithPath:path) }
}
enum ImageImport {
    case file(URL)
    case data(Data)
}
enum ChatImageStore {
    static let maxBytes = 20 * 1024 * 1024
    static func store(_ input: ImageImport, in directory: URL) throws -> ChatImage {
        let data: Data
        let original: String
        switch input {
        case .file(let url):
            guard url.isFileURL,let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size <= maxBytes else {throw CocoaError(.fileReadTooLarge)}
            data = try Data(contentsOf:url,options:.mappedIfSafe)
            original = url.lastPathComponent
        case .data(let bytes):
            data = bytes;original = "图片"
        }
        guard !data.isEmpty,data.count <= maxBytes else {throw CocoaError(.fileReadTooLarge)}
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetCount(source)>0,
              let type = CGImageSourceGetType(source),let ut = UTType(type as String),ut.conforms(to:.image),
              let ext = ut.preferredFilenameExtension else {throw CocoaError(.fileReadCorruptFile)}
        // A downsample verifies image decoding without allocating the original unbounded raster.
        guard CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:160] as CFDictionary) != nil else {throw CocoaError(.fileReadCorruptFile)}
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let destination = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try data.write(to:destination,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:destination.path)
        return ChatImage(path:destination.path,name:original == "图片" ? "图片."+ext:original)
    }
    static func imageFiles(on board:NSPasteboard)->[URL] {
        let urls = (board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]) ?? []
        return urls.filter { url in
            guard url.isFileURL else{return false}
            if MarkdownLinks.isImage(url){return true}
            return UTType(filenameExtension:url.pathExtension)?.conforms(to:.image) == true
        }
    }
    static func hasImage(on board:NSPasteboard)->Bool {
        if !imageFiles(on:board).isEmpty{return true}
        return (board.types ?? []).contains {type in UTType(type.rawValue)?.conforms(to:.image) == true}
            || board.canReadObject(forClasses:[NSImage.self],options:[:])
    }
    static func fromPasteboard(_ board: NSPasteboard) -> [ImageImport] {
        let images = imageFiles(on:board)
        if !images.isEmpty {return images.map{.file($0)}}
        if let bytes = board.data(forType:.png),!bytes.isEmpty {return [.data(bytes)]}
        let types = (board.types ?? []).filter {UTType($0.rawValue)?.conforms(to:.image) == true}
        for type in types {
            guard let bytes=board.data(forType:type),!bytes.isEmpty,bytes.count<=maxBytes,
                  CGImageSourceCreateWithData(bytes as CFData,nil) != nil else{continue}
            if type == .tiff,let bitmap=NSBitmapImageRep(data:bytes),let png=bitmap.representation(using:.png,properties:[:]) {return [.data(png)]}
            return [.data(bytes)]
        }
        if hasImage(on:board),let picture=NSImage(pasteboard:board),let tiff=picture.tiffRepresentation,
           let bitmap=NSBitmapImageRep(data:tiff),let png=bitmap.representation(using:.png,properties:[:]),png.count<=maxBytes {return [.data(png)]}
        return []
    }

    static func generatedImage(_ item:[String:Any]) -> ImageImport? {
        guard item["type"] as? String == "imageGeneration",
              item["status"] as? String != "failed",item["status"] as? String != "error" else{return nil}
        if let path = item["savedPath"] as? String,path.hasPrefix("/"),FileManager.default.fileExists(atPath:path) {
            return .file(URL(fileURLWithPath:path))
        }
        // Some versions return encoded image data rather than a saved path.
        if let result = item["result"] as? String,result.utf8.count < maxBytes*2 {
            let encoded:String
            if result.hasPrefix("data:image/"),let comma = result.firstIndex(of:",") {encoded = String(result[result.index(after:comma)...])}
            else {encoded = result}
            if let bytes = Data(base64Encoded:encoded),!bytes.isEmpty,
               CGImageSourceCreateWithData(bytes as CFData,nil) != nil {return .data(bytes)}
        }
        return nil
    }
}
