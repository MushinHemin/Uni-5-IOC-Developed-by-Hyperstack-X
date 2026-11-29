import SwiftUI
import UniGlassEngine
import UniNativeCore

struct NapaHome: View {
    @Environment(\.napa) private var style
    @Environment(\.napaSize) private var viewport
    @ObservedObject var session: ChatSession
    let actions: NapaActions
    let size: CGSize
    @NapaState private var entered = ContinuousClock.now

    var body: some View {
        VStack(spacing: 0) {
            header
            NapaRule()
            GeometryReader { proxy in
                VStack(spacing: NapaTokens.groupGap) {
                    if style.classic {
                        ScrollView { VStack(spacing: 9) { classicDestinations } }
                    } else if size.width >= 790 {
                        cards
                    } else {
                        ScrollView { VStack(spacing: 12) { destinations(height: 150) } }
                    }
                    status.napaEntrance(.homeCard, start: style.classic ? nil : entered,
                                        delay: NapaTokens.Home.entranceInterval * 3, evidenceID: "home-status")
                }
                .padding(18)
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            NapaRule()
            NapaFooter()
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: windowRadius))
        .napaGlass(.homeStructure, radius: windowRadius)
    }

    private var windowRadius: CGFloat { style.corner(NapaTokens.windowRadius(viewport: viewport.width)) }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(style.classic ? "BELUGA CHAT" : "UNI 5.6 NAPA VALLEY").font(.system(size: 13, weight: .heavy)).tracking(1.1)
                    .foregroundStyle(style.secondary)
                Text("欢迎回来，\(session.user?.name ?? "")")
                    .font(.system(size: style.classic ? 24 : min(52, max(30, viewport.width * 0.05)), weight: .bold))
                    .lineSpacing(-3)
                    .fixedSize(horizontal: false, vertical: true)
                Text("选择你想进入的空间。").font(.system(size: 15)).foregroundStyle(style.secondary)
            }
            .frame(width: size.width * 0.45, alignment: .leading)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                if size.width >= 860 {
                    HStack(spacing: 8) {
                        accountChip
                        NapaToolSet(session: session, actions: actions, labels: true)
                    }
                } else {
                    accountChip
                    NapaToolSet(session: session, actions: actions, labels: false)
                }
                HStack(spacing: 8) {
                    NapaIconButton(icon: "switch", title: "切换用户", showTitle: true, action: actions.switchAccount)
                    if session.user?.isAdmin == true {
                        NapaIconButton(icon: "shield", title: "后台", showTitle: true) { actions.navigate(.admin) }
                    }
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 24)
        .padding(.bottom, 18)
    }

    private var accountChip: some View {
        Button { actions.show(.settings) } label: {
            HStack(spacing: 9) {
                NapaAvatar(value: session.user?.avatar, name: session.user?.name ?? "")
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.user?.name ?? "").lineLimit(1)
                    Text("账户与设置").font(.system(size: 12)).foregroundStyle(style.secondary).fixedSize()
                }
            }
            .frame(maxWidth: 206)
        }
        .buttonStyle(NapaButtonStyle(height: 44, radius: 23, padding: 7))
    }

    private var classicDestinations: some View {
        VStack(spacing: 8) {
            classicLink("聊天", detail: "进入群组、私聊和实时会话。", icon: "chat", page: .lobby)
            classicLink("论坛", detail: "浏览帖子、发布想法、参与评论。", icon: "forum", page: .forum)
            classicLink("我的内容", detail: "管理社区内容与通知偏好。", icon: "workspace", page: .workspace)
        }
    }

    private func classicLink(_ title: String, detail: String, icon: String, page: NapaPage) -> some View {
        Button { actions.navigate(page) } label: {
            HStack(spacing: 14) {
                NapaIcon(name: icon, size: 20).foregroundStyle(style.blue).frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 17, weight: .semibold))
                    Text(detail).font(.system(size: 13)).foregroundStyle(style.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(style.blue)
            }
            .padding(11).frame(minHeight: 61)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .napaGlass(.compact, radius: BelugaClassic.radius)
    }

    private var cards: some View {
        HStack(spacing: NapaTokens.groupGap) { destinations(height: nil) }
            .frame(maxHeight: .infinity)
    }

    @ViewBuilder private func destinations(height: CGFloat?) -> some View {
        destination("聊天", icon: "chat", description: "进入群组、私聊和实时会话。",
                    tags: ["聊天组 \(session.targets.filter { $0.kind == .group }.count)", "在线 \(session.people.count)"],
                    page: .lobby, height: height, index: 0)
        destination("论坛", icon: "forum", description: "浏览帖子、发布想法、参与评论。",
                    tags: [session.forumPosts.isEmpty ? "社区空间" : "帖子 \(session.forumPosts.count)", "实时评论"],
                    page: .forum, height: height, index: 1)
        destination("我的内容", icon: "workspace", description: "管理帖子、评论、收藏、本机草稿与通知偏好。",
                    tags: ["社区工作台", "通知偏好"], page: .workspace, height: height, index: 2)
    }

    private func destination(_ title: String, icon: String, description: String, tags: [String],
                             page: NapaPage, height: CGFloat?, index: Int) -> some View {
        NapaDestination(title: title, icon: icon, note: description, tags: tags,
                        radius: NapaTokens.cardRadius(viewport: viewport.width), compact: height != nil) { actions.navigate(page) }
            .frame(height: height)
            .napaEntrance(.homeCard, start: entered, delay: Double(index) * NapaTokens.Home.entranceInterval,
                          evidenceID: "home-card-\(index)")
            .convergenceTarget(index == 0 ? "home-chat" : nil)
    }

    private var status: some View {
        HStack(spacing: 8) {
            Circle().fill(Color(hex: 0x34c759)).frame(width: 9, height: 9)
            if let milliseconds = session.latencyMilliseconds {
                Text((milliseconds < 150 ? "网络良好 " : "当前延迟 ") + "\(milliseconds)ms")
            } else {
                Text("检测中")
            }
            Text("·")
            Text("已连接")
            Text("·")
            Text(session.user?.isAdmin == true ? "管理员" : "普通用户")
        }
        .font(.system(size: 13, weight: .heavy)).foregroundStyle(style.secondary)
        .padding(.horizontal, 13).frame(height: 38).napaGlass(.compact, radius: 20)
    }
}

