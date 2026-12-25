import SwiftUI
import AppKit
struct Friend:Identifiable {
    let id:String,title:String,subtitle:String,icon:String
    let color:Color
    static let all:[Friend] = [
        .init(id:"c1",title:"Workspace 1",subtitle:"Codex CLI",icon:"hammer.fill",color:Color(red:0.26,green:0.54,blue:0.73)),
        .init(id:"c2",title:"Workspace 2",subtitle:"Codex CLI",icon:"megaphone.fill",color:Color(red:0.37,green:0.65,blue:0.46)),
        .init(id:"c3",title:"Workspace 3",subtitle:"Codex CLI",icon:"sparkle.magnifyingglass",color:Color(red:0.68,green:0.46,blue:0.76))
    ]
}
struct Avatar:View {
    let friend:Friend
    var size:CGFloat = 44
    @MainActor static func menuImage(for friend:Friend)->NSImage {
        let renderer=ImageRenderer(content:Avatar(friend:friend,size:20))
        renderer.scale=2
        let image=renderer.nsImage ?? NSImage(systemSymbolName:friend.icon,accessibilityDescription:friend.title) ?? NSImage(size:NSSize(width:20,height:20))
        image.size=NSSize(width:20,height:20)
        image.isTemplate=false
        return image
    }
    var body:some View {
        RoundedRectangle(cornerRadius:size*0.26,style:.continuous).fill(friend.color.gradient)
            .overlay(Image(systemName:friend.icon).font(.system(size:size*0.43,weight:.semibold)).foregroundStyle(.white))
            .frame(width:size,height:size)
    }
}
// Initial positioning is independent of ordinary scrolling once the view is mounted.
struct ConversationInitialAnchor: ViewModifier {
    let hasMessages: Bool
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.defaultScrollAnchor(hasMessages ? .bottom : .top, for: .initialOffset)
                .defaultScrollAnchor(.top, for: .alignment)
        } else {
            content.defaultScrollAnchor(hasMessages ? .bottom : .top)
        }
    }
}
// Keep unchanged rows (and their native text/image views) alive across polling
// and streamed revisions. Only the changed message body is re-evaluated.
struct TranscriptMessageRow: View, Equatable {
    let message: ChatMessage
    let friend: Friend
    let folder: String
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.message == rhs.message && lhs.friend.id == rhs.friend.id && lhs.folder == rhs.folder
    }
    var body: some View {
        let m = message
        HStack(alignment:.top,spacing:9){
            if m.mine {Spacer(minLength:56)}else{Avatar(friend:friend,size:30)}
            VStack(alignment:m.mine ? .trailing:.leading,spacing:5){
                Text(m.date,style:.time).font(.caption2).foregroundStyle(.secondary)
                VStack(alignment:.leading,spacing:8) {
                    if !m.text.isEmpty {
                        if m.mine || m.error {
                            Text(m.text).font(.system(size:14)).textSelection(.enabled).foregroundStyle(m.error ? Color.orange:Color.primary)
                        } else {
                            MarkdownMessage(m.text,folder:folder).foregroundStyle(Color.primary)
                        }
                    }
                    ForEach(m.images ?? []) { image in
                        MarkdownImagePreview(url:image.url,alt:"")
                    }
                }
                    .padding(.horizontal,14).padding(.vertical,11)
                    .background(m.mine ? Color(red:0.38,green:0.74,blue:0.44).opacity(0.18):Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:13))
                if m.mine,let state=m.deliveryState {
                    Text(["queued":"待发送","sending":"发送中…","unconfirmed":"发送未确认","unsent":"未发送"][state] ?? state)
                        .font(.caption2).foregroundStyle(state=="unconfirmed"||state=="unsent" ? Color.orange:Color.secondary)
                }
            }.frame(maxWidth:610,alignment:m.mine ? .trailing:.leading)
            if !m.mine {Spacer(minLength:40)}
        }
    }
}
/// Lazily mount each assistant once. A contact switch only swaps visibility,
/// rather than removing its ScrollView and mounting an empty replacement.
struct StableConversationDeck<Pane:View>: View {
    let selected:String
    let contacts:[String]
    @ViewBuilder let pane:(String)->Pane
    @State private var visited:Set<String> = []
    var body:some View {
        ZStack {
            ForEach(contacts,id:\.self) { id in
                if visited.contains(id) || id==selected {
                    pane(id)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .opacity(id==selected ? 1:0)
                        .zIndex(id==selected ? 1:0)
                        .allowsHitTesting(id==selected)
                        .accessibilityHidden(id != selected)
                }
            }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .clipped()
        .transaction {$0.animation=nil;$0.disablesAnimations=true}
        .onAppear {visited.insert(selected)}
        .onChange(of:selected) {_,id in visited.insert(id)}
    }
}
struct ContentView:View {
    @StateObject var store = ChatStore()
    @State var confirmReset = false
    @State private var forwardNotice:String?
    var friend:Friend {Friend.all.first(where:{$0.id == store.selected}) ?? Friend.all[0]}
    var chat:Chat {store.chats[friend.id] ?? Chat()}
    var body:some View {
        HStack(spacing:0){
            sidebar.frame(width:295)
            Divider()
            VStack(spacing:0){
                header;Divider();transcript
                if let warning = store.persistenceError {Text(warning).font(.caption).foregroundStyle(.orange).padding(6)}
                if let warning = store.selectionError {Text(warning).font(.caption).foregroundStyle(.orange).padding(6)}
                if let notice=forwardNotice {
                    HStack {
                        Text(notice).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button{forwardNotice=nil}label:{Image(systemName:"xmark")}.buttonStyle(.borderless)
                    }.padding(.horizontal,20).padding(.vertical,4)
                }
                Divider();composer
            }.background(Color(nsColor:.windowBackgroundColor))
        }.frame(minWidth:840,minHeight:570)
        .ignoresSafeArea(.container,edges:.top)
        .coordinateSpace(name:"CodoriWindow")
        .alert("清空当前会话？",isPresented:$confirmReset){
            Button("取消",role:.cancel){}
            Button("清空",role:.destructive){store.newChat(friend.id)}
        }message:{Text("只清空当前联系人的 SolaWork 聊天记录，下次发送将开始新的 Codex 会话。其他联系人及原 CLI 会话不受影响。")}
    }
    var sidebar:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Text("我的助手").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button("Choose launcher directory"){store.openLauncherDirectory()}.buttonStyle(.borderless)
            }.padding(.horizontal,18).padding(.top,41).padding(.bottom,4)
            ScrollView {
            VStack(spacing:5){
                ForEach(Friend.all){f in
                    Button{
                        var transaction=Transaction(animation:nil);transaction.disablesAnimations=true
                        withTransaction(transaction){store.select(f.id)}
                    }label:{
                        HStack(spacing:11){
                            Avatar(friend:f)
                            VStack(alignment:.leading,spacing:4){
                                HStack(spacing:5){
                                    Text(f.title).font(.system(size:14,weight:.semibold))
                                }
                                Text(store.status[f.id] ?? store.chats[f.id]?.messages.last?.previewText ?? f.subtitle).font(.system(size:12)).lineLimit(1).foregroundStyle(.secondary)
                            }
                            Spacer(minLength:0)
                            if store.status[f.id] != nil {ProgressView().controlSize(.small)}
                            else if store.unread.contains(f.id){Circle().fill(Color.accentColor).frame(width:8,height:8)}
                        }.padding(10).background(store.selected == f.id ? Color.accentColor.opacity(0.16):Color.clear,in:RoundedRectangle(cornerRadius:12)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("contact-"+f.id)
                }
            }.padding(.horizontal,10)
            }.scrollIndicators(.never)
            Spacer(minLength:0)
        }.background(.ultraThinMaterial)
    }
    var header:some View {
        HStack(spacing:12){
            Avatar(friend:friend,size:38)
            VStack(alignment:.leading,spacing:4){
                HStack(spacing:7){Text(friend.title).font(.headline)}
                Text(store.modelLabel(friend.id)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if store.status[friend.id] != nil {
                Button{store.stop(friend.id)}label:{Image(systemName:"stop.circle").font(.system(size:16))}
                    .help("停止当前任务")
            }
            Button{store.chooseFolder(friend.id)}label:{Image(systemName:"folder")}.help("Choose project folder").disabled(store.status[friend.id] != nil)
            Menu {
                ForEach(Friend.all.filter{$0.id != friend.id && store.canReceiveForward($0.id)}) {target in
                    Button {
                        forwardNotice=store.forwardReference(source:friend.id,title:friend.title,target:target.id)
                    } label: {
                        Label {Text(target.title)} icon:{Image(nsImage:Avatar.menuImage(for:target)).renderingMode(.original)}
                    }
                }
            } label: {
                Image(systemName:"arrowshape.turn.up.right").font(.system(size:16))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("准备转发草稿").accessibilityLabel("准备转发草稿").accessibilityIdentifier("forward-task")
            .disabled(chat.messages.isEmpty)
            Button{confirmReset = true}label:{Image(systemName:"trash").font(.system(size:16))}
                .help("清空会话").accessibilityIdentifier("clear-conversation").disabled(store.status[friend.id] != nil)
        }.buttonStyle(.borderless).padding(.horizontal,20).padding(.vertical,14)
    }
    var transcript:some View {
        StableConversationDeck(selected:store.selected,contacts:Friend.all.map(\.id)) { id in
            if let f=Friend.all.first(where:{$0.id==id}) {transcriptPane(friend:f)}
        }
    }
    private func transcriptPane(friend:Friend)->some View {
        let chat=store.chats[friend.id] ?? Chat()
        let conversationID=friend.id+":"+(chat.localID?.uuidString ?? "")
        return ScrollView{
                VStack(alignment:.leading,spacing:18){
                    if chat.messages.isEmpty {
                        VStack(spacing:12){
                            Avatar(friend:friend,size:68);Text("和 "+friend.title+" 开始对话").font(.title3.weight(.semibold))
                            Text("Configure the trusted CLI launcher, select a project, then send a message.").font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth:.infinity).padding(.top,100)
                    }
                    ForEach(chat.messages.filter{$0.activity == nil}){m in
                        TranscriptMessageRow(message:m,friend:friend,folder:chat.folder).equatable()
                    }
                    if let batch = store.currentBatches[friend.id],!batch.items.isEmpty{
                        HStack(alignment:.top,spacing:9) {
                            Color.clear.frame(width:30,height:1)
                            ToolBatchCard(batch:batch,turnActive:store.status[friend.id] != nil)
                            Spacer(minLength:36)
                        }
                    } else if let s = store.status[friend.id]{
                        HStack(spacing:8){Avatar(friend:friend,size:30);ProgressView().controlSize(.small);Text(s).font(.caption).foregroundStyle(.secondary)}
                    }
                    ForEach(store.approvals[friend.id] ?? []){approval in
                        VStack(alignment:.leading,spacing:8){
                            Text(approval.title).font(.headline)
                            Text(approval.detail).font(.caption).textSelection(.enabled)
                            HStack{Button("拒绝"){approval.answer(false)};Button("允许此次操作"){approval.answer(true)}.buttonStyle(.borderedProminent)}
                        }.padding(12).background(.orange.opacity(0.10),in:RoundedRectangle(cornerRadius:9))
                    }
                    Color.clear.frame(height:1)
                }.padding(22)
                .frame(maxWidth:.infinity,alignment:.topLeading)
                .background(TranscriptBottomPin(request: .init(conversation:conversationID,
                    messageCount:chat.messages.count,liveRevision:store.liveRevisions[friend.id],
                    waiting:store.status[friend.id],
                    batchTotal:store.currentBatches[friend.id]?.total,
                    lastUserMessageID:chat.messages.last(where:{$0.mine})?.id)))
            }
            .modifier(ConversationInitialAnchor(hasMessages: !chat.messages.isEmpty))
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            // The native pin handles initial positioning and real geometry.
            // Keeping this ScrollView mounted removes switch-time blank frames.
            .transaction {$0.animation=nil;$0.disablesAnimations=true}
    }
    var composer:some View {
        let id = friend.id
        return VStack(alignment:.leading,spacing:4) {
            if let images = store.draftImages[id],!images.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing:8) {
                        ForEach(images) { image in
                            DraftImageTile(image:image,remove:{store.removeDraftImage(image,id:id)})
                        }
                    }.padding(.top,6)
                }.scrollIndicators(.never)
            }
            if let error = store.imageErrors[id] {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            MessageComposer(text:Binding(get:{store.drafts[id] ?? ""},set:{store.drafts[id] = $0}),send:{store.send(id)},addImages:{store.importImages($0,id:id)})
                .id(id)
                .frame(height:108)
        }.padding(.horizontal,20).padding(.vertical,13)
    }
}
final class CodoriApplicationDelegate:NSObject,NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification:Notification) {
        // Explicitly refresh the running Dock tile from the compiled Icon Composer fallback.
        // This also corrects an old generic icon cached from an earlier unsigned/resource-less build.
        if let url = Bundle.main.url(forResource:"AppIcon",withExtension:"icns"),
           let icon = NSImage(contentsOf:url),icon.isValid {
            NSApplication.shared.applicationIconImage = icon
            NSApplication.shared.dockTile.display()
        }
    }
}
@main struct CodoriApp:App {
    @NSApplicationDelegateAdaptor(CodoriApplicationDelegate.self) private var delegate
    var body:some Scene {Window("SolaWork",id:"main"){ContentView()}.windowStyle(.hiddenTitleBar).defaultSize(width:1080,height:690)}
}

struct DraftImageTile:View {
    let image:ChatImage
    let remove:()->Void
    @State private var thumbnail:NSImage?
    var body:some View {
        ZStack(alignment:.topTrailing) {
            Group {
                if let thumbnail { Image(nsImage:thumbnail).resizable().scaledToFill() }
                else { RoundedRectangle(cornerRadius:7).fill(.secondary.opacity(0.12)).overlay(Image(systemName:"photo")) }
            }.frame(width:62,height:62).clipShape(RoundedRectangle(cornerRadius:7))
            Button(action:remove) {
                Image(systemName:"xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white,.black.opacity(0.65)).font(.system(size:17))
            }.buttonStyle(.plain).help("移除图片")
        }.help(image.name).accessibilityLabel(image.name)
         .task(id:image.id) {
            let url = image.url
            thumbnail = await Task.detached(priority:.utility){MarkdownImagePreview.thumbnail(url)}.value
         }
    }
}
