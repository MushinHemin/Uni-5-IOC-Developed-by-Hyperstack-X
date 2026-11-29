import AppKit
import SwiftUI
import UniNativeCore
import UniAudioCore
import UniformTypeIdentifiers

struct NapaChat: View {
    @Environment(\.napa) private var style
    @Environment(\.scenePhase) private var phase
    @ObservedObject var session: ChatSession
    let actions: NapaActions
    let size: CGSize
    let requestedMessage: String?
    let callInUse: Bool
    @ObservedObject var voice: UniVoiceSession
    @StateObject private var readAloud = UniMessageSpeech()
    let leave: (NapaPage) -> Void
    @NapaState private var draft = ""
    @NapaState private var lastVisible: String?
    @NapaState private var threadHeight: CGFloat = 0
    @NapaState private var pendingNew = false
    @NapaState private var sortByStars = false
    @NapaState private var anchorBeforeLoading: String?
    @NapaState private var quoted: UniMessage?
    @NapaState private var attachments: [NapaAttachment] = []
    @NapaState private var viewingImage: UniMessage?
    @NapaState private var jumpTarget: String?
    @NapaState private var searchingHistory = false
    @NapaState private var searchRemaining = 0
    @NapaState private var searchNotice: String?
    @NapaState private var confirmingDiscard = false
    @NapaState private var selectingFile = false
    @NapaState private var showingStickers = false
    @NapaState private var attachmentNotice: String?
    @NapaState private var messageMenu: NapaMessageMenu?

