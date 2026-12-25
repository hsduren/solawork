import Foundation

// Codex's official local app-server JSON-RPC transport. One independent process per client
// and active session; follow-up messages go through turn/steer, not a second exec process.
struct LiveInput {
    let id:UUID
    let text:String
    var images:[ChatImage] = []
    var wire:[[String:Any]] {
        var input:[[String:Any]] = []
        if !text.isEmpty {input.append(["type":"text","text":text,"text_elements":[]])}
        input.append(contentsOf:images.map{["type":"localImage","path":$0.path]})
        return input
    }
}
struct LiveApproval:Identifiable {
    let id:UUID
    let title:String
    let detail:String
    let answer:(Bool)->Void
}
@MainActor final class InteractiveCodex {
    private let launcher:URL,folder:String,model:String?,previousSession:String?
    private let process = Process(), input = Pipe(), output = Pipe(), stderr = Pipe()
    private var requestID = 0
    private var callbacks:[Int:([String:Any]?,String?)->Void] = [:]
    private var queued:[LiveInput] = []
    private var threadID:String?,turnID:String?
    private var starting = false,ready = false,closed = false,startedAny = false,stopping = false
    private var inFlightSteers = 0
    private var completedTurns:Set<String> = []
    private var pendingApprovals:[UUID:(Bool)->Void] = [:]
    private var startupTimer:Task<Void,Never>?
    var onThread:((String)->Void)?
    var onStatus:((String)->Void)?
    var onTurnStart:(()->Void)?
    var onMessage:((String,String,Bool)->Void)?
    var onTool:((ToolFeedback)->Void)?
    var onImage:((String,ImageImport)->Void)?
    var onToolDelta:((String,String)->Void)?
    var onError:((String)->Void)?
    var onApproval:((LiveApproval)->Void)?
    var onApprovalResolved:((UUID)->Void)?
    var onFinish:(()->Void)?
    var onActualModel:((String)->Void)?
    init(launcher:URL,folder:String,model:String?,previousSession:String?) {
        self.launcher = launcher;self.folder = folder;self.model = model;self.previousSession = previousSession
    }
    func launch(first:LiveInput) {
        queued.append(first);onStatus?("正在连接…")
        process.executableURL = launcher
        process.currentDirectoryURL = URL(fileURLWithPath:folder,isDirectory:true)
        process.arguments = ["app-server","--stdio"]
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ["/opt/homebrew/bin","/usr/local/bin","/usr/bin","/bin","/usr/sbin","/sbin",env["PATH"] ?? ""].joined(separator:":")
        process.environment = env
        process.standardInput = input;process.standardOutput = output;process.standardError = stderr
        do {try process.run()} catch {onError?("无法启动 Codex："+error.localizedDescription);finish();return}
        let errTask = Task.detached(priority:.utility){ [stderr] in
            String(decoding:stderr.fileHandleForReading.readDataToEndOfFile().suffix(3000),as:UTF8.self)
        }
        let p = process,out = output
        Task.detached(priority:.userInitiated){[weak self] in
            var buffer = Data()
            while true {
                let bytes = out.fileHandleForReading.availableData
                if bytes.isEmpty {break}
                buffer.append(bytes)
                while let end = buffer.firstIndex(of:10) {
                    let line = Data(buffer[..<end]);buffer.removeSubrange(...end)
                    if !line.isEmpty {await self?.receive(line)}
                }
            }
            if !buffer.isEmpty {await self?.receive(buffer)}
            p.waitUntilExit()
            let tail = await errTask.value
            await self?.processEnded(code:p.terminationStatus,stderr:tail)
        }
        startupTimer = Task { [weak self] in
            do {try await Task.sleep(nanoseconds:40_000_000_000)}catch{return}
            if let self,!self.ready,!self.closed {self.onError?("连接 Codex 超时。请重试，消息已保留。");self.finish()}
        }
        request("initialize",["clientInfo":["name":"solawork","version":"1.0"]]){[weak self] _,error in
            guard let self,!self.closed else{return}
            if let error {self.onError?("Codex 初始化失败："+error);self.finish();return}
            self.write(["method":"initialized","params":[:]])
            self.openThread()
        }
    }
    private func openThread() {
        var params:[String:Any] = ["cwd":folder,"sandbox":"workspace-write","approvalPolicy":"on-request","config":["model_reasoning_effort":CodoriDefaults.effort]]
        if let model {params["model"] = model;params["modelProvider"] = "openai"}
        let method = previousSession == nil ? "thread/start":"thread/resume"
        if let previousSession {params["threadId"] = previousSession;params["excludeTurns"] = true}
        request(method,params){[weak self] result,error in
            guard let self,!self.closed else{return}
            if let error {self.onError?("无法打开 Codex 会话："+error);self.finish();return}
            guard let thread = result?["thread"] as? [String:Any],let id = thread["id"] as? String else{self.onError?("Codex 未返回会话 ID。");self.finish();return}
            self.threadID = id;self.onThread?(id)
            if let actual = result?["model"] as? String {self.onActualModel?(actual)}
            self.ready = true;self.startupTimer?.cancel();self.pump()
        }
    }
    func submit(_ item:LiveInput) {
        guard !closed,!stopping else{onError?("当前会话正在关闭，请稍后重发。");return}
        queued.append(item);onStatus?("正在追加消息…");pump()
    }
    // Only the active turn ID is used as a steer precondition. If the turn finished
    // in the same instant and the server explicitly rejected the steer, start it as the next turn.
    private func pump() {
        guard ready,!closed,!stopping,let threadID else{return}
        if let turnID {
            while !queued.isEmpty {
                let item = queued.removeFirst();inFlightSteers += 1
                request("turn/steer",["threadId":threadID,"expectedTurnId":turnID,"input":item.wire,"clientUserMessageId":item.id.uuidString]){[weak self] result,error in
                    guard let self,!self.closed else{return}
                    self.inFlightSteers = max(0,self.inFlightSteers-1)
                    if let error {
                        let lower = error.lowercased()
                        let rejectedBecauseEnded = lower.contains("no active turn") || lower.contains("not active") || lower.contains("turn has completed") || lower.contains("turn mismatch") || lower.contains("expected turn") || lower.contains("active turn id")
                        if rejectedBecauseEnded {
                            self.queued.insert(item,at:0)
                            if self.turnID == turnID {self.completedTurns.insert(turnID);self.turnID = nil;self.starting = false}
                        } else {self.onError?("追加消息未确认："+error+"。原消息已保留。")}
                    } else {self.onStatus?("继续执行中…")}
                    self.pump()
                }
            }
        } else if !starting && inFlightSteers == 0 {
            if !queued.isEmpty {
                let item = queued.removeFirst();starting = true;startedAny = true;onTurnStart?();onStatus?("正在思考…")
                var params:[String:Any] = ["threadId":threadID,"input":item.wire,"clientUserMessageId":item.id.uuidString,"cwd":folder,"effort":CodoriDefaults.effort,"sandboxPolicy":["type":"workspaceWrite","writableRoots":[folder],"networkAccess":false,"excludeTmpdirEnvVar":false,"excludeSlashTmp":false],"approvalPolicy":"on-request"]
                if let model {params["model"] = model}
                request("turn/start",params){[weak self] result,error in
                    guard let self,!self.closed else{return}
                    self.starting = false
                    if let error {self.onError?("Codex 执行失败："+error);self.finish();return}
                    if let t = result?["turn"] as? [String:Any],let id = t["id"] as? String {self.markTurnStarted(id)}
                    else if self.turnID == nil {self.onError?("Codex 未返回当前执行 ID。");self.finish()}
                }
            } else if startedAny {finish()}
        }
    }
    private func markTurnStarted(_ id:String) {
        if completedTurns.contains(id){return}
        let changed = turnID != id
        turnID = id;starting = false
        if changed {onStatus?("正在思考…")}
        pump()
    }
    private func request(_ method:String,_ params:[String:Any],reply:@escaping ([String:Any]?,String?)->Void) {
        guard !closed else{return}
        requestID += 1;let id = requestID;callbacks[id] = reply
        if !write(["id":id,"method":method,"params":params]){callbacks.removeValue(forKey:id)?(nil,"无法写入 Codex 连接")}
    }
    @discardableResult private func write(_ payload:[String:Any])->Bool {
        guard !closed,var data = try? JSONSerialization.data(withJSONObject:payload) else{return false}
        data.append(10)
        do {try input.fileHandleForWriting.write(contentsOf:data);return true}catch{return false}
    }
    private func receive(_ line:Data) {
        guard !closed,let object = try? JSONSerialization.jsonObject(with:line) as? [String:Any] else{return}
        if let method = object["method"] as? String {
            let params = object["params"] as? [String:Any] ?? [:]
            if let id = object["id"] {handleRequest(method,params,id:id);return}
            if let eventThread = params["threadId"] as? String,let threadID,eventThread != threadID{return}
            switch method {
            case "thread/started":
                if let thread = params["thread"] as? [String:Any],let id = thread["id"] as? String,threadID == nil {threadID = id;onThread?(id)}
            case "turn/started":
                if let t = params["turn"] as? [String:Any],let id = t["id"] as? String {markTurnStarted(id)}
            case "item/agentMessage/delta":
                if let id = params["itemId"] as? String,let delta = params["delta"] as? String,!delta.isEmpty {onMessage?(id,delta,false)}
            case "item/started","item/completed":
                if let item = params["item"] as? [String:Any] {
                    let kind = item["type"] as? String ?? ""
                    if kind == "agentMessage",let id = item["id"] as? String,let text = item["text"] as? String,!text.isEmpty {
                        onMessage?(id,text,true)
                    } else if kind == "imageGeneration",method == "item/completed",let id = item["id"] as? String {
                        if let image = ChatImageStore.generatedImage(item) {onImage?(id,image)}
                        else if item["status"] as? String == "completed" || item["status"] as? String == "success" {onMessage?(id,"图片已生成，但当前客户端未收到可读取的图像文件。",true)}
                    } else if kind != "userMessage" {
                        let type = method == "item/started" ? "item.started":"item.completed"
                        if let feedback = ToolFeedback.fromAppServer(eventType:type,item:item){onTool?(feedback)}
                    }
                }
            case "item/commandExecution/outputDelta","item/fileChange/outputDelta","item/mcpToolCall/progress":
                if let id = params["itemId"] as? String,let text = (params["delta"] as? String) ?? (params["message"] as? String) {onToolDelta?(id,text)}
            case "model/rerouted":
                if let actual = params["toModel"] as? String {onActualModel?(actual)}
            case "turn/completed":
                guard let turn = params["turn"] as? [String:Any],let tid = turn["id"] as? String else{return}
                if let current = turnID,current != tid{return}
                completedTurns.insert(tid);turnID = nil;starting = false
                let state = turn["status"] as? String
                if state == "failed",let error = turn["error"] as? [String:Any],let message = error["message"] as? String {onError?(message)}
                if stopping || state == "interrupted" {onError?("已停止本次任务。");finish();return}
                pump()
            case "error":
                if params["willRetry"] as? Bool == true {onStatus?("正在重试…");return}
                if let error = params["error"] as? [String:Any],let message = error["message"] as? String {onError?(message)}
            default:break
            }
        } else if let id = object["id"] as? Int,let cb = callbacks.removeValue(forKey:id) {
            let error = (object["error"] as? [String:Any])?["message"] as? String
            cb(object["result"] as? [String:Any],error)
        }
    }
    private func handleRequest(_ method:String,_ params:[String:Any],id:Any) {
        // Never silently accept an approval request, for any session.
        if method == "item/commandExecution/requestApproval" || method == "item/fileChange/requestApproval" {
            let title = method.contains("commandExecution") ? "批准执行命令？":"批准修改文件？"
            let detail = (params["command"] as? String) ?? (params["reason"] as? String) ?? "Codex 请求明确批准。"
            let aid = UUID()
            let approval = LiveApproval(id:aid,title:title,detail:detail,answer:{[weak self] allow in
                guard let self,!self.closed,self.pendingApprovals.removeValue(forKey:aid) != nil else{return}
                self.write(["id":id,"result":["decision":allow ? "accept":"decline"]])
                self.onApprovalResolved?(aid)
            })
            pendingApprovals[aid] = approval.answer;onApproval?(approval)
        } else {
            // Other interactive RPCs are not implemented in V1. Return a real rejection,
            // not a fabricated answer or authentication token.
            write(["id":id,"error":["code":-32601,"message":"Codori does not implement this interactive request"]])
            onError?("Codex 请求了尚未支持的交互（"+method+"）。没有自动批准或代填。")
        }
    }
    func stop() {
        guard !closed else{return}
        stopping = true;queued.removeAll();onStatus?("正在停止…")
        if let threadID,let turnID {
            request("turn/interrupt",["threadId":threadID,"turnId":turnID]){[weak self] _,error in
                if let self,let error {self.onError?("停止请求失败："+error);self.finish()}
            }
        } else {onError?("已停止本次任务。");finish()}
    }
    private func processEnded(code:Int32,stderr:String) {
        guard !closed else{return}
        onError?("Codex 连接已结束（退出码 "+String(code)+"）。未完成的消息已保留。")
        finish()
    }
    private func finish() {
        guard !closed else{return}
        closed = true;startupTimer?.cancel();callbacks.removeAll()
        for id in pendingApprovals.keys {onApprovalResolved?(id)}
        pendingApprovals.removeAll()
        try? input.fileHandleForWriting.close()
        if process.isRunning {process.terminate()}
        onFinish?()
    }
}