private struct NapaDestination: View {
    @Environment(\.napa) private var style
    @Environment(\.napaSize) private var viewport
    @Environment(\.glassRenderer) private var renderer
    let title: String
    let icon: String
    let note: String
    let tags: [String]
    let radius: CGFloat
    let compact: Bool
    let action: () -> Void
    @NapaState private var hover = false
    @NapaState private var measured: [String: CGRect] = [:]
    @NapaState private var stageOrigin = CGPoint.zero

    private var crystalSpace: String { "Crystal-" + icon }
    private func lightInk(for key: String) -> Bool {
        guard style.useOptics, let renderer, let bounds = measured[key] else { return style.dark }
        return renderer.prefersLightInk(at: bounds.offsetBy(dx: stageOrigin.x, dy: stageOrigin.y),
                                        viewport: viewport, dark: style.dark)
    }

    private func ink(for key: String) -> Color {
        guard style.useOptics, renderer != nil else { return key == "text" ? style.ink : style.secondary }
        return Color(hex: lightInk(for: key) ? 0xf5f9ff : 0x0b1c30)
    }
    private func measure(_ key: String) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: CrystalBounds.self, value: [key: proxy.frame(in: .named(crystalSpace))])
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: compact ? 5 : 0) {
                if !compact {
                    badge
                    Spacer(minLength: 9)
                }
                HStack(spacing: 10) {
                    if compact { badge }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title).font(.system(size: NapaTokens.Home.titleSize, weight: .bold))
                        Text(note).font(.system(size: NapaTokens.fieldSize)).lineSpacing(3)
                    }
                    .foregroundStyle(ink(for: "text"))
                    .background(measure("text"))
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    ForEach(tags, id: \.self) { tag in
                        Text(tag).font(.system(size: 12, weight: .heavy))
                            .padding(.horizontal, 10).frame(height: NapaTokens.Home.tagHeight)
                            .foregroundStyle(ink(for: "meta"))
                            .background(NapaTokens.tagFill(dark: style.dark), in: Capsule())
                            .overlay(Capsule().strokeBorder(style.line, lineWidth: 1))
                    }
                }
                .background(measure("meta"))
            }
            .padding(compact ? NapaTokens.groupGap : NapaTokens.Home.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .coordinateSpace(name: crystalSpace)
            .onPreferenceChange(CrystalBounds.self) { measured = $0 }
            .onGeometryChange(for: CGPoint.self, of: { $0.frame(in: .named("NapaStage")).origin }) { stageOrigin = $0 }
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .background {
                NapaCrystalSurface(radius: radius, optics: style.optics, textRect: measured["text"] ?? .zero,
                                   metaRect: measured["meta"] ?? .zero,
                                   textLight: lightInk(for: "text"), metaLight: lightInk(for: "meta"))
                    .animation(style.motion.material, value: style.optics)
            }
            .napaGlass(.lens, radius: radius)
        }
        .buttonStyle(NapaCardInteraction(hover: hover))
        .onHover { hover = $0 }
    }

    private var badge: some View {
        NapaIcon(name: icon, size: 24).foregroundStyle(.white)
            .frame(width: NapaTokens.Home.badge, height: NapaTokens.Home.badge)
            .background(LinearGradient(colors: [style.blue, Color(hex: 0x6aa9ff)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: NapaTokens.Home.badgeRadius))
            .shadow(color: style.blue.opacity(0.23), radius: 12, y: 6)
    }
}