    var body: some View {
        let radius = style.corner(min(48, max(36, size.width * 0.0367)))
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar.frame(width: style.classic ? min(BelugaClassic.sidebarWidth, size.width * 0.35) :
                              size.width >= 900 ? max(300, min(420, size.width * 0.2667)) : 230)
                    .background(style.classic ? BelugaClassic.sidebar : Color.clear)
                Rectangle().fill(style.line).frame(width: 1)
                VStack(spacing: 0) {
                    header
                    NapaRule()
                    thread
                    if let typing = session.typingText {
                        Text(typing)
                            .font(.system(size: 13)).foregroundStyle(style.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 22).padding(.bottom, 10)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if let notice = attachmentNotice ?? voice.notice ?? searchNotice ?? session.chatNotice {
                        Text(notice).font(.system(size: 13)).foregroundStyle(style.danger)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 8)
                    }
                    composer.padding([.horizontal, .bottom], 14)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(height: max(0, size.height - 42))
            .clipShape(RoundedRectangle(cornerRadius: radius))
            .napaGlass(.structure, radius: radius)
            NapaFooter(inside: false).padding(.top, 3)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .coordinateSpace(name: "NapaChatMenu")
        .overlay(alignment: .topLeading) { messageMenuLayer }
        .onAppear {
            if let roomID = session.room?.id { draft = session.draft(in: roomID) }
        }
        .onDisappear {
            voice.reset()
            readAloud.stop()
            messageMenu = nil
        }
        .onChange(of: session.room?.id) { _, roomID in
            draft = roomID.map(session.draft(in:)) ?? ""
            pendingNew = false
            quoted = nil
            attachments = []
            viewingImage = nil
            voice.reset()
            readAloud.stop()
            messageMenu = nil
            attachmentNotice = nil
        }
        .onChange(of: phase) { _, _ in markVisibleRead() }
        .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.image], allowsMultipleSelection: true) { selection in
            switch selection {
            case .success(let urls): _ = stageAttachments(urls)
            case .failure(let error): attachmentNotice = error.localizedDescription
            }
        }
        .sheet(item: $viewingImage) { message in
            if let content = message.imageContent { FidelityImageViewer(content: content) }
        }
        .confirmationDialog("放弃这条待确认的发送？", isPresented: $confirmingDiscard) {
            Button("放弃重试", role: .destructive) { session.discardUnconfirmed() }
        } message: {
            Text("如果服务端已收到消息，它仍会显示在会话中。")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(style.classic ? "B" : "U").font(.system(size: 16, weight: .heavy)).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(style.blue, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 5) {
                    Text(style.classic ? "Beluga Chat" : "Uni 5.6 Napa Valley").font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text("\(session.user?.name ?? "") 已加入").font(.system(size: 13)).foregroundStyle(style.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(22)
            NapaRule()
            Button { actions.show(.settings) } label: {
                HStack(spacing: 10) {
                    NapaAvatar(value: session.user?.avatar, name: session.user?.name ?? "")
                    VStack(alignment: .leading, spacing: 3) {
                        Text(session.user?.name ?? "").font(.system(size: 12, weight: .bold))
                        Text("账户与设置").font(.system(size: 12)).foregroundStyle(style.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12).frame(height: 53)
                .napaGlass(.compact, radius: 24)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.top, 4)
            HStack(spacing: 10) {
                metric("在线人数", value: session.people.count)
                metric("历史消息", value: session.messages.count)
            }
            .padding(.horizontal, 22).padding(.top, 29)
            HStack(spacing: 6) {
                sort("名称", stars: false)
                sort("Stars", stars: true)
            }
            .padding(4).napaGlass(.compact, radius: 22)
            .padding(.horizontal, 14).padding(.top, 20)
            ScrollView {
                LazyVStack(spacing: 11) {
                    ForEach(orderedUsers) { user in
                        Button { actions.profile(user.id) } label: {
                            HStack(spacing: 9) {
                                NapaAvatar(value: user.avatar, name: user.name)
                                Text(user.name + (user.id == session.user?.id ? "（我）" : ""))
                                    .font(.system(size: 16)).lineLimit(1)
                                Spacer(minLength: 0)
                                Text("★ \(user.starCount ?? 0)").font(.system(size: 12, weight: .heavy))
                                    .foregroundStyle(Color(hex: 0x9a6d13)).padding(.horizontal, 7)
                                    .background(Color(hex: 0xffd05a).opacity(0.30), in: Capsule())
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("查看用户主页") { actions.profile(user.id) }
                            if let target = session.targets.first(where: { $0.kind == .person && $0.serverID == user.id }) {
                                Button("私聊") { actions.openChat(target) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 14)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(style.tint.opacity(0.045))
    }

    private var orderedUsers: [UniUser] {
        session.people.sorted {
            if sortByStars && $0.starCount != $1.starCount { return ($0.starCount ?? 0) > ($1.starCount ?? 0) }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func metric(_ title: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13)).foregroundStyle(style.secondary)
            Text(String(value)).font(.system(size: 25, weight: .heavy)).foregroundStyle(style.blue)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 69, alignment: .leading)
        .background(style.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.white.opacity(0.26), lineWidth: 1))
    }

    private func sort(_ title: String, stars: Bool) -> some View {
        Button { sortByStars = stars } label: {
            Text(title).font(.system(size: 13, weight: .heavy))
                .foregroundStyle(style.secondary).frame(maxWidth: .infinity, minHeight: 33)
                .background(sortByStars == stars ? style.tint.opacity(0.63) : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                Text(session.room?.name ?? "选择聊天").font(.system(size: 18, weight: .bold))
                    .lineLimit(2)
                Text(session.room?.type == "private" ? "私聊已就绪" : "聊天组已就绪")
                    .foregroundStyle(style.secondary).font(.system(size: 13))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if session.supportsCalls, session.room?.type == "private", let id = session.room?.targetUserId {
                NapaIconButton(icon: "phone", title: "Uni Call 语音通话", showTitle: false) {
                    let partner = session.targets.first { $0.kind == .person && $0.serverID == id }
                    actions.startCall(CallPeer(id: id, displayName: partner?.title ?? session.room?.name ?? "联系人",
                                               avatar: partner?.avatar))
                }
                .disabled(voice.captureInProgress || callInUse)
            }
            NapaToolSet(session: session, actions: actions, labels: size.width > 950, appearance: false)
            NapaIconButton(icon: "back", title: "返回", showTitle: size.width > 900) { leave(.home) }.disabled(session.isSending)
            Button("会话") { leave(.lobby) }.buttonStyle(NapaButtonStyle()).disabled(session.isSending)
            if size.width >= 940 {
                AuroraConnectionIndicator(session: session) { actions.show(.network) }
                    .padding(.horizontal, 10).frame(height: 35).napaGlass(.compact, radius: 16)
            }
        }
        .padding(.horizontal, 22)
        .frame(height: session.room?.type == "private" ? 103 : 79)
    }

    private var thread: some View {
        ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if session.canLoadOlder {
                            Button("加载更早消息") {
                                anchorBeforeLoading = session.messages.first?.id
                                session.loadOlder()
                            }
                            .buttonStyle(NapaButtonStyle(height: 30))
                            .disabled(session.isLoadingOlder)
                            .frame(maxWidth: .infinity)
                        }
                        if session.messages.isEmpty {
                            Text("还没有消息。\n发第一句吧。")
                                .multilineTextAlignment(.center).foregroundStyle(style.secondary)
                                .padding(.top, 34).frame(maxWidth: .infinity)
                        }
                        ForEach(session.messages) { message in
                            messageRow(message)
                                .modifier(AuroraMessageArrival(active: session.latestLiveMessageID == message.id,
                                                               own: message.userId == session.user?.id))
                                .id(message.id)
                        }
                        if let activity = session.roomActivity {
                            Text(activity).font(.system(size: 13)).foregroundStyle(style.secondary)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(style.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                                .frame(maxWidth: .infinity)
                        }
                        Color.clear.frame(height: 1).id("thread-end")
                            .background {
                                GeometryReader { marker in
                                    Color.clear.preference(key: NapaThreadBottom.self, value: marker.frame(in: .named("NapaThread")).maxY)
                                }
                            }
                    }
                    .padding(.horizontal, 22).padding(.vertical, 17)
                }
                .coordinateSpace(name: "NapaThread")
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { threadHeight = $0 }
                .onPreferenceChange(NapaThreadBottom.self) { bottom in
                    let visible = bottom.map { (0...threadHeight + 8).contains($0) } ?? false
                    lastVisible = visible ? session.messages.last?.id : nil
                    if visible {
                        pendingNew = false
                        markVisibleRead()
                    }
                }
                .scrollIndicators(.hidden)
                .defaultScrollAnchorCompatibility(session.messages.count > 3 ? .bottom : .top)
                if pendingNew {
                    Button("新消息") {
                        proxy.scrollTo("thread-end", anchor: .bottom)
                        pendingNew = false
                    }
                    .buttonStyle(NapaButtonStyle(fill: .selected)).padding(17)
                }
            }
            #if UNI_AURORA_BENCH
            .onReceive(NotificationCenter.default.publisher(for: .auroraBenchScroll)) { event in
                guard let top = event.object as? Bool else { return }
                if top, let first = session.messages.first?.id {
                    withAnimation(style.motion.response) { proxy.scrollTo(first, anchor: .top) }
                } else {
                    withAnimation(style.motion.response) { proxy.scrollTo("thread-end", anchor: .bottom) }
                }
            }
            #endif
            .task(id: session.room?.id) {
                if requestedMessage == nil && session.messages.count > 3 {
                    try? await Task.sleep(for: .milliseconds(100))
                    proxy.scrollTo("thread-end", anchor: .bottom)
                }
            }
            .task(id: (session.room?.id ?? "") + (requestedMessage ?? "")) {
                searchingHistory = requestedMessage != nil
                searchRemaining = 5
                searchNotice = nil
                locateRequestedMessage()
            }
            .onChange(of: session.isLoadingOlder) { _, isLoading in
                if !isLoading && searchingHistory { locateRequestedMessage() }
            }
            .onChange(of: jumpTarget) { _, target in
                guard let target else { return }
                withAnimation(style.reduceMotion ? nil : style.motion.response) {
                    proxy.scrollTo(target, anchor: .center)
                }
                jumpTarget = nil
            }
            .onChange(of: session.messages.first?.id) { _, _ in
                if let anchorBeforeLoading, !session.isLoadingOlder {
                    proxy.scrollTo(anchorBeforeLoading, anchor: .top)
                    self.anchorBeforeLoading = nil
                }
            }
            .onChange(of: session.messages.last?.id) { old, next in
                guard next != nil else { return }
                if lastVisible == old || old == nil || session.messages.last?.userId == session.user?.id {
                    proxy.scrollTo("thread-end", anchor: .bottom)
                } else {
                    pendingNew = true
                }
            }
        }
    }

    private func locateRequestedMessage() {
        guard let requestedMessage, session.room != nil, !session.isLoadingOlder else { return }
        if session.hasLoadedMessage(requestedMessage) {
            searchingHistory = false
            jumpTarget = requestedMessage
        } else if searchRemaining > 0 && session.canLoadOlder {
            searchRemaining -= 1
            session.loadOlder()
        } else {
            searchingHistory = false
            searchNotice = "未能定位到这条消息。可以加载更早的会话历史。"
        }
    }

    private static let urlDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private func linkedText(_ plain: String) -> AttributedString {
        var text = AttributedString(plain)
        let matches = Self.urlDetector?.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) ?? []
        for match in matches {
            guard let url = match.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
                  let range = Range(match.range, in: text) else { continue }
            text[range].link = url
        }
        return text
    }

    private func markVisibleRead() {
        guard phase == .active, NSApp.isActive, let last = session.messages.last, lastVisible == last.id else { return }
        session.markRead(through: last)
    }

    private func messageRow(_ message: UniMessage) -> some View {
        let mine = message.userId == session.user?.id
        return HStack(alignment: .bottom, spacing: 8) {
            if mine { Spacer(minLength: 32) } else { avatar(message) }
            bubble(message, mine: mine)
            if mine { avatar(message) } else { Spacer(minLength: 32) }
        }
    }

    private func avatar(_ message: UniMessage) -> some View {
        Button { actions.profile(message.userId) } label: {
            NapaAvatar(value: message.avatar, name: message.displayName ?? message.username, size: 38)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看 \(message.displayName ?? message.username) 的主页")
    }

    private func bubble(_ message: UniMessage, mine: Bool) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: style.corner(24),
                                           bottomLeadingRadius: style.corner(mine ? 24 : 10),
                                           bottomTrailingRadius: style.corner(mine ? 10 : 24),
                                           topTrailingRadius: style.corner(24))
        return VStack(alignment: .leading, spacing: 7) {
            Text("\(message.displayName ?? message.username) · \(NapaDate.time(message.timestamp))")
                .font(.system(size: 12)).foregroundStyle(style.secondary)
            if let content = quotedParts(message.text) {
                Button("引用 " + content.quote) {
                    let matches = session.messages.lazy.filter { $0.id != message.id && quoteHeader(for: $0) == content.quote }
                    let candidates = Array(matches.prefix(2))
                    if candidates.count == 1, let target = candidates.first { jumpTarget = target.id }
                    else { searchNotice = "当前加载历史中找不到唯一的引用原文。" }
                }
                .buttonStyle(.plain).help("定位到原消息")
                .font(.system(size: 12)).foregroundStyle(style.secondary).lineLimit(2)
                .padding(7)
                .background(style.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
            if let path = message.stickerPath {
                AuroraServerImage(path: path, endpoint: session.endpoint, size: 112)
            } else if let content = message.imageContent {
                NapaMessageImage(id: message.id, content: content) { viewingImage = message }
            } else if let content = message.voiceContent {
                Button {
                    voice.togglePlayback(id: message.id, content: content)
                } label: {
                    Label("语音 · \(message.duration ?? 0) 秒", systemImage: voice.playingID == message.id ? "stop.fill" : "play.fill")
                }
                .buttonStyle(NapaButtonStyle(height: 32))
                .accessibilityLabel(voice.playingID == message.id ? "停止播放语音" : "播放语音")
                if voice.playingID == message.id { voicePlaybackControls }
            } else {
                Text(linkedText(quotedParts(message.text)?.body ?? message.text))
                    .font(.system(size: 16)).lineSpacing(4).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if message.recalled != true {
                NapaReactions(message: message, react: { session.react($0, to: message) }) { point in
                    showMessageMenu(.reaction, id: message.id, at: point)
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 11)
        .background {
            if mine {
                shape.fill(LinearGradient(colors: style.sent, startPoint: .top, endPoint: .bottom))
            } else {
                shape.fill(style.received)
            }
        }
        .overlay(shape.strokeBorder(style.line.opacity(0.55), lineWidth: 1).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
        .convergenceTarget(message.id == "aurora:群聊:939" ? "message" : nil)
        .overlay {
            if message.recalled != true {
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .named("NapaChatMenu"))
                    NapaRightClickTarget { point in
                        showMessageMenu(.message, id: message.id,
                                        at: CGPoint(x: frame.minX + point.x, y: frame.minY + point.y))
                    }
                    .accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder private var messageMenuLayer: some View {
        if let menu = messageMenu,
           let message = session.messages.first(where: { $0.id == menu.messageID }), message.recalled != true {
            let recall = session.user.map { message.canRecall(by: $0.id) } ?? false
            let width: CGFloat = menu.kind == .reaction ? 245 : 150
            let rows = menu.kind == .message ? 2 + (message.readAloudText == nil ? 0 : 1) + (recall ? 1 : 0) : 2
            let height: CGFloat = menu.kind == .reaction ? 50 : 12 + CGFloat(rows) * 34
            let origin = menu.origin(in: size, size: CGSize(width: width, height: height))
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { messageMenu = nil }
                    .accessibilityHidden(true)
                Group {
                    if menu.kind == .reaction {
                        HStack(spacing: 5) {
                            ForEach(ChatSession.reactions, id: \.self) { value in
                                NapaReactionChoice(reaction: value) {
                                    messageMenu = nil
                                    session.react(value, to: message)
                                }
                            }
                        }
                        .padding(7)
                    } else {
                        messageMenuItems(menu, message: message, recall: recall)
                            .padding(6)
                    }
                }
                .frame(width: width, height: height, alignment: .topLeading)
                .napaGlass(.overlay, radius: menu.kind == .reaction ? 25 : NapaTokens.controlRadius)
                .napaEntrance(.menu, start: menu.started, anchor: menu.kind == .reaction ? .center : .topLeading,
                              evidenceID: menu.kind == .reaction ? "reaction" : "message-menu")
                .convergenceLifecycle(menu.kind == .reaction ? "reaction" : "message-menu")
                .offset(x: origin.x, y: origin.y)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(menu.kind == .reaction ? "选择 Reaction" : "消息菜单")
            }
            .frame(width: size.width, height: size.height)
            .background { NapaMenuEscape { messageMenu = nil } }
        }
    }

    private func showMessageMenu(_ kind: NapaMessageMenu.Kind, id: String, at point: CGPoint) {
        messageMenu = NapaMessageMenu(kind: kind, messageID: id, source: point)
    }

    @ViewBuilder private func messageMenuItems(_ menu: NapaMessageMenu, message: UniMessage, recall: Bool) -> some View {
        VStack(spacing: 0) {
            if menu.kind == .message {
                NapaMenuRow(title: "引用", icon: "quote.opening") { messageMenu = nil; quoted = message }
                if let text = message.readAloudText {
                    NapaMenuRow(title: "朗读", icon: "speaker.wave.2") { messageMenu = nil; readAloud.speak(text) }
                }
                if recall {
                    NapaMenuRow(title: "撤回", icon: "arrow.uturn.backward") { messageMenu = nil; session.recall(message) }
                }
                NapaMenuRow(title: "消息操作", icon: "ellipsis") {
                    showMessageMenu(.operations, id: message.id, at: menu.source)
                }
            } else {
                NapaMenuRow(title: "复制文字", icon: "doc.on.doc") { messageMenu = nil; copy(message.text) }
                NapaMenuRow(title: "添加 Reaction", icon: "face.smiling") {
                    showMessageMenu(.reaction, id: message.id, at: menu.source)
                }
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let roomID = session.room?.id, session.unconfirmedRoomIDs.contains(roomID) {
                HStack {
                    Text("有一条消息待确认").fontWeight(.medium)
                    Spacer()
                    Button("放弃重试") { confirmingDiscard = true }
                    Button("安全重试") { session.retryUnconfirmed { _ in } }
                }
                .buttonStyle(NapaButtonStyle(height: 24))
                .disabled(session.isSending)
                .font(.system(size: 13)).padding(8).napaField(radius: 10)
            }
            if voice.isRecording {
                recordingControls
            }
            if let clip = voice.clip {
                HStack {
                    Label("语音 · \(clip.seconds) 秒", systemImage: "waveform")
                    Spacer()
                    Button(voice.playingID == "draft" ? "停止试听" : "试听") { voice.preview() }
                    Button("移除语音") { voice.clearClip() }
                }
                .buttonStyle(NapaButtonStyle(height: 24))
                .disabled(session.isSending)
                .font(.system(size: 13)).padding(8).napaField(radius: 10)
                if voice.playingID == "draft" { voicePlaybackControls }
            }
            ForEach(Array(attachments.enumerated()), id: \.offset) { index, attachment in
                HStack {
                    NapaIcon(name: "photo")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("图片已准备好").fontWeight(.bold)
                        Text(attachment.name).lineLimit(1)
                    }
                    Spacer()
                    Button("移除图片") { attachments.remove(at: index) }
                        .buttonStyle(NapaButtonStyle(height: 26)).disabled(session.isSending)
                }
                .font(.system(size: 13)).padding(8).napaField(radius: 10)
            }
            if let quoted {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("引用 \(quoted.displayName ?? quoted.username)").fontWeight(.bold)
                        Text(quoted.text).lineLimit(1)
                    }
                    Spacer()
                    Button("取消引用") { self.quoted = nil }.buttonStyle(NapaButtonStyle(height: 26))
                }
                .font(.system(size: 13)).padding(8).napaField(radius: 10)
            }
            HStack(alignment: .bottom, spacing: 10) {
                NapaMention(users: orderedUsers.filter { $0.id != session.user?.id }) { editDraft(draft + "@\($0) ") }
                Button { selectingFile = true } label: { NapaIcon(name: "photo").frame(width: 40, height: 40) }
                    .buttonStyle(.plain).napaGlass(.compact, radius: 20)
                    .help("添加图片").accessibilityLabel("添加图片").disabled(session.isSending)
                Button {
                    if voice.isRecording { voice.finish() } else { voice.start() }
                } label: {
                    NapaIcon(name: voice.isRecording ? "close" : "voice").frame(width: 40, height: 40)
                }
                .buttonStyle(.plain).foregroundStyle(voice.isRecording ? style.danger : style.ink)
                .napaGlass(.compact, radius: 20)
                .help(voice.isRecording ? "结束录音" : "开始录音")
                .accessibilityLabel(voice.isRecording ? "结束录音" : "开始录音")
                .disabled(session.isSending || voice.clip != nil || voice.isRequesting || (callInUse && !voice.isRecording))
                if size.width > 860 {
                    Button {
                        session.refreshStickers()
                        showingStickers.toggle()
                    } label: { NapaIcon(name: "sticker").frame(width: 40, height: 40) }
                    .buttonStyle(.plain).napaGlass(.compact, radius: 20)
                    .help("表情包").accessibilityLabel("表情包").disabled(session.isSending)
                    .popover(isPresented: $showingStickers, arrowEdge: .bottom) {
                        AuroraStickerPicker(session: session, insertEmoji: { value in
                            editDraft(draft + value)
                            showingStickers = false
                        }, send: { sticker in
                            session.sendSticker(sticker) { result in
                                if case .confirmed = result { showingStickers = false }
                            }
                        })
                    }
                }
                ZStack(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text("输入消息，Enter 发送，Shift+Enter 换行")
                            .font(.system(size: 16)).foregroundStyle(style.placeholder)
                            .padding(.leading, 13).padding(.top, 13).allowsHitTesting(false)
                    }
                    NapaMultiline(text: Binding(get: { draft }, set: editDraft), active: !session.isSending, onSubmit: send, pasteImage: pasteFromClipboard)
                        .padding(.horizontal, 9).padding(.vertical, 8)
                }
                .frame(height: 64).frame(maxWidth: .infinity).napaField(radius: 16)
                Button(action: send) { NapaIcon(name: "send", size: 19).frame(width: 30) }
                    .buttonStyle(NapaButtonStyle(fill: .primary, height: 64, radius: 27))
                    .help("发送").accessibilityLabel("发送")
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled((attachments.isEmpty && voice.clip == nil && draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                              || session.isSending || voice.isRecording || session.room.map { session.unconfirmedRoomIDs.contains($0.id) } == true)
            }
        }
        .padding(13)
        .napaGlass(.composer, radius: 28)
        .dropDestination(for: URL.self) { candidates, _ in
            guard !session.isSending else { return false }
            return stageAttachments(candidates)
        }
    }

    private var recordingControls: some View {
        HStack(spacing: 8) {
            Label(String(format: "%02d:%02d", voice.recordingSeconds / 60, voice.recordingSeconds % 60),
                  systemImage: voice.isPaused ? "pause.circle" : "mic.fill")
                .monospacedDigit().accessibilityLabel("录音时长")
            VelocityWaveform(telemetry: voice.telemetry)
            Spacer(minLength: 0)
            Button(voice.isPaused ? "继续" : "暂停") { voice.pauseOrResume() }
            Button("取消录音") { voice.cancelRecording() }
            Button("完成录音") { voice.finish() }
        }
        .font(.system(size: 13))
        .buttonStyle(NapaButtonStyle(height: 25))
        .padding(8).napaField(radius: 10)
    }

    private var voicePlaybackControls: some View {
        HStack(spacing: 8) {
            VelocityPlayhead(telemetry: voice.telemetry, seek: voice.seek(to:))
            Menu("\(voice.speed.formatted(.number.precision(.fractionLength(0...2))))×") {
                ForEach([Float(0.75), 1, 1.25, 1.5, 2], id: \.self) { rate in
                    Button("\(rate.formatted(.number.precision(.fractionLength(0...2))))×") { voice.selectSpeed(rate) }
                }
            }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("播放速度")
        }
        .font(.system(size: 12))
    }

    private func unavailable(_ icon: String, _ title: String) -> some View {
        NapaIcon(name: icon).foregroundStyle(style.ink.opacity(0.67))
            .frame(width: 40, height: 40).napaGlass(.compact, radius: 20)
            .accessibilityElement().accessibilityLabel("\(title)（本版未开放）")
            .help("\(title) · 本版未开放")
    }

    private func pasteFromClipboard() -> Bool {
        guard !session.isSending else { return false }
        do {
            guard let image = try NapaAttachment(pasteboard: .general, limit: ChatSession.maximumImageBytes) else { return false }
            guard attachments.count < 5 else {
                attachmentNotice = "每次最多准备 5 张图片。"
                return true
            }
            attachments.append(image)
            attachmentNotice = nil
            return true
        } catch {
            attachmentNotice = error.localizedDescription
            return true
        }
    }

    private func stageAttachments(_ urls: [URL]) -> Bool {
        attachmentNotice = nil
        var stagedAny = false
        for url in urls {
            guard attachments.count < 5 else {
                attachmentNotice = "每次最多准备 5 张图片。"
                break
            }
            do {
                attachments.append(try NapaAttachment(url: url, limit: ChatSession.maximumImageBytes))
                stagedAny = true
            } catch {
                attachmentNotice = error.localizedDescription
            }
        }
        return stagedAny
    }

    private func updateDraft(_ text: String) {
        draft = text
        if let roomID = session.room?.id { session.setDraft(text, in: roomID) }
    }

    private func editDraft(_ text: String) {
        updateDraft(text)
        session.updateTyping(for: text)
    }

    private func send() {
        guard !voice.isRecording, !session.isSending else { return }
        if let clip = voice.clip {
            session.sendVoice(clip.data, duration: clip.seconds) { result in
                if case .rejected = result { return }
                voice.clearClip()
            }
            return
        }
        if let attachment = attachments.first {
            attachmentNotice = nil
            session.sendImage(attachment.bytes, mime: attachment.mime) { result in
                if case .rejected = result { return }
                if !attachments.isEmpty { attachments.removeFirst() }
                if case .confirmed = result, !attachments.isEmpty { send() }
            }
            return
        }
        guard !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let content = quoted.map { "> 引用 " + quoteHeader(for: $0) + "\n\n" + draft } ?? draft
        session.send(content) { result in
            if case .rejected = result { return }
            updateDraft("")
            quoted = nil
        }
    }

    private func quoteHeader(for message: UniMessage) -> String {
        let name = (message.displayName ?? message.username).replacingOccurrences(of: ":", with: "：")
        let body = message.imageContent != nil ? "[图片]" : message.voiceContent != nil ? "[语音]" : message.text
        let excerpt = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let preview = excerpt.count > 80 ? String(excerpt.prefix(79)) + "…" : excerpt
        return "\(name): \(preview)"
    }

    private func quotedParts(_ text: String) -> (quote: String, body: String)? {
        let prefix = "> 引用 "
        guard text.hasPrefix(prefix), let end = text.range(of: "\n\n") else { return nil }
        let header = String(text[..<end.lowerBound].dropFirst(prefix.count))
        guard header.contains(": ") else { return nil }
        return (header, String(text[end.upperBound...]))
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

private struct VelocityWaveform: View {
    @Environment(\.napa) private var style
    @ObservedObject var telemetry: VoiceTelemetry

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(telemetry.recordingLevels.enumerated()), id: \.offset) { _, level in
                Capsule().fill(style.blue.opacity(0.7)).frame(width: 2, height: max(2, level * 20))
            }
        }
        .frame(width: 103, height: 22, alignment: .trailing).accessibilityHidden(true)
    }
}

private struct VelocityPlayhead: View {
    @ObservedObject var telemetry: VoiceTelemetry
    let seek: (Double) -> Void

    var body: some View {
        Slider(value: Binding(get: { telemetry.playbackPosition }, set: seek),
               in: 0...max(0.01, telemetry.playbackDuration))
            .frame(width: 110).accessibilityLabel("语音播放进度")
    }
}

private struct AuroraMessageArrival: ViewModifier {
    @Environment(\.napa) private var style
    let active: Bool
    let own: Bool
    @NapaState private var finished = false

    func body(content: Content) -> some View {
        let animating = active && !style.reduceMotion && !finished
        content
            .opacity(animating ? 0.16 : 1)
            .offset(x: animating ? (own ? 12 : -12) : 0, y: animating ? 5 : 0)
            .onAppear {
                if active {
                    withAnimation(style.motion.spring) { finished = true }
                }
            }
    }
}

private struct NapaThreadBottom: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() { value = next }
    }
}

private struct NapaReactions: View {
    @Environment(\.napa) private var style
    let message: UniMessage
    let react: (String) -> Void
    let open: (CGPoint) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(message.reactions ?? []) { item in
                Button("\(item.reaction) \(item.count)") { react(item.reaction) }
                    .font(.system(size: 12)).buttonStyle(.plain)
                    .padding(.horizontal, 7).frame(height: 26)
                    .background(style.blue.opacity(item.mine ? 0.27 : 0.12), in: Capsule())
            }
            GeometryReader { geometry in
                Button {
                    let frame = geometry.frame(in: .named("NapaChatMenu"))
                    open(CGPoint(x: frame.midX, y: frame.midY))
                } label: {
                    Text("＋").font(.system(size: 17)).foregroundStyle(style.secondary.opacity(0.65))
                        .frame(width: 30, height: 27)
                        .background(.white.opacity(0.10), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.43), lineWidth: 1))
                }
                .buttonStyle(.plain).accessibilityLabel("添加 Reaction")
            }
            .frame(width: 30, height: 27)
            .convergenceTarget(message.id == "aurora:群聊:939" ? "reaction" : nil)
        }
    }
}

private struct NapaMention: View {
    let users: [UniUser]
    let insert: (String) -> Void
    @NapaState private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            Text("@").font(.system(size: 16, weight: .bold)).frame(width: 40, height: 40)
        }
        .buttonStyle(.plain).napaGlass(.compact, radius: 20).help("提及在线用户")
        .accessibilityLabel("提及在线用户")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading) {
                if users.isEmpty { Text("暂无可提及用户") }
                ForEach(users) { user in
                    Button(user.name) { insert(user.name); open = false }.buttonStyle(.plain)
                }
            }
            .padding(12)
        }
    }
}

