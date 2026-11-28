import SwiftUI
import UniNativeCore

struct NapaOverlayFrame<Content: View>: View {
    @Environment(\.napa) private var style
    let title: String
    let size: CGSize
    let topRight: Bool
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Color(hex: 0x061022).opacity(0.22).onTapGesture(perform: close).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(title).font(.system(size: 20, weight: .bold))
                    Spacer()
                    Button(topRight ? "关闭" : "完成", action: close)
                        .buttonStyle(NapaButtonStyle(height: 34))
                        .keyboardShortcut(.cancelAction)
                }
                ScrollView {
                    content.frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(19)
            .frame(width: min(topRight ? 560 : 620, size.width - 44),
                   height: min(topRight ? 512 : 615, size.height - (topRight ? 94 : 70)))
            .napaGlass(.overlay, radius: topRight ? 28 : 35)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: topRight ? .topTrailing : .center)
            .padding(.top, topRight ? 72 : 0).padding(.trailing, topRight ? 22 : 0)
        }
        .accessibilityAddTraits(.isModal)
    }
}

struct NapaPreferences: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    @Binding var theme: NapaTheme
    @Binding var glass: Double
    @Binding var reduceTransparency: Bool
    @Binding var reduceMotion: Bool
    @Binding var sound: Bool
    @Binding var desktopNotices: Bool
    @Binding var remember: Bool
    @Binding var classic: Bool
    @NapaState private var timeMachine = ClassicUnlock()
    let address: String
    let defaultAddress: String
    let activeAddress: String
    let serverMode: NapaServerMode
    let selectServer: (NapaServerMode) -> Void
    let saveAddress: (String) -> String
    let keychain: (Bool) -> String
    let switchAccount: () -> Void
    let openProfile: (String) -> Void
    let openNetwork: () -> Void
    let openAppearance: () -> Void
    let openPerformance: () -> Void
    @NapaState private var advanced = false
    @NapaState private var server = ""
    @NapaState private var bio = ""
    @NapaState private var status: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("管理账户、外观、提示音与当前状态。").foregroundStyle(style.secondary).font(.system(size: 14))
            if let user = session.user {
                NapaPanelSection("个人资料") {
                    HStack(spacing: 10) {
                        NapaAvatar(value: user.avatar, name: user.name, size: 42)
                        Text(user.name).font(.system(size: 16, weight: .bold))
                        Spacer()
                        Button("用户主页") { openProfile(user.id) }.buttonStyle(NapaButtonStyle(height: 32))
                    }
                    TextField("写一点别人能在你的主页看到的简介", text: $bio, axis: .vertical)
                        .textFieldStyle(.plain).padding(10).napaField(radius: 14)
                    Button("保存简介") { session.saveBio(bio) }.buttonStyle(NapaButtonStyle(height: 32))
                    if let message = session.communityNotice { Text(message).font(.system(size: 13)) }
                }
            }
            NapaPanelSection("外观") {
                if classic {
                    Button("返回 Napa Valley") {
                        classic = false
                        timeMachine.reset()
                    }
                    .buttonStyle(NapaButtonStyle(fill: .primary, height: 32))
                }
                HStack(spacing: 8) {
                    ForEach(NapaTheme.allCases) { mode in
                        Button { theme = mode } label: {
                            Text(mode.name).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(NapaButtonStyle(fill: mode == theme ? .selected : .regular))
                    }
                }
                HStack {
                    Text("液态玻璃效果")
                    Spacer()
                    Text("\(Int(glass * 100))%").monospacedDigit()
                }
                Slider(value: $glass, in: 0...1, step: 0.01)
                    .accessibilityLabel("液态玻璃效果强度")
                    .onChange(of: glass) { _, value in if value > 0.001 { timeMachine.reset() } }
                HStack {
                    Button("透明") { timeMachine.registerTap(slider: glass) }
                        .buttonStyle(.plain)
                    Spacer()
                    Text("更柔和")
                }
                .font(.system(size: 12)).foregroundStyle(style.secondary)
                if timeMachine.revealed && !classic {
                    Button("时光机 · Uni 3 Classic") { classic = true }
                        .buttonStyle(NapaButtonStyle(fill: .selected, height: 32))
                }
                Toggle("减少透明度（关闭时跟随系统）", isOn: $reduceTransparency)
                Toggle("减少动效（关闭时跟随系统）", isOn: $reduceMotion)
                Button("高级外观", action: openAppearance).buttonStyle(NapaButtonStyle(height: 32))
            }
            NapaPanelSection("消息与通知") {
                Toggle("播放消息提示音", isOn: $sound)
                Toggle("应用在后台时发送系统通知", isOn: $desktopNotices)
            }
            NapaPanelSection("网络与状态") {
                NapaServerSwitch(mode: serverMode, address: activeAddress, select: selectServer)
                    .disabled(session.isSigningIn || session.isSending)
                if session.user != nil {
                    Text("切换服务会退出当前会话。").font(.system(size: 13)).foregroundStyle(style.secondary)
                }
                AuroraConnectionIndicator(session: session, open: openNetwork)
                Button("高级网络诊断", action: openNetwork).buttonStyle(NapaButtonStyle(height: 32))
            }
            NapaPanelSection("账号操作") {
                Toggle("登录成功后将密码存入 Mac 钥匙串", isOn: $remember)
                HStack {
                    if session.user == nil {
                        Button("填充已保存密码") { status = keychain(false) }.buttonStyle(NapaButtonStyle(height: 32))
                    }
                    Button("移除已保存密码") { status = keychain(true) }.buttonStyle(NapaButtonStyle(height: 32))
                    Button("切换用户", action: switchAccount).buttonStyle(NapaButtonStyle(height: 32))
                }
                if let status { Text(status).font(.system(size: 13)).foregroundStyle(style.secondary) }
            }
            NapaPanelSection("高级设置") {
                Button("性能诊断工作台", action: openPerformance).buttonStyle(NapaButtonStyle(height: 32))
                DisclosureGroup("自定义服务器", isExpanded: $advanced) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("留空使用默认服务", text: $server).textFieldStyle(.plain).padding(10).napaField(radius: 14)
                        Text("当前模式的默认地址为 \(defaultAddress)。更改服务器会退出当前账号。")
                            .font(.system(size: 13)).foregroundStyle(style.secondary).textSelection(.enabled)
                        HStack {
                            Button("应用") { status = saveAddress(server) }.buttonStyle(NapaButtonStyle(fill: .selected, height: 32))
                            Button("恢复当前模式默认") { server = ""; status = saveAddress("") }.buttonStyle(NapaButtonStyle(height: 32))
                        }
                    }
                    .padding(.top, 8)
                    .disabled(session.isSigningIn || session.isSending)
                }
            }
        }
        .onAppear { server = address; bio = session.user?.bio ?? "" }
        .onChange(of: address) { _, newAddress in server = newAddress }
    }
}