private struct NapaCardInteraction: ButtonStyle {
    @Environment(\.napa) private var style
    let hover: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(style.reduceMotion ? 1 : pressed ? 0.985 : hover ? 1.008 : 1)
            .offset(y: style.reduceMotion || pressed ? 0 : hover ? -3 : 0)
            .animation(style.motion.webLift, value: hover)
            .animation(style.motion.webLift, value: pressed)
    }
}

private struct CrystalBounds: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, next in next }
    }
}

struct NapaToolSet: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    let actions: NapaActions
    var labels: Bool
    var appearance = true

    var body: some View {
        HStack(spacing: 8) {
            if appearance && !style.classic {
                NapaIconButton(icon: style.dark ? "sun" : "moon", title: "切换外观", action: actions.appearance)
            }
            NapaIconButton(icon: "mail", title: "公告信箱", badge: session.bulletins.filter { !$0.read }.count) { actions.show(.bulletins) }
            NapaIconButton(icon: "settings", title: "账户与设置", showTitle: labels) { actions.show(.settings) }
        }
    }
}

struct NapaStage<Header: View, Body: View>: View {
    @Environment(\.napa) private var style
    let size: CGSize
    var headerHeight: CGFloat = 88
    @ViewBuilder let header: Header
    @ViewBuilder let pane: Body

