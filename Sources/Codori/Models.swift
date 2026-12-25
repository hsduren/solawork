import Foundation

struct ChatMessage: Codable, Identifiable, Equatable {
    var id = UUID()
    var mine: Bool
    var text: String
    var date = Date()
    var error = false
    var activity:ToolFeedback? = nil
    var images:[ChatImage]? = nil
    var remoteID:String? = nil
    var deliveryState:String? = nil
    var previewText:String { text.isEmpty && !(images ?? []).isEmpty ? "[图片]" : text }
}
struct Chat: Codable {
    var session: String?
    var folder = NSHomeDirectory()
    var messages: [ChatMessage] = []
    // Optional when decoding old chat files; initialized once by ChatStore.
    var localID:UUID? = UUID()
}
struct CLIEvent {
    var type:String
    var thread:String?
    var message:String?
    var error:String?
    var progress:String?
    var activity:ToolFeedback?
    static func parse(_ line:Data) -> CLIEvent? {
        guard let object = try? JSONSerialization.jsonObject(with:line) as? [String:Any],let type = object["type"] as? String else{return nil}
        var e = CLIEvent(type:type)
        if type == "thread.started" {e.thread = object["thread_id"] as? String}
        if type == "item.completed", let item = object["item"] as? [String:Any], item["type"] as? String == "agent_message" {e.message = item["text"] as? String}
        if type == "error" || type == "turn.failed" {e.error = (object["message"] as? String) ?? ((object["error"] as? [String:Any])?["message"] as? String) ?? "Codex 执行失败"}
        if let item = object["item"] as? [String:Any] {e.activity = ToolFeedback.parse(eventType:type,item:item)}
        if type == "item.started",let item = object["item"] as? [String:Any] {
            switch item["type"] as? String {case "command_execution":e.progress = "正在执行命令…";case "mcp_tool_call":e.progress = "正在调用工具…";case "file_change":e.progress = "正在修改文件…";default:break}
        }
        return e
    }
    static func arguments(session:String?,model:String? = nil,effort:String? = nil) -> [String] {
        var args = session == nil ? ["exec"] : ["exec","resume"]
        args += ["--json","--skip-git-repo-check"]
        if let model,!model.isEmpty {args += ["--model",model]}
        if let effort,!effort.isEmpty {args += ["--effort",effort]}
        if let session {args.append(session)}
        args.append("-")
        return args
    }
}
struct JSONLines {
    var pending = Data()
    mutating func receive(_ bytes:Data,finish:Bool = false) -> [CLIEvent] {
        pending.append(bytes)
        var events:[CLIEvent] = []
        while let end = pending.firstIndex(of:10) {
            if let event = CLIEvent.parse(Data(pending[..<end])){events.append(event)}
            pending.removeSubrange(...end)
        }
        if finish {if let event = CLIEvent.parse(pending){events.append(event)};pending.removeAll()}
        return events
    }
}

// Read only the top-level model in the corresponding account's own config.
// A trusted cwd may contain a different .codex/config.toml, so pass this model explicitly.
enum ProfileModel {
    static func parse(_ config:String) -> String? {
        for line in config.split(separator:"\n",omittingEmptySubsequences:false) {
            let t = line.trimmingCharacters(in:.whitespaces)
            if t.hasPrefix("[") {break}
            guard let eq = t.firstIndex(of:"="),t[..<eq].trimmingCharacters(in:.whitespaces) == "model" else{continue}
            let value = t[t.index(after:eq)...].trimmingCharacters(in:.whitespaces)
            guard let quote = value.first,quote == "\"" || quote == "'" else{return nil}
            let rest = value.dropFirst()
            guard let end = rest.firstIndex(of:quote) else{return nil}
            let model = String(rest[..<end])
            guard !model.isEmpty,model.range(of:"^[A-Za-z0-9_./:-]+$",options:.regularExpression) != nil else{return nil}
            return model
        }
        return nil
    }

}

enum CodoriDefaults {
    static let model = "example-model"
    static let effort = "medium"

    static let sandbox = "workspace-write"
}