struct NapaPanelSection<Content: View>: View {
    @Environment(\.napa) private var style
    private let title: String
    private let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .bold))
            content
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.tint.opacity(0.19), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(style.line, lineWidth: 1).allowsHitTesting(false))
    }
}

struct NapaNotifications: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    let open: (String, String) -> Void
    @NapaState private var filter = "全部"

    private var items: [UniNotice] {
        switch filter {
        case "未读": session.notices.filter { !$0.read }
        case "聊天": session.notices.filter { $0.type == "chat_message" }
        case "社区": session.notices.filter { ["forum_comment", "reaction_received", "star_received"].contains($0.type) }
        case "系统": session.notices.filter { ["announcement", "account_restricted", "report_resolved"].contains($0.type) }
        default: session.notices
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(session.unreadNotices > 0 ? "\(session.unreadNotices) 条未读通知" : "所有消息都看完啦。")
                    .font(.system(size: 13)).foregroundStyle(style.secondary)
                Spacer()
                Button("全部已读", action: session.markAllNotificationsRead)
                    .buttonStyle(NapaButtonStyle(height: 32))
                    .disabled(session.unreadNotices == 0)
            }
            HStack(spacing: 7) {
                ForEach(["全部", "未读", "聊天", "社区", "系统"], id: \.self) { category in
                    Button(category) { filter = category }
                        .buttonStyle(NapaButtonStyle(fill: filter == category ? .selected : .bare, height: 31))
                }
            }
            if items.isEmpty {
                Text("暂无通知").font(.system(size: 14)).foregroundStyle(style.secondary).padding(.vertical, 18)
            }
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).fontWeight(.bold)
                        Text(item.body).font(.system(size: 13)).foregroundStyle(style.secondary)
                        Text(NapaDate.time(item.createdAt)).font(.system(size: 11)).foregroundStyle(style.secondary)
                    }
                    Spacer()
                    if !item.read {
                        Button("标为已读") { session.markNotificationRead(item.id) }
                            .buttonStyle(NapaButtonStyle(height: 29))
                    }
                    if let type = item.targetType, let id = item.targetId,
                       ["chat", "post", "user", "announcement", "bulletin"].contains(type), !id.isEmpty {
                        Button("打开") {
                            if !item.read { session.markNotificationRead(item.id) }
                            open(type, id)
                        }
                        .buttonStyle(NapaButtonStyle(height: 29))
                    }
                }
                .font(.system(size: 15)).padding(11)
                .background(style.opaque, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(item.read ? .clear : style.blue, lineWidth: 1))
            }
        }
    }
}

