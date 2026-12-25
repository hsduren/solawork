import Foundation
import SwiftUI
import AppKit

@MainActor final class ChatStore: ObservableObject {
    @Published var chats:[String:Chat] = [:]
    @Published private(set) var selected = "c1"
    @Published var selectionError:String?
    @Published var drafts:[String:String] = [:]
    @Published var draftImages:[String:[ChatImage]] = [:]
    @Published var imageErrors:[String:String] = [:]
    @Published var status:[String:String] = [:]
    @Published var unread:Set<String> = []
    @Published var persistenceError:String?
    @Published var currentBatches:[String:ToolBatch] = [:]
    @Published var liveRevisions:[String:Int] = [:]
    @Published var approvals:[String:[LiveApproval]] = [:]
    @Published var actualModels:[String:String] = [:]
    private var selectionFile:URL {file.deletingLastPathComponent().appendingPathComponent("selected-contact.json")}
    private var liveSessions:[String:InteractiveCodex] = [:]
    private var liveAgentIDs:[String:[String:UUID]] = [:]
    // Coalesce token packets so Markdown and layout only update once per frame
    // batch. Authoritative completed messages are committed immediately.
    private var pendingLiveText:[String:[String:String]] = [:]
    private var liveFlushTasks:[String:Task<Void,Never>] = [:]
    private var imageEvents:[String:Set<String>] = [:]
    private let interactiveEnabled:Bool
    private var processes:[String:Process] = [:]
    private var activityIDs:[String:[String:UUID]] = [:]
    private var cancelled:Set<String> = []
    private let file:URL
    private let launcherDirectory:URL
    private let modelFor:(String) -> String?
    init(file:URL? = nil,launcherDirectory:URL? = nil,modelFor:@escaping (String) -> String? = {_ in nil},interactive:Bool? = nil) {
        self.interactiveEnabled = interactive ?? (launcherDirectory == nil)
        self.modelFor = modelFor
        let root = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("SolaWork",isDirectory:true)
        self.file = file ?? root.appendingPathComponent("chats.json")
        self.launcherDirectory = launcherDirectory ?? root.appendingPathComponent("Launchers",isDirectory:true)
        if let d = try? Data(contentsOf:self.file), let s = try? JSONDecoder().decode([String:Chat].self,from:d){chats = s}
        else if FileManager.default.fileExists(atPath:self.file.path){persistenceError = "历史记录无法读取，原文件已保留。"}
        var changed=false
        for id in ["c1","c2","c3"] {
            if chats[id] == nil {chats[id]=Chat(folder:launcherDirectory == nil ? "" : NSHomeDirectory());changed=true}
            else if chats[id]?.localID == nil {chats[id]?.localID=UUID();changed=true}
        }
        if changed {save()}
        restoreSelectedContact()
    }
    private func restoreSelectedContact() {
        let ids=["c1","c2","c3"]
        if let data=try? Data(contentsOf:selectionFile),
           let id=try? JSONDecoder().decode(String.self,from:data),ids.contains(id) {
            selected=id
        } else {
            // First upgrade: infer the most recent user interaction, not unrelated background replies.
            let latest=ids.compactMap { id -> (String,Date)? in
                guard let date=chats[id]?.messages.filter({$0.mine}).map(\.date).max() else{return nil}
                return (id,date)
            }.max{$0.1<$1.1}
            selected=latest?.0 ?? "c1"
            persistSelectedContact()
        }
    }
    private func persistSelectedContact() {
        do {
            try FileManager.default.createDirectory(at:selectionFile.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try JSONEncoder().encode(selected).write(to:selectionFile,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:selectionFile.path)
            selectionError=nil
        } catch {selectionError="无法保存上次选中的会话："+error.localizedDescription}
    }
    func save() {
        guard persistenceError == nil else{return}
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try JSONEncoder().encode(chats).write(to:file,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        } catch {persistenceError = "无法保存聊天记录："+error.localizedDescription}
    }
    func canReceiveForward(_ id:String,now:Date=Date())->Bool { return ["c1","c2","c3"].contains(id)
    }
    func select(_ id:String){
        guard ["c1","c2","c3"].contains(id),chats[id] != nil else{return}
        selected=id;unread.remove(id);persistSelectedContact()
    }
    func taskForwardText(source:String,title:String,mode:TaskForwardMode)->String {
        guard let chat=chats[source] else{return ""}
        return TaskForwardPayload.text(chat:chat,sourceTitle:title,reference:nil,includeFolder:false,mode:mode)
    }
    func taskForwardBlocker(source:String,target:String,text:String,sendNow:Bool)->String? {
        guard source != target,chats[source] != nil,chats[target] != nil else{return "请先选择其他助手。"}
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return "转发内容为空。"}
        guard (drafts[target] ?? "").isEmpty,(draftImages[target] ?? []).isEmpty else{return "接手助手已有草稿，请先处理；不会覆盖现有内容。"}
        guard sendNow else{return nil}
        if status[target] != nil {
            return "接手助手正在处理任务，可先放入草稿。"
        }
        return nil
    }
    // Selecting a recipient prepares an editable draft only; sending requires a separate user action.
    func forwardReference(source:String,title:String,target:String)->String {
        let draft=taskForwardText(source:source,title:title,mode:.recent)
        if let error=forwardTask(source:source,target:target,text:draft,sendNow:false){return error}
        return "已准备转发草稿。请检查内容后自行发送。"
    }
    @discardableResult func forwardTask(source:String,target:String,text:String,sendNow:Bool,mode:TaskForwardMode = .full)->String? {
        if let blocker=taskForwardBlocker(source:source,target:target,text:text,sendNow:sendNow){return blocker}
        var wire=text
        if mode == .localReference {
            guard let localID=chats[source]?.localID else{return "找不到本地会话 ID，请重新打开会话。"}
            do {
                let directory=file.deletingLastPathComponent().appendingPathComponent("TaskHandoffs",isDirectory:true)
                let snapshot=try TaskForwardSnapshot.create(root:directory,localID:localID,text:text)
                wire=snapshot.message
            } catch {
                return "本地会话引用保存失败，没有转发："+error.localizedDescription
            }
        }
        drafts[target]=wire
        select(target)
        if sendNow {send(target)}
        return nil
    }
    func openLauncherDirectory() {
        do {try FileManager.default.createDirectory(at:launcherDirectory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700]); NSWorkspace.shared.open(launcherDirectory)}
        catch {persistenceError = "Could not open launcher directory."}
    }
    func chooseFolder(_ id:String) {
        guard status[id] == nil else{return}
        let panel = NSOpenPanel();panel.title = "选择工作目录";panel.canChooseDirectories = true;panel.canChooseFiles = false
        panel.directoryURL = chats[id]?.folder.isEmpty == false ? URL(fileURLWithPath:chats[id]!.folder) : nil
        panel.begin { [weak self] response in
            guard response == .OK,let url = panel.url else{return}
            Task { @MainActor in
                guard let self,self.status[id] == nil else{return}
                // A resumed Codex session retains its original project context. Do not silently switch it.
                if self.chats[id]?.session != nil {
                    let alert = NSAlert();alert.messageText = "切换工作目录需要开始新对话";alert.informativeText = "现有 Codex 会话仍保留；SolaWork 中的当前聊天记录会清空。";alert.addButton(withTitle:"新对话");alert.addButton(withTitle:"取消")
                    guard alert.runModal() == .alertFirstButtonReturn else{return}
                    self.newChat(id)
                }
                self.chats[id]?.folder = url.path;self.save()
            }
        }
    }
    func newChat(_ id:String){guard status[id] == nil else{return};chats[id] = Chat(folder:chats[id]?.folder ?? "");currentBatches[id] = nil;actualModels[id] = nil;save()}
    func append(_ id:String,_ message:ChatMessage){
        // Codex may emit both error and turn.failed with the same text on a single turn.
        if message.error,let last = chats[id]?.messages.last,last.error,last.text == message.text {return}
        chats[id]?.messages.append(message);if !message.mine && selected != id {unread.insert(id)};save()
    }
    private func imageDirectory(_ id:String)->URL {
        file.deletingLastPathComponent().appendingPathComponent("Images",isDirectory:true).appendingPathComponent(id,isDirectory:true)
    }
    func importImages(_ inputs:[ImageImport],id:String) {
        guard chats[id] != nil else{return}

        imageErrors[id] = nil
        for input in inputs {
            guard (draftImages[id]?.count ?? 0)<20 else {imageErrors[id] = "一次最多发送 20 张图片。";break}
            do { draftImages[id,default:[]].append(try ChatImageStore.store(input,in:imageDirectory(id))) }
            catch { imageErrors[id] = "无法读取图片（需有效图片，单张不超过 20 MB）。" }
        }
    }
    func removeDraftImage(_ image:ChatImage,id:String) {

        draftImages[id]?.removeAll{$0.id == image.id}
        // This is a private copy created only for this unsent attachment.
        try? FileManager.default.removeItem(at:image.url)
    }
    func send(_ id:String) {
        sendPayload(id,prompt:(drafts[id] ?? "").trimmingCharacters(in:.whitespacesAndNewlines),images:draftImages[id] ?? [],consumeDraft:true)
    }
    private func sendPayload(_ id:String,prompt:String,images:[ChatImage],consumeDraft:Bool) {
        guard ["c1","c2","c3"].contains(id),let chat = chats[id] else{return}
        guard !prompt.isEmpty || !images.isEmpty else{return}
        if !interactiveEnabled && !images.isEmpty {imageErrors[id] = "图片输入需要交互模式。";return}
        guard images.allSatisfy({FileManager.default.fileExists(atPath:$0.path)}) else {imageErrors[id] = "有图片文件已不存在，请重新添加。";return}
        if interactiveEnabled,let live = liveSessions[id] {
            let message = ChatMessage(mine:true,text:prompt,images:images.isEmpty ? nil:images)
            if consumeDraft {drafts[id] = "";draftImages[id] = [];imageErrors[id] = nil};append(id,message)
            live.submit(LiveInput(id:message.id,text:prompt,images:images));return
        }
        guard status[id] == nil else{return}
        var isDirectory:ObjCBool = false
        guard !chat.folder.isEmpty,FileManager.default.fileExists(atPath:chat.folder,isDirectory:&isDirectory),isDirectory.boolValue else{append(id,.init(mine:false,text:"工作目录不存在，请重新选择。",error:true));return}
        let wrapper = launcherDirectory.appendingPathComponent(id)
        guard FileManager.default.isExecutableFile(atPath:wrapper.path) else{append(id,.init(mine:false,text:"找不到可执行的 "+id+"："+wrapper.path,error:true));return}
        if interactiveEnabled {startInteractive(id,chat:chat,wrapper:wrapper,prompt:prompt,images:images,consumeDraft:consumeDraft);return}
        currentBatches[id] = ToolBatch()
        let p = Process();p.executableURL = wrapper;p.currentDirectoryURL = URL(fileURLWithPath:chat.folder,isDirectory:true);let model = modelFor(id);p.arguments = CLIEvent.arguments(session:chat.session,model:model,effort:model == nil ? nil : CodoriDefaults.effort)
        // Existing launchers isolate profile and authentication. No sandbox/approval override or token copying.
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ["/opt/homebrew/bin","/usr/local/bin","/usr/bin","/bin","/usr/sbin","/sbin",env["PATH"] ?? ""].joined(separator:":")
        p.environment = env
        let out = Pipe(),err = Pipe(),input = Pipe()
        p.standardOutput = out;p.standardError = err;p.standardInput = input
        if consumeDraft {drafts[id] = ""};append(id,.init(mine:true,text:prompt));status[id] = "正在连接…";cancelled.remove(id);processes[id] = p;activityIDs[id] = [:]
        do {try p.run()} catch {processes[id] = nil;status[id] = nil;append(id,.init(mine:false,text:"无法启动 Codex："+error.localizedDescription,error:true));return}
        let errTask = Task.detached(priority:.utility) { () -> String in
            let bytes = err.fileHandleForReading.readDataToEndOfFile()
            return String(decoding:bytes.suffix(10000),as:UTF8.self)
        }
        Task.detached(priority:.userInitiated) { [weak self] in
            var lines = JSONLines(),produced = false,failed = false
            while true {
                let bytes = out.fileHandleForReading.availableData
                for event in lines.receive(bytes,finish:bytes.isEmpty) {
                    if event.message?.isEmpty == false {produced = true};if event.error != nil {failed = true}
                    await self?.handle(event,id:id)
                }
                if bytes.isEmpty {break}
            }
            p.waitUntilExit()
            let stderr = await errTask.value
            await self?.finish(id:id,code:p.terminationStatus,produced:produced,failed:failed,stderr:stderr)
        }
        Task.detached {try? input.fileHandleForWriting.write(contentsOf:Data(prompt.utf8));try? input.fileHandleForWriting.close()}
    }
    private func startInteractive(_ id:String,chat:Chat,wrapper:URL,prompt:String,images:[ChatImage],consumeDraft:Bool) {
        let message = ChatMessage(mine:true,text:prompt,images:images.isEmpty ? nil:images)
        if consumeDraft {drafts[id] = "";draftImages[id] = [];imageErrors[id] = nil};append(id,message);status[id] = "正在连接…";currentBatches[id] = ToolBatch();liveAgentIDs[id] = [:]
        let live = InteractiveCodex(launcher:wrapper,folder:chat.folder,model:modelFor(id),previousSession:chat.session)
        liveSessions[id] = live
        live.onThread = {[weak self] thread in
            guard let self else{return};self.chats[id]?.session = thread;self.save()
        }
        live.onStatus = {[weak self] value in self?.status[id] = value}
        live.onTurnStart = {[weak self] in self?.flushLiveMessages(id);self?.currentBatches[id] = ToolBatch();self?.liveAgentIDs[id] = [:];self?.imageEvents[id] = []}
        live.onMessage = {[weak self] item,text,replace in self?.updateLiveMessage(id:id,item:item,text:text,replace:replace)}
        live.onTool = {[weak self] tool in self?.handleActivity(tool,id:id)}
        live.onImage = {[weak self] item,input in
            guard let self,!self.imageEvents[id,default:[]].contains(item) else{return}
            self.imageEvents[id,default:[]].insert(item)
            do {
                let image = try ChatImageStore.store(input,in:self.imageDirectory(id))
                self.append(id,.init(mine:false,text:"",images:[image]))
            } catch {self.append(id,.init(mine:false,text:"图片结果无法读取或超过 20 MB。",error:true))}
        }
        live.onToolDelta = {[weak self] item,delta in
            guard let self else{return};var batch = self.currentBatches[id] ?? ToolBatch();batch.delta(itemID:item,text:delta);self.currentBatches[id] = batch
        }
        live.onError = {[weak self] error in self?.append(id,.init(mine:false,text:error,error:true))}
        live.onActualModel = {[weak self] model in self?.actualModels[id] = model}

        live.onApproval = {[weak self] approval in
            guard let self else{return};self.approvals[id,default:[]].append(approval)
            if self.selected != id {self.unread.insert(id)}
        }
        live.onApprovalResolved = {[weak self] aid in self?.approvals[id]?.removeAll{$0.id == aid}}
        live.onFinish = {[weak self,weak live] in
            guard let self,self.liveSessions[id] === live else{return}
            self.flushLiveMessages(id)
            self.liveSessions[id] = nil;self.status[id] = nil;self.approvals[id] = nil
            var batch = self.currentBatches[id] ?? ToolBatch();batch.end();self.currentBatches[id] = batch
            self.save()
        }
        live.launch(first:LiveInput(id:message.id,text:prompt,images:images))
    }
    func updateLiveMessage(id:String,item:String,text:String,replace:Bool) {
        guard !text.isEmpty else{return}
        if let uuid = liveAgentIDs[id]?[item],let index = chats[id]?.messages.firstIndex(where:{$0.id == uuid}) {
            if replace {
                pendingLiveText[id]?.removeValue(forKey:item)
                if chats[id]?.messages[index].text != text {
                    chats[id]?.messages[index].text = text
                    liveRevisions[id,default:0] += 1
                }
                save()
            } else {
                pendingLiveText[id,default:[:]][item,default:""] += text
                if liveFlushTasks[id] == nil {
                    liveFlushTasks[id] = Task { @MainActor [weak self] in
                        do {try await Task.sleep(nanoseconds:80_000_000)}catch{return}
                        self?.flushLiveMessages(id)
                    }
                }
            }
        } else {
            flushLiveMessages(id)
            let msg = ChatMessage(mine:false,text:text)
            liveAgentIDs[id,default:[:]][item] = msg.id
            append(id,msg)
            liveRevisions[id,default:0] += 1
        }
    }
    private func flushLiveMessages(_ id:String) {
        liveFlushTasks.removeValue(forKey:id)?.cancel()
        guard let updates=pendingLiveText.removeValue(forKey:id),var chat=chats[id] else{return}
        var changed=false
        for (item,text) in updates where !text.isEmpty {
            guard let uuid=liveAgentIDs[id]?[item],let index=chat.messages.firstIndex(where:{$0.id==uuid}) else{continue}
            chat.messages[index].text += text
            changed=true
        }
        if changed {chats[id]=chat;liveRevisions[id,default:0] += 1}
    }
    func handleActivity(_ tool:ToolFeedback,id:String) {
        var batch = currentBatches[id] ?? ToolBatch()
        batch.apply(tool);currentBatches[id] = batch
    }
    func modelLabel(_ id:String)->String {
        return actualModels[id] ?? "Codex CLI · configured model"
    }
    func handle(_ event:CLIEvent,id:String) {
        if let tool = event.activity {handleActivity(tool,id:id)}
        if let thread = event.thread,UUID(uuidString:thread) != nil {chats[id]?.session = thread;save();status[id] = "正在思考…"}
        if let stage = event.progress {status[id] = stage}
        if let message = event.message,!message.isEmpty {append(id,.init(mine:false,text:message));status[id] = "正在处理…"}
        if let error = event.error {append(id,.init(mine:false,text:error,error:true))}
    }
    func finish(id:String,code:Int32,produced:Bool,failed:Bool,stderr:String){
        processes[id] = nil;status[id] = nil
        if let ids = activityIDs.removeValue(forKey:id),let messages = chats[id]?.messages {
            for index in messages.indices where ids.values.contains(messages[index].id) {
                if var feedback = messages[index].activity,feedback.running {
                    feedback.state = "interrupted"
                    chats[id]?.messages[index].activity = feedback
                }
            }
            save()
        }
        var batch = currentBatches[id] ?? ToolBatch();batch.end();currentBatches[id] = batch
        if cancelled.remove(id) != nil {append(id,.init(mine:false,text:"已停止本次任务。",error:true));return}
        if !failed && (code != 0 || !produced) {
            let tail = stderr.trimmingCharacters(in:.whitespacesAndNewlines)
            append(id,.init(mine:false,text:tail.isEmpty ? "Codex 未返回结果（退出码 "+String(code)+"）。" : "Codex 未完成：\n"+tail,error:true))
        }
    }
    func stop(_ id:String) {
        if let live = liveSessions[id] {live.stop();return}
        guard let p = processes[id],p.isRunning else{return};cancelled.insert(id);status[id] = "正在停止…";p.interrupt()
        Task { [weak p] in try? await Task.sleep(nanoseconds:2_000_000_000);if p?.isRunning == true {p?.terminate()} }
    }
}
