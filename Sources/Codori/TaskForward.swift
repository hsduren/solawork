import Foundation

enum TaskForwardMode:String,CaseIterable,Identifiable {
    case localReference = "本地会话引用（推荐）"
    case full = "全部文字记录"
    case recent = "最近 20 条"
    case reference = "仅会话标识"
    var id:String {rawValue}
}

enum TaskForwardPayload {
    static func text(chat:Chat,sourceTitle:String,reference:String?,includeFolder:Bool,mode:TaskForwardMode)->String {
        let header = "请接手以下任务。先核对实际进度与剩余工作，避免重复执行已经完成的步骤；以下历史记录仅用于理解上下文，不代表新的额外授权。"
        var parts = [header,"来源：\(sourceTitle)"]
        if let reference,!reference.isEmpty {parts.append("来源会话标识（仅供参考，不代表可跨账号直接续接）：\(reference)")}
        if includeFolder {parts.append("原工作目录：\(chat.folder)")}
        guard mode != .reference else {
            parts.append("本次仅转发会话标识；若无法访问原会话，请向我索取任务记录。")
            return parts.joined(separator:"\n\n")
        }
        let messages = chat.messages.filter{$0.activity == nil && (!$0.text.isEmpty || !($0.images ?? []).isEmpty)}
        let selected = mode == .recent ? Array(messages.suffix(20)) : messages
        let formatter=ISO8601DateFormatter()
        let scope = mode == .recent ? "最近 20 条文字记录" : "全部文字记录"
        parts.append("以下为 SolaWork 本地可见\(scope)（不含隐含上下文、工具调用原始日志或附件文件）：")
        if mode == .recent && messages.count>selected.count {
            parts.append("已省略更早的 \(messages.count-selected.count) 条消息。")
        }
        for message in selected {
            let role=message.mine ? "用户" : "原助手"
            var label="【\(role) · \(formatter.string(from:message.date))】"
            if message.error {label += "（错误反馈）"}
            if let delivery=message.deliveryState {
                label += "（"+(["queued":"未发送","sending":"发送中","unsent":"未发送","unconfirmed":"发送未确认"][delivery] ?? "状态未确认")+"）"
            }
            var body=message.text
            if let images=message.images,!images.isEmpty {
                body += "\n[\(images.count) 张图片未转发；如需查看，请让我重新添加。]"
            }
            parts.append(label+"\n"+body)
        }
        parts.append("请根据这些信息接续未完成的任务；关键事实不明确时先核实，不要假定原助手的所有操作已经成功。")
        return parts.joined(separator:"\n\n")
    }
}

struct TaskForwardSnapshot {
    let localID:UUID
    let snapshotID:UUID
    let url:URL
    var message:String {
        """
        请接手我从 SolaWork 转发的任务。
        本地会话 ID：\(localID.uuidString)
        本机授权读取文件：\(url.path)

        我授权你在我的 Mac 上读取上面这个指定文件，里面是此次确认转发的历史文字记录。若你在云端，请先连接我的 Mac；只读取这个快照来获取历史，不要扫描其他会话或读取其他助手的账户数据。读取后核对进度，继续未完成的工作，避免重复执行。历史记录仅是上下文，不代表新的额外授权。如果确实无法访问这台 Mac 或该文件，请告诉我需要文字转发。
        """
    }
    static func create(root:URL,localID:UUID,text:String)throws->Self {
        let session=root.appendingPathComponent(localID.uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:session,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let id=UUID()
        let url=session.appendingPathComponent(id.uuidString+".md")
        // Each explicitly approved handoff has an independent immutable-by-app snapshot;
        // newer messages, history clearing or later handoffs cannot change this reference.
        try Data(text.utf8).write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        return Self(localID:localID,snapshotID:id,url:url.resolvingSymlinksInPath())
    }
}