private extension View {
    @ViewBuilder
    func defaultScrollAnchorCompatibility(_ anchor: UnitPoint) -> some View {
        if #available(macOS 15, *) { self.defaultScrollAnchor(anchor, for: .initialOffset) } else { self }
    }
}

enum NapaDate {
    private static let preciseISO: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()
    private static let plainISO = ISO8601DateFormatter()
    private static let clock: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "HH:mm"
        return format
    }()

    static func time(_ value: String) -> String {
        guard let date = preciseISO.date(from: value) ?? plainISO.date(from: value) else { return "" }
        return clock.string(from: date)
    }
}

struct NapaMultiline: NSViewRepresentable {
    @Binding var text: String
    var active: Bool
    var onSubmit: () -> Void
    var pasteImage: () -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let editor = AuroraPasteEditor(frame: .zero)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = editor
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        editor.backgroundColor = .clear
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.font = .systemFont(ofSize: 16)
        editor.textContainerInset = NSSize(width: 0, height: 3)
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.setAccessibilityLabel("输入消息")
        editor.delegate = context.coordinator
        editor.onPasteImage = pasteImage
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = view.documentView as? AuroraPasteEditor else { return }
        editor.onPasteImage = pasteImage
        editor.isEditable = active
        if editor.string != text { editor.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NapaMultiline
        init(_ parent: NapaMultiline) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { parent.text = view.string }
        }
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard commandSelector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText(),
                  NSApp.currentEvent?.modifierFlags.contains(.shift) != true else { return false }
            parent.onSubmit()
            return true
        }
    }
}

