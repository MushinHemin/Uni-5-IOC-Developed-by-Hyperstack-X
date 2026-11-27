import AppKit
import SwiftUI
import UniNativeCore

@main
struct UniNativeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var session = ChatSession()

    var body: some Scene {
        Window("Uni 5.6 Napa Valley", id: "uni-main") {
            NapaWindow(session: session)
                .frame(minWidth: 720, minHeight: 500)
                .ignoresSafeArea(.container, edges: .top)
                .background(WindowConfiguration())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 740)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

private struct WindowConfiguration: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfigurationView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class ConfigurationView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.titlebarAppearsTransparent = true
            window?.titleVisibility = .hidden
            window?.isMovableByWindowBackground = true
            #if DEBUG
            if ProcessInfo.processInfo.environment["UNI_QA_PAGE"] != nil {
                DispatchQueue.main.async { [weak window] in
                    window?.setContentSize(NSSize(width: 1180, height: 740))
                    window?.center()
                    NSApp.activate(ignoringOtherApps: true)
                    window?.makeKeyAndOrderFront(nil)
                }
            }
            #endif
        }
    }
}

enum NapaPage: Hashable { case auth, home, lobby, chat, forum, workspace, admin }
enum NapaOverlay: String, Identifiable {
    case settings, notices, bulletins, profile, search
    var id: String { rawValue }
}

struct NapaActions {
    let appearance: () -> Void
    let show: (NapaOverlay) -> Void
    let switchAccount: () -> Void
    let navigate: (NapaPage) -> Void
    let profile: (String) -> Void
    let openChat: (ChatTarget) -> Void
    let openEditor: () -> Void
}