struct NapaBulletins: View {
    @ObservedObject var session: ChatSession
    var body: some View {
        VStack(spacing: 8) {
            if session.bulletins.isEmpty { Text("暂无公告。").frame(maxWidth: .infinity, alignment: .leading) }
            ForEach(session.bulletins) { item in
                NapaPanelSection(item.title) {
                    Text(item.content).textSelection(.enabled)
                    HStack {
                        Text(NapaDate.time(item.createdAt)).font(.system(size: 12))
                        Spacer()
                        if !item.read {
                            Button("标为已读") { session.readBulletin(item.id) }.buttonStyle(NapaButtonStyle(height: 32))
                        }
                    }
                }
            }
        }
    }
}

struct NapaProfile: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    let openChat: (ChatTarget) -> Void

    var body: some View {
        if let profile = session.loadedProfile {
            VStack(alignment: .leading, spacing: 13) {
                Rectangle().fill(LinearGradient(colors: [style.blue.opacity(0.35), style.tint.opacity(0.7)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(height: 115).clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(alignment: .bottomLeading) {
                        NapaAvatar(value: profile.avatar, name: profile.name, size: 65).offset(x: 17, y: 23)
                    }
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(profile.name).font(.system(size: 26, weight: .bold))
                        Text("★ \(profile.starCount)").font(.system(size: 14)).foregroundStyle(style.secondary)
                    }
                    Spacer()
                    if !profile.isSelf {
                        Button(profile.starredToday ? "今天已点亮" : "点亮 Star") { session.star(profile.id) }
                            .buttonStyle(NapaButtonStyle()).disabled(profile.starredToday)
                        Button("私聊") {
                            if let target = session.privateTarget(for: profile) { openChat(target) }
                        }
                        .buttonStyle(NapaButtonStyle(fill: .selected))
                    }
                }
                .padding(.top, 20)
                NapaPanelSection("个人简介") { Text(profile.bio.isEmpty ? "还没有填写个人简介。" : profile.bio).textSelection(.enabled) }
                if let notice = session.communityNotice { Text(notice).foregroundStyle(style.secondary) }
            }
        } else if let notice = session.communityNotice {
            Text(notice).foregroundStyle(style.danger)
        } else {
            ProgressView("正在载入用户主页…")
        }
    }
}

struct NapaSearch: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    @Binding var query: String
    let open: (SearchResults.Item) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("搜索用户、帖子、消息、公告", text: $query).textFieldStyle(.plain)
                    .padding(10).napaField(radius: 15).onSubmit { session.search(query) }
                Button("搜索") { session.search(query) }.buttonStyle(NapaButtonStyle(fill: .selected))
            }
            if let result = session.searchResults, result.query == query.trimmingCharacters(in: .whitespacesAndNewlines) {
                if result.results.isEmpty { Text("没有找到匹配的内容。").foregroundStyle(style.secondary) }
                ForEach(result.results) { item in
                    NapaPanelSection(item.title) {
                        Text(item.summary).foregroundStyle(style.secondary)
                        if ["post", "user", "chat", "announcement", "bulletin"].contains(item.targetType) {
                            Button("打开") { open(item) }.buttonStyle(NapaButtonStyle(height: 29))
                        }
                    }
                }
            }
        }
    }
}
