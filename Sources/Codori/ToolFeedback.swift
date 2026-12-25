import Foundation
import SwiftUI

struct ToolFeedback:Codable,Equatable {
    var itemID:String
    var kind:String
    var title:String
    var detail:String
    var output:String
    var state:String
    var exitCode:Int?
    var running:Bool {state == "running"}
    var compactSummary:String {
        var value = detail.trimmingCharacters(in:.whitespacesAndNewlines)
        if kind == "command_execution" {
            // Show the actual operation rather than the shell wrapper common to every command.
            let pattern = #"^(?:/[^\s]+/)?(?:zsh|bash|sh|fish)\s+-[A-Za-z]*c\s+"#
            if let shell = value.range(of:pattern,options:.regularExpression) {
                value.removeSubrange(shell)
                if let first = value.first, (first == "\"" || first == "'"), value.last == first {
                    value.removeFirst();value.removeLast()
                }
            }
        }
        value = value.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        if value.isEmpty { return title }
        if value.count > 120 { return String(value.prefix(117))+"…" }
        return value
    }
    static func parse(eventType:String,item:[String:Any])->ToolFeedback? {
        guard ["item.started","item.updated","item.completed"].contains(eventType),
              let id = item["id"] as? String,let kind = item["type"] as? String else{return nil}
        var title = "",detail = "",output = "",exit:Int?
        switch kind {
        case "command_execution":
            title = "执行命令"
            detail = item["command"] as? String ?? ""
            output = item["aggregated_output"] as? String ?? item["output"] as? String ?? ""
            exit = item["exit_code"] as? Int
        case "file_change":
            title = "修改文件"
            let changes = (item["changes"] as? [[String:Any]]) ?? []
            detail = changes.compactMap {change in
                guard let path = change["path"] as? String else{return nil}
                return [change["kind"] as? String,path].compactMap{$0}.joined(separator:"  ")
            }.joined(separator:"\n")
        case "mcp_tool_call":
            title = "调用工具"
            detail = [item["server"] as? String,item["tool"] as? String].compactMap{$0}.joined(separator:" / ")
            if let result = item["result"] as? [String:Any],let content = result["content"] as? [[String:Any]] {
                output = content.compactMap{$0["text"] as? String}.joined(separator:"\n")
            }
        case "web_search":
            title = "网络搜索";detail = item["query"] as? String ?? ""
        case "collab_agent_tool_call","agent_tool_call":
            title = "协作任务";detail = item["tool"] as? String ?? ""
        case "todo_list":
            title = "更新任务列表"
            detail = (item["items"] as? [[String:Any]] ?? []).compactMap {v in
                guard let text = v["text"] as? String else{return nil}
                return (v["completed"] as? Bool == true ? "✓ ":"• ")+text
            }.joined(separator:"\n")
        default:return nil
        }
        let failure = item["error"] as? [String:Any]
        if let error = failure?["message"] as? String {output += (output.isEmpty ? "":"\n")+error}
        let reported = item["status"] as? String
        let state:String
        if reported == "failed" || reported == "error" || failure != nil || (exit != nil && exit != 0) {state = "failed"}
        else if eventType == "item.completed" {state = reported == "in_progress" ? "interrupted":"completed"}
        else {state = "running"}
        return .init(itemID:id,kind:kind,title:title,detail:safe(detail,limit:5000),output:safe(output,limit:16000),state:state,exitCode:exit)
    }
    static func fromAppServer(eventType:String,item:[String:Any])->ToolFeedback? {
        var i = item
        let kinds = ["commandExecution":"command_execution","fileChange":"file_change","mcpToolCall":"mcp_tool_call","webSearch":"web_search","collabAgentToolCall":"collab_agent_tool_call","dynamicToolCall":"mcp_tool_call"]
        guard let original = i["type"] as? String,let mapped = kinds[original] else{return nil}
        i["type"] = mapped
        if let output = i["aggregatedOutput"] {i["aggregated_output"] = output}
        if let exit = i["exitCode"] {i["exit_code"] = exit}
        if i["status"] as? String == "inProgress" {i["status"] = "in_progress"}
        return parse(eventType:eventType,item:i)
    }
    func appendingOutput(_ delta:String)->ToolFeedback {
        var updated = self;updated.output = Self.safe(output+delta,limit:16000);return updated
    }
    private static func safe(_ text:String,limit:Int)->String {
        // Tool output is local; avoid persisting common token/key literals in the chat history.
        var value = text.replacingOccurrences(of:#"(?i)(authorization:\s*bearer\s+|(?:api[_-]?key|access[_-]?token|password)\s*[=:]\s*)[^\s,;]+"#,with:"$1[已隐藏]",options:.regularExpression)
        value = value.replacingOccurrences(of:#"\bsk-[A-Za-z0-9_-]{15,}\b"#,with:"[已隐藏密钥]",options:.regularExpression)
        if value.count > limit {return "…较早输出已省略…\n"+String(value.suffix(limit))}
        return value
    }
    func merged(with new:ToolFeedback)->ToolFeedback{
        var updated = new
        if updated.detail.isEmpty {updated.detail = detail}
        if updated.output.isEmpty {updated.output = output}
        return updated
    }
}

struct ToolFeedbackCard:View {
    let feedback:ToolFeedback
    @State private var expanded:Bool
    init(feedback:ToolFeedback,initiallyExpanded:Bool = false) {
        self.feedback = feedback
        self._expanded = State(initialValue:initiallyExpanded)
    }
    private var stateColor:Color {
        switch feedback.state{case "failed":return .orange;case "completed":return .green;default:return .secondary}
    }
    private var stateText:String {
        switch feedback.state{case "failed":return feedback.exitCode.map{"失败 · exit "+String($0)} ?? "失败";case "completed":return "完成";case "interrupted":return "已中断";default:return "执行中"}
    }
    private var icon:String {
        switch feedback.kind{case "command_execution":return "terminal";case "file_change":return "doc.badge.gearshape";case "web_search":return "magnifyingglass";case "todo_list":return "checklist";default:return "wrench.and.screwdriver"}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:expanded ? 7:0) {
            Button {
                withAnimation(.easeInOut(duration:0.15)){expanded.toggle()}
            }label:{
                HStack(spacing:7) {
                    Image(systemName:expanded ? "chevron.down":"chevron.right")
                        .font(.system(size:9,weight:.semibold)).foregroundStyle(.secondary)
                    Image(systemName:icon).font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                    Text(feedback.title).font(.caption.weight(.medium)).foregroundStyle(.primary)
                    if feedback.running{ProgressView().controlSize(.mini)}
                    else {Image(systemName:feedback.state == "completed" ? "checkmark.circle":"exclamationmark.circle").font(.caption).foregroundStyle(stateColor)}
                    Text(stateText).font(.caption2).foregroundStyle(stateColor)
                    if expanded {Spacer(minLength:0)}
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
             .help(expanded ? "收起执行过程":"展开执行过程")
             .accessibilityLabel((expanded ? "收起":"展开")+feedback.title+"，"+stateText)
             .accessibilityIdentifier("tool-feedback-toggle")
            if expanded {
                if !feedback.detail.isEmpty {
                    Text(feedback.detail).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary)
                        .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }
                if !feedback.output.isEmpty {
                    Text(feedback.output).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary)
                        .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        .padding(7).frame(maxWidth:.infinity,alignment:.leading)
                        .background(Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:5))
                }
                if feedback.detail.isEmpty && feedback.output.isEmpty {
                    Text(feedback.running ? "等待执行结果…":"无额外输出").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }.padding(.horizontal,9).padding(.vertical,7).frame(maxWidth:expanded ? 610:nil,alignment:.leading)
         .background(Color.secondary.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
         .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Color.secondary.opacity(0.13),lineWidth:1))
    }
}

// Keep only current operation details, but cumulative state for every unique tool ID in the turn.
struct ToolBatch:Equatable {
    var items:[ToolFeedback] = []
    private var states:[String:String] = [:]
    var total:Int {states.count}
    var running:Int {states.values.filter{$0 == "running"}.count}
    var failed:Int {states.values.filter{$0 == "failed"}.count}
    var completed:Int {states.values.filter{$0 == "completed"}.count}
    var interrupted:Int {states.values.filter{$0 == "interrupted"}.count}
    var currentSummary:String? {
        (items.last(where:{$0.running}) ?? items.last)?.compactSummary
    }
    mutating func apply(_ tool:ToolFeedback) {
        let old = states[tool.itemID]
        // Duplicates and delayed messages cannot increment the count or resurrect a finished command.
        if let old, old != "running", tool.running {return}
        if let i = items.firstIndex(where:{$0.itemID == tool.itemID}) {
            items[i] = items[i].merged(with:tool)
            states[tool.itemID] = tool.state
            return
        }
        if old != nil {return}
        let wasRunning = running > 0
        states[tool.itemID] = tool.state
        if wasRunning {items.append(tool)}else{items = [tool]}
    }
    mutating func delta(itemID:String,text:String) {
        if let i = items.firstIndex(where:{$0.itemID == itemID}) {items[i] = items[i].appendingOutput(text)}
    }
    mutating func end() {
        for key in states.keys where states[key] == "running" {states[key] = "interrupted"}
        for i in items.indices where items[i].running {items[i].state = "interrupted"}
    }
}
struct ToolBatchCard:View {
    let batch:ToolBatch
    var turnActive:Bool = false
    @State private var expanded = false
    var body:some View {
        VStack(alignment:.leading,spacing:expanded ? 7:0) {
            Button {
                withAnimation(.easeInOut(duration:0.15)){expanded.toggle()}
            }label:{
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:7){
                        Image(systemName:expanded ? "chevron.down":"chevron.right").font(.system(size:9,weight:.semibold))
                        Image(systemName:"terminal").font(.system(size:12,weight:.medium))
                        Text("执行进度").font(.caption.weight(.medium)).foregroundStyle(.primary)
                        if batch.running>0 {
                            ProgressView().controlSize(.mini)
                            Text("运行中 \(batch.running)").font(.caption2)
                        } else if turnActive {
                            ProgressView().controlSize(.mini)
                            Text("处理中").font(.caption2)
                        }
                        if batch.completed>0 {
                            Image(systemName:"checkmark.circle").foregroundStyle(.green)
                            Text("已完成 \(batch.completed)").font(.caption2).foregroundStyle(.green)
                        }
                        if batch.failed>0 {Text("失败 \(batch.failed)").font(.caption2).foregroundStyle(.orange)}
                        if batch.interrupted>0 {Text("中断 \(batch.interrupted)").font(.caption2).foregroundStyle(.secondary)}
                    }
                    if let summary = batch.currentSummary {
                        Text(summary)
                            .font(.system(size:11,design:.monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth:470,alignment:.leading)
                            .padding(.leading,16)
                    }
                }.foregroundStyle(.secondary).contentShape(Rectangle())
            }.buttonStyle(.plain).help(expanded ? "收起执行反馈":"展开执行反馈").accessibilityIdentifier("current-tool-batch")
            if expanded {
                                    if batch.items.count == 1,let tool = batch.items.first {
                        if !tool.detail.isEmpty {Text(tool.detail).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)}
                        if !tool.output.isEmpty {Text(tool.output).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal:false,vertical:true).padding(7).background(Color.secondary.opacity(0.07),in:RoundedRectangle(cornerRadius:5))}
                        if tool.detail.isEmpty && tool.output.isEmpty {Text(tool.running ? "等待结果…":"无额外输出").font(.caption2).foregroundStyle(.secondary)}
                    } else {ForEach(batch.items, id:\.itemID){ tool in ToolFeedbackCard(feedback:tool,initiallyExpanded:true) }}
            }
        }.padding(.horizontal,9).padding(.vertical,7).background(Color.secondary.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
         .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Color.secondary.opacity(0.13),lineWidth:1))
    }
}