    var body: some View {
        let radius = style.corner(min(48, max(36, size.width * 0.0367)))
        VStack(spacing: 0) {
            header.padding(.horizontal, 19).frame(height: headerHeight)
            NapaRule()
            pane.frame(maxWidth: .infinity, maxHeight: .infinity)
            NapaRule()
            NapaFooter()
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .napaGlass(.structure, radius: radius)
    }
}

struct NapaHeading: View {
    @Environment(\.napa) private var style
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 20, weight: .bold))
            Text(subtitle).font(.system(size: 13)).foregroundStyle(style.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct NapaLobby: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    let actions: NapaActions
    let size: CGSize
    @NapaState private var roomName = ""
    @NapaState private var groupCode = ""

    var body: some View {
        NapaStage(size: size) {
            HStack(spacing: 8) {
                NapaHeading(title: "聊天", subtitle: "\(session.user?.name ?? "")，选择一个聊天组或在线用户")
                NapaToolSet(session: session, actions: actions, labels: size.width > 850)
                NapaIconButton(icon: "home", title: "首页", showTitle: size.width > 850) { actions.navigate(.home) }
                    .convergenceTarget("lobby-home")
                NapaIconButton(icon: "switch", title: "切换用户", showTitle: size.width > 850, action: actions.switchAccount)
                Button("刷新", action: session.refreshLobby).buttonStyle(NapaButtonStyle())
            }
        } pane: {
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("聊天组").font(.system(size: 15, weight: .bold))
                        ForEach(session.targets.filter { $0.kind == .group }) { target in row(target) }
                        createBar
                        if let notice = session.chatNotice {
                            Text(notice).font(.system(size: 13)).foregroundStyle(style.danger)
                        }
                    }
                    .padding(18)
                }
                .frame(width: size.width * 4 / 7)
                NapaRule().frame(width: 1).frame(maxHeight: .infinity)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("在线用户").font(.system(size: 15, weight: .bold))
                        let people = session.targets.filter { $0.kind == .person }
                        if people.isEmpty {
                            Text("暂无其他在线用户").font(.system(size: 13)).foregroundStyle(style.secondary)
                        }
                        ForEach(people) { target in row(target) }
                    }
                    .padding(18)
                }
                .frame(maxWidth: .infinity)
                .background(style.tint.opacity(0.06))
            }
            .overlay {
                if session.isOpening { ProgressView("正在载入会话…").padding(18).napaGlass(.overlay, radius: 22) }
            }
            .disabled(session.isOpening)
        }
    }

    private func row(_ target: ChatTarget) -> some View {
        Button { actions.openChat(target) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    if target.kind == .person { NapaAvatar(value: target.avatar, name: target.title) }
                    Text(target.title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                    Spacer()
                    if target.kind == .person {
                        let stars = session.people.first { $0.id == target.serverID }?.starCount ?? 0
                        Text("★ \(stars)").font(.system(size: 12, weight: .heavy)).foregroundStyle(Color(hex: 0x9a6d13))
                            .padding(.horizontal, 7).background(Color(hex: 0xffd05a).opacity(0.30), in: Capsule())
                    }
                    if target.unread > 0 && target.kind == .person { NapaBadge(text: String(target.unread)) }
                }
                Text((target.detail ?? "") + (target.kind == .group && target.unread > 0 ? " · 未读 \(target.unread)" : ""))
                    .font(.system(size: 13)).foregroundStyle(style.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: target.kind == .group ? 70 : 80, alignment: .leading)
            .background((target.kind == .person && target.unread > 0 ? style.blue : style.tint).opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(
                target.kind == .person && target.unread > 0 ? style.blue.opacity(0.46) : style.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .convergenceTarget(target.serverID == "club-91" ? "group" : nil)
        .contextMenu {
            if target.kind == .person { Button("查看用户主页") { actions.profile(target.serverID) } }
            Button("打开会话") { actions.openChat(target) }
        }
    }

    private var createBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("新聊天组名称", text: $roomName)
                    .textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 38).napaField(radius: 16)
                if session.user?.isAdmin != true {
                    TextField("6 位码", text: $groupCode).textFieldStyle(.plain).padding(.horizontal, 11)
                        .frame(width: 110, height: 38).napaField(radius: 16)
                }
                Button("创建") { session.createGroup(name: roomName, code: groupCode) }
                    .buttonStyle(NapaButtonStyle(fill: .selected, height: 38, radius: 17))
            }
            if session.user?.isAdmin != true {
                Text("普通用户需输入有效 6 位码。").font(.system(size: 12)).foregroundStyle(style.secondary)
            }
        }
        .padding(.top, 2)
    }
}