struct NapaWindow: View {
    @ObservedObject var session: ChatSession
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceTransparency) private var systemTransparency
    @Environment(\.accessibilityReduceMotion) private var systemMotion
    @AppStorage("napa-theme") private var theme: NapaTheme = .system
    @AppStorage("napa-glass") private var glass = 0.5
    @AppStorage("napa-reduce-transparency") private var reduceTransparency = false
    @AppStorage("napa-reduce-motion") private var reduceMotion = false
    @AppStorage("napa-sound") private var sound = false
    @AppStorage("lastServer") private var customServer = ""
    @AppStorage("lastAccount") private var account = ""
    @AppStorage("napa-remember") private var remember = false
    @NapaState private var password = ""
    @NapaState private var nickname = ""
    @NapaState private var registration = false
    @NapaState private var page: NapaPage = .auth
    @NapaState private var overlay: NapaOverlay?
    @NapaState private var status: String?
    @NapaState private var searchText = ""
    @NapaState private var confirmSwitch = false
    @NapaState private var showcaseEditor = false
    @NapaState private var transientTheme: NapaTheme?

    private static let defaultAddress = Bundle.main.object(forInfoDictionaryKey: "UniDefaultServer") as? String ?? ""
    private var resolvedServer: String { customServer.isEmpty ? Self.defaultAddress : customServer }
    private var chosenTheme: NapaTheme { transientTheme ?? theme }
    private var style: NapaStyle {
        NapaStyle(dark: (chosenTheme.scheme ?? systemScheme) == .dark, reduceTransparency: reduceTransparency || systemTransparency,
                  reduceMotion: reduceMotion || systemMotion, glass: glass)
    }
    private var actions: NapaActions {
        NapaActions(appearance: toggleTheme, show: show, switchAccount: switchAccount, navigate: navigate,
                    profile: { session.openProfile($0); show(.profile) }, openChat: openChat, openEditor: {
                        showcaseEditor = true
                        navigate(.forum)
                    })
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                NapaWallpaper(size: proxy.size)
                if page == .auth && !style.reduceTransparency {
                    NapaAuthBackdrop(size: proxy.size).transition(.opacity)
                }
                pageContent(proxy.size)
                if page != .auth {
                    HStack(spacing: 8) {
                        NapaIconButton(icon: "search", title: "全局搜索", bare: true) { show(.search) }
                            .keyboardShortcut("f", modifiers: .command)
                        NapaIconButton(icon: "bell", title: "通知中心", bare: true, badge: session.unreadNotices) { show(.notices) }
                    }
                    .padding(7)
                    .napaGlass(.compact, radius: 22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(16)
                }
                if let overlay { overlays(overlay, size: proxy.size).zIndex(5) }
            }
            .coordinateSpace(name: "NapaStage")
            .environment(\.napaSize, proxy.size)
        }
        .environment(\.napa, style)
        .foregroundStyle(style.ink)
        .preferredColorScheme(chosenTheme.scheme)
        .onChange(of: session.user?.id) { _, next in navigate(next == nil ? .auth : .home) }
        .onChange(of: session.room?.id) { old, next in
            if next != nil { navigate(.chat) }
            else if old != nil && page == .chat { navigate(session.user == nil ? .auth : .lobby) }
        }
        .onChange(of: session.messages.last?.id) { previous, _ in
            guard previous != nil, sound, let last = session.messages.last, last.userId != session.user?.id else { return }
            if NSApp.isActive { NSSound(named: "Tink")?.play() }
        }
        .onChange(of: account) { _, _ in password = ""; status = nil }
        .onChange(of: customServer) { _, _ in password = ""; status = nil }
        .confirmationDialog("切换用户", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("退出当前账号", role: .destructive) { session.logOut() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后可用其他 Uni 账号登录。")
        }
        .task {
            #if DEBUG
            await driveVisualFixture()
            #endif
        }
    }

    @ViewBuilder private func pageContent(_ size: CGSize) -> some View {
        let stage = CGSize(width: min(size.width * 0.9, 1720), height: min(size.height * 0.9, 980))
        Group {
            switch page {
            case .auth:
                NapaLogin(account: $account, password: $password, nickname: $nickname, registration: $registration,
                          isBusy: session.isSigningIn, notice: status ?? session.signInNotice,
                          onSubmit: submit, actions: actions)
            case .home:
                NapaHome(session: session, actions: actions, size: stage)
            case .lobby:
                NapaLobby(session: session, actions: actions, size: stage)
            case .chat:
                NapaChat(session: session, actions: actions, size: stage, leave: leaveChat)
            case .forum:
                NapaForum(session: session, actions: actions, size: stage, startComposer: showcaseEditor)
            case .workspace:
                NapaWorkspace(session: session, actions: actions, size: stage)
            case .admin:
                NapaAdmin(session: session, actions: actions, size: stage)
            }
        }
        .transition(style.reduceMotion ? .identity : .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.95)).combined(with: .offset(y: 25)),
            removal: .opacity.combined(with: .scale(scale: 1.045)).combined(with: .offset(y: -34))))
    }

    private func navigate(_ next: NapaPage) {
        if page == next { return }
        if next != .forum { showcaseEditor = false }
        withAnimation(style.navigate) {
            overlay = nil
            page = next
        }
        switch next {
        case .lobby: session.refreshLobby()
        case .forum: session.refreshForum()
        case .admin: session.refreshAdmin()
        case .home: session.refreshForum()
        default: break
        }
    }

    private func submit() {
        status = nil
        if registration {
            session.register(address: resolvedServer, account: account, password: password, nickname: nickname, remember: remember)
        } else {
            session.logIn(address: resolvedServer, account: account, password: password, remember: remember)
        }
        if session.isSigningIn { password = "" }
    }

    private func show(_ next: NapaOverlay) {
        withAnimation(style.fast) { overlay = next }
        switch next {
        case .notices: session.refreshNotifications()
        case .bulletins: session.refreshBulletins()
        default: break
        }
    }

    private func toggleTheme() {
        withAnimation(style.fast) {
            transientTheme = nil
            theme = style.dark ? .light : .dark
        }
    }

    private func switchAccount() {
        if session.user != nil { confirmSwitch = true } else { account = ""; password = ""; nickname = ""; status = nil }
    }

    private func openChat(_ target: ChatTarget) {
        withAnimation(style.fast) { overlay = nil }
        session.open(target)
    }

    private func leaveChat(_ destination: NapaPage) {
        guard !session.isSending else { return }
        navigate(destination)
        session.leave()
    }

    private func closeOverlay() { withAnimation(style.fast) { overlay = nil } }

    @ViewBuilder private func overlays(_ panel: NapaOverlay, size: CGSize) -> some View {
        NapaOverlayFrame(title: overlayTitle(panel), size: size, topRight: panel == .notices, close: closeOverlay) {
            switch panel {
            case .settings:
                NapaPreferences(session: session, theme: $theme, glass: $glass, reduceTransparency: $reduceTransparency,
                                reduceMotion: $reduceMotion, sound: $sound, remember: $remember,
                                address: customServer, defaultAddress: Self.defaultAddress, saveAddress: saveAddress,
                                keychain: useKeychain, switchAccount: switchAccount, openProfile: actions.profile)
            case .notices:
                NapaNotifications(session: session, open: jump)
            case .bulletins:
                NapaBulletins(session: session)
            case .profile:
                NapaProfile(session: session, openChat: openChat)
            case .search:
                NapaSearch(session: session, query: $searchText, open: jump)
            }
        }
        .transition(style.reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.97)))
    }

    private func overlayTitle(_ panel: NapaOverlay) -> String {
        switch panel {
        case .settings: "账户与设置"
        case .notices: "通知"
        case .bulletins: "公告信箱"
        case .profile: "用户主页"
        case .search: "全局搜索"
        }
    }

    private func saveAddress(_ input: String) -> String {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            customServer = value.isEmpty ? "" : try ServerAddress(value).origin
            if session.user != nil { session.logOut() }
            return "已保存服务器设置。"
        } catch {
            return error.localizedDescription
        }
    }

    private func useKeychain(_ remove: Bool) -> String {
        do {
            let server = try ServerAddress(resolvedServer)
            let name = try ChatSession.normalizedAccount(account)
            if remove {
                try KeychainPasswords.remove(server: server, account: name)
                password = ""
                return "已清除此服务器和账号的密码。"
            }
            let item = try KeychainPasswords.load(server: server, account: name)
            password = item ?? ""
            return item == nil ? "此服务器和账号没有已保存密码。" : "已填充密码。"
        } catch {
            return error.localizedDescription
        }
    }

    private func jump(type: String, id: String) {
        guard !id.isEmpty else { return }
        switch type {
        case "post":
            navigate(.forum)
            closeOverlay()
            session.openPost(id)
        case "user": actions.profile(id)
        case "announcement", "bulletin": show(.bulletins)
        case "chat":
            let peer = id.hasPrefix("dm:") ? id.split(separator: ":").dropFirst().map(String.init).first { $0 != session.user?.id } : id
            if let target = session.targets.first(where: { $0.serverID == peer }) { openChat(target) }
        default: break
        }
    }

    #if DEBUG
    private func driveVisualFixture() async {
        let env = ProcessInfo.processInfo.environment
        guard let demo = env["UNI_QA_PAGE"], let address = env["UNI_QA_ORIGIN"],
              let local = try? ServerAddress(address), local.url.host == "127.0.0.1", local.url.scheme == "http" else { return }
        func wait(_ predicate: () -> Bool) async {
            for _ in 0..<160 where !predicate() { try? await Task.sleep(for: .milliseconds(40)) }
        }
        transientTheme = demo.hasSuffix("dark") ? .dark : .light
        if demo == "register-light" { registration = true; return }
        if demo.hasPrefix("login") { return }
        let admin = demo == "admin-light"
        session.logIn(address: address, account: admin ? "fixture_admin" : "native_alpha",
                      password: admin ? "Local-Fixture-Admin-Password" : "Local-Fixture-Password", remember: false)
        await wait { session.user != nil && !session.targets.isEmpty }
        try? await Task.sleep(for: .milliseconds(600))
        switch demo {
        case "lobby-light": navigate(.lobby)
        case "group-light", "group-dark", "private-light":
            navigate(.lobby)
            try? await Task.sleep(for: .milliseconds(600))
            if let target = session.targets.first(where: { $0.kind == (demo.hasPrefix("private") ? .person : .group) }) {
                openChat(target)
                await wait { session.room != nil }
            }
        case "forum-light", "editor-light":
            showcaseEditor = demo == "editor-light"
            navigate(.forum)
        case "settings-light": show(.settings)
        case "notices-light": show(.notices)
        case "profile-light":
            navigate(.lobby)
            try? await Task.sleep(for: .milliseconds(650))
            if let other = session.people.first(where: { $0.id != session.user?.id }) { actions.profile(other.id) }
        case "admin-light": navigate(.admin)
        case "workspace-light": navigate(.workspace)
        default: break
        }
    }
    #endif
}