private final class AuroraPasteEditor: NSTextView {
    var onPasteImage: (() -> Bool)?
    override func paste(_ sender: Any?) {
        if onPasteImage?() != true { super.paste(sender) }
    }
}

private struct AuroraStickerPicker: View {
    @ObservedObject var session: ChatSession
    let insertEmoji: (String) -> Void
    let send: (UniSticker) -> Void
    @NapaState private var section = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("表情", selection: $section) {
                Text("Emoji").tag(0)
                Text("官方").tag(1)
                Text("我的").tag(2)
            }
            .pickerStyle(.segmented)
            if section == 0 {
                HStack(spacing: 9) {
                    ForEach(["😊", "👍", "🎉", "❤️", "😂", "⭐", "✨"], id: \.self) { item in
                        Button(item) { insertEmoji(item) }.buttonStyle(.plain).font(.system(size: 24))
                    }
                }
            } else if let catalog = session.stickers {
                let stickers = section == 1 ? catalog.official : catalog.personal
                if stickers.isEmpty {
                    Text("这里还没有表情。").font(.system(size: 13))
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52))], spacing: 5) {
                            ForEach(stickers) { sticker in
                                Button { send(sticker) } label: {
                                    AuroraServerImage(path: sticker.url, endpoint: session.endpoint, size: 50)
                                }
                                .buttonStyle(.plain).help(sticker.title)
                                .accessibilityLabel(sticker.title)
                                .disabled(session.isSending)
                            }
                        }
                    }.frame(height: 146)
                }
            } else {
                ProgressView("正在加载表情…")
            }
        }
        .padding(14).frame(width: 295)
    }
}
