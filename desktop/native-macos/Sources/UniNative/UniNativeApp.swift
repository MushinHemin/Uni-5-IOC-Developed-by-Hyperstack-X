import AppKit
import SwiftUI
import UniMotionEngine
import UniNativeCore
import UniCallNative
import UniAudioCore
import UniCacheCore
import UserNotifications

@main
struct UniNativeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var session: ChatSession
    @StateObject private var call: UniCallController
    @StateObject private var voice: UniVoiceSession

    init() {
        let session = ChatSession()
        let voice = UniVoiceSession(maximumBytes: ChatSession.maximumVoiceBytes)
        let call = UniCallController(session: session)
        call.metersVisible = { NSApp.isActive }
        call.canUseMicrophone = { [weak voice] in voice?.captureInProgress == false }
        voice.mayRecord = { [weak call] in call?.isActive == false }
        _session = StateObject(wrappedValue: session)
        _call = StateObject(wrappedValue: call)
        _voice = StateObject(wrappedValue: voice)
    }

    fileprivate static func resourceScope(for session: ChatSession) -> String? {
        guard let origin = session.endpoint?.origin, let accountID = session.user?.id else { return nil }
        return origin + "\u{1f}" + accountID
    }

    var body: some Scene {
        Window("Uni 5.6 Napa Valley", id: "uni-main") {
            NapaWindow(session: session, appDelegate: appDelegate, call: call, voice: voice)
                .frame(minWidth: 720, minHeight: 500)
                .ignoresSafeArea(.container, edges: .top)
                .background(WindowConfiguration())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 740)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Uni 设置…") { NotificationCenter.default.post(name: .uniOpenSettings, object: nil) }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Uni") {
                Button("搜索 Uni…") { NotificationCenter.default.post(name: .uniOpenSearch, object: nil) }
                    .keyboardShortcut("f", modifiers: .command)
            }
        }
        Window("Uni Call", id: "uni-call") {
            StandaloneResonanceCall(call: call)
                .environment(\.napaCacheScope, Self.resourceScope(for: session))
        }
        .defaultSize(width: 390, height: 300)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
    struct NoticeRoute: Equatable {
        let noticeID: String
        let userID: String
        let origin: String
        let type: String
        let target: String
    }

    @Published var pendingNotice: NoticeRoute?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let request = response.notification.request
        let payload = request.content.userInfo
        guard let userID = payload["identity"] as? String, let origin = payload["server"] as? String,
              let type = payload["type"] as? String, let target = payload["target"] as? String else { return }
        let route = NoticeRoute(noticeID: request.identifier, userID: userID, origin: origin, type: type, target: target)
        await MainActor.run {
            pendingNotice = route
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

private extension Notification.Name {
    static let uniOpenSettings = Self("UniNative.openSettings")
    static let uniOpenSearch = Self("UniNative.openSearch")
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
            #if DEBUG || UNI_AURORA_BENCH
            if ProcessInfo.processInfo.environment["UNI_QA_PAGE"] != nil || ProcessInfo.processInfo.environment["UNI_BENCH_ORIGIN"] != nil {
                DispatchQueue.main.async { [weak window] in
                    let narrow = ProcessInfo.processInfo.environment["UNI_QA_PAGE"]?.contains("narrow") == true
                    window?.setContentSize(narrow ? NSSize(width: 960, height: 620) : NSSize(width: 1180, height: 740))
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
    case settings, notices, bulletins, profile, search, network, appearance, performance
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
    let startCall: (CallPeer) -> Void
}

struct NapaWindow: View {
    @ObservedObject var session: ChatSession
    @ObservedObject var appDelegate: AppDelegate
    @ObservedObject var call: UniCallController
    let voice: UniVoiceSession
    @StateObject private var graphics = NapaGraphics.shared
    @StateObject private var connectionWatch = MacConnectionWatch()
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceTransparency) private var systemTransparency
    @Environment(\.accessibilityReduceMotion) private var systemMotion
    @AppStorage("napa-theme") private var theme: NapaTheme = .system
    @AppStorage("uni-resonance-classic") private var classic = false
    @AppStorage("napa-glass") private var glass = 0.5
    @AppStorage("aurora-appearance-v1") private var opticalPreferences = Data()
    @NapaState private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @AppStorage("napa-reduce-transparency") private var reduceTransparency = false
    @AppStorage("napa-reduce-motion") private var reduceMotion = false
    @AppStorage("napa-sound") private var sound = false
    @AppStorage("aurora-system-notifications") private var desktopNotices = false
    @AppStorage("lastServer") private var customServer = ""
    @AppStorage("lastLocalServer") private var lastLocalServer = ""
    @AppStorage("lastPublicServer") private var lastPublicServer = ""
    @AppStorage("lastAccount") private var account = ""
    @AppStorage("napa-remember") private var remember = false
    @NapaState private var password = ""
    @NapaState private var nickname = ""
    @NapaState private var registration = false
    @NapaState private var page: NapaPage = .auth
    @NapaState private var overlay: NapaOverlay?
    @NapaState private var status: String?
    @NapaState private var searchText = ""
    @NapaState private var requestedChatMessage: String?
    @NapaState private var confirmSwitch = false
    @NapaState private var showcaseEditor = false
    @NapaState private var transientTheme: NapaTheme?
    #if UNI_AURORA_BENCH
    @NapaState private var transientAppearance: AuroraAppearance?
    @NapaState private var benchmarkFrames = DisplayIntervals()
    #endif

    private static let defaultAddress = Bundle.main.object(forInfoDictionaryKey: "UniDefaultServer") as? String ?? ""
    private static let defaultLocalAddress = Bundle.main.object(forInfoDictionaryKey: "UniLocalServer") as? String ?? ""
    private var cacheScope: String? { UniNativeApp.resourceScope(for: session) }
    private var resolvedServer: String { customServer.isEmpty ? Self.defaultAddress : customServer }
    private var serverMode: NapaServerMode {
        (try? ServerAddress(resolvedServer))?.isLoopback == true ? .local : .publicService
    }
    private var defaultForMode: String { serverMode == .local ? Self.defaultLocalAddress : Self.defaultAddress }

    private var appearance: Binding<AuroraAppearance> {
        Binding(get: { AuroraAppearance.decode(opticalPreferences) }, set: {
            if let value = try? JSONEncoder().encode($0) { opticalPreferences = value }
        })
    }

    private var chosenTheme: NapaTheme { transientTheme ?? theme }
    private var style: NapaStyle {
        #if UNI_AURORA_BENCH
        let optics = transientAppearance ?? appearance.wrappedValue
        #else
        let optics = appearance.wrappedValue
        #endif
        return NapaStyle(dark: !classic && (chosenTheme.scheme ?? systemScheme) == .dark,
                         reduceTransparency: classic || reduceTransparency || systemTransparency,
                         reduceMotion: reduceMotion || systemMotion, glass: glass, appearance: optics, lowPower: lowPower,
                         classic: classic)
    }
    private var actions: NapaActions {
        NapaActions(appearance: toggleTheme, show: show, switchAccount: switchAccount, navigate: navigate,
                    profile: { session.openProfile($0); show(.profile) }, openChat: openChat, openEditor: {
                        showcaseEditor = true
                        navigate(.forum)
                    }, startCall: call.start)
    }

    var body: some View {
        watchedScene
            .onChange(of: account) { _, _ in
                if session.user == nil { session.logOut() }
                password = ""
                status = nil
            }
            .onChange(of: customServer) { _, _ in password = ""; status = nil }
            .confirmationDialog("切换用户", isPresented: $confirmSwitch, titleVisibility: .visible) {
                Button("退出当前账号", role: .destructive) { session.logOut() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("退出后可用其他 Uni 账号登录。")
            }
            .task { await startWindowServices() }
    }

    private var watchedScene: some View {
        notificationScene
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name.uniOpenSettings)) { _ in show(.settings) }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name.uniOpenSearch)) { _ in
                if session.user != nil { show(.search) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in session.willSleep() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in session.didWake() }
    }

    private var notificationScene: some View {
        visualScene
            .onChange(of: max(session.unreadNotices, session.unreadChat)) { _, count in
                NSApp.dockTile.badgeLabel = count > 0 ? (count > 99 ? "99+" : String(count)) : nil
            }
            .onChange(of: desktopNotices) { _, enabled in
                if enabled { Task { await authorizeNotifications() } }
            }
            .onChange(of: session.incomingNotice?.id) { _, _ in
                if let item = session.incomingNotice { notifyInBackground(item) }
            }
            .onChange(of: appDelegate.pendingNotice, initial: true) { _, _ in deliverPendingNotice() }
            .onChange(of: session.user?.id) { _, _ in deliverPendingNotice() }
            .onChange(of: session.targets.count) { _, _ in deliverPendingNotice() }
    }

    private func authorizeNotifications() async {
        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge])) == true
        if !allowed { desktopNotices = false }
    }

    private func deliverPendingNotice() {
        guard let route = appDelegate.pendingNotice, let identity = session.user,
              let endpoint = session.endpoint else { return }
        guard route.userID == identity.id, route.origin == endpoint.origin else {
            appDelegate.pendingNotice = nil
            return
        }
        if route.type == "chat" && session.targets.isEmpty { return }
        appDelegate.pendingNotice = nil
        session.markNotificationRead(route.noticeID)
        if route.target.isEmpty || route.type.isEmpty { show(.notices) }
        else { jump(type: route.type, id: route.target) }
    }

    private func notifyInBackground(_ item: UniNotice) {
        guard desktopNotices, !NSApp.isActive, let identity = session.user, let endpoint = session.endpoint else { return }
        let content = UNMutableNotificationContent()
        content.title = "Uni 5.6 Napa Valley"
        content.body = "收到一条新通知"
        content.userInfo = ["identity": identity.id, "server": endpoint.origin,
                            "type": item.targetType ?? "", "target": item.targetId ?? ""]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: item.id, content: content, trigger: nil),
                                               withCompletionHandler: nil)
    }

    private func startWindowServices() async {
        connectionWatch.start(for: session)
        VelocityMemoryPressure.shared.start()
        #if DEBUG
        await driveVisualFixture()
        #endif
        #if UNI_CONVERGENCE_STUDIO
        let env = ProcessInfo.processInfo.environment
        if let origin = env["UNI_STUDIO_ORIGIN"], let endpoint = try? ServerAddress(origin),
           endpoint.url.host == "127.0.0.1", endpoint.url.scheme == "http",
           let port = endpoint.url.port, port > 1023, port != 3200,
           let path = env["UNI_STUDIO_OUTPUT"],
           let testAccount = env["UNI_STUDIO_ACCOUNT"], !testAccount.isEmpty,
           let testPassword = env["UNI_STUDIO_PASSWORD"], !testPassword.isEmpty {
            let appearance = env["UNI_STUDIO_THEME"] == "dark" ? "dark" : "light"
            let width = max(720, min(1600, Int(env["UNI_STUDIO_WIDTH"] ?? "") ?? 1180))
            let height = max(500, min(1000, Int(env["UNI_STUDIO_HEIGHT"] ?? "") ?? 740))
            transientTheme = appearance == "dark" ? .dark : .light
            customServer = endpoint.origin
            account = ""
            await ConvergenceStudio.shared.run(folder: URL(fileURLWithPath: path), width: width, height: height, theme: appearance) {
                account = testAccount
                try? await Task.sleep(for: .milliseconds(120))
                password = testPassword
                remember = false
            }
        }
        #endif
        #if UNI_AURORA_BENCH
        if AuroraBenchmark.requested {
            transientTheme = .light
            await AuroraBenchmark.run(session: session, frames: benchmarkFrames, navigate: navigate, selectQuality: { quality in
                var options = AuroraAppearance()
                options.quality = quality
                transientAppearance = options
            })
        }
        #endif
    }

    private var visualScene: some View {
        GeometryReader { proxy in
            ZStack {
                if classic { BelugaBackdrop() } else { NapaWallpaper(size: proxy.size) }
                if page == .auth && !style.reduceTransparency {
                    NapaAuthBackdrop(size: proxy.size).transition(.opacity)
                }
                pageContent(proxy.size)
                #if UNI_AURORA_BENCH
                if AuroraBenchmark.requested && page == .chat {
                    DisplayIntervalProbe(benchmarkFrames).frame(width: 1, height: 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                #endif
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
                if let presentation = call.presentation {
                    ResonanceCallPanel(call: call, view: presentation)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 39)
                        .transition(style.motion.callPanel).zIndex(6)
                }
                #if UNI_CONVERGENCE_STUDIO
                StudioClockMarker().zIndex(20)
                #endif
            }
            .coordinateSpace(name: "NapaStage")
            .environment(\.napaSize, proxy.size)
        }
        .environment(\.napa, style)
        .environment(\.glassRenderer, graphics.renderer)
        .environment(\.napaCacheScope, cacheScope)
        .onChange(of: cacheScope) { old, new in
            if let old, old != new { Task { await ImageResources.shared.clear(scope: old) } }
        }
        .task(id: style.useOptics) { if style.useOptics { await graphics.warmUp() } }
        .foregroundStyle(style.ink)
        .animation(style.motion.callResponse, value: call.presentation != nil)
        .preferredColorScheme(classic ? .light : chosenTheme.scheme)
        .onChange(of: session.user?.id) { _, next in
            if next != nil {
                registration = false
                nickname = ""
            }
            navigate(next == nil ? .auth : .home)
        }
        .onChange(of: session.room?.id) { old, next in
            if next != nil { navigate(.chat) }
            else if old != nil && page == .chat { navigate(session.user == nil ? .auth : .lobby) }
        }
        .onChange(of: session.messages.last?.id) { previous, _ in
            guard previous != nil, sound, let last = session.messages.last, last.userId != session.user?.id else { return }
            if NSApp.isActive { NSSound(named: "Tink")?.play() }
        }
    }

    @ViewBuilder private func pageContent(_ size: CGSize) -> some View {
        let stage = classic
            ? CGSize(width: min(size.width - 44, 1120), height: min(size.height - 72, 780))
            : CGSize(width: min(size.width * 0.9, 1720), height: min(size.height * 0.9, 980))
        Group {
            switch page {
            case .auth:
                NapaLogin(account: $account, password: $password, nickname: $nickname, registration: $registration,
                          isBusy: session.isSigningIn, notice: status ?? session.signInNotice,
                          serverMode: serverMode, serverAddress: resolvedServer, selectServer: selectServer,
                          session: session, onSubmit: submit, onModeChange: {
                              status = nil
                              session.clearSignInNotice()
                          }, actions: actions)
            case .home:
                NapaHome(session: session, actions: actions, size: stage)
            case .lobby:
                NapaLobby(session: session, actions: actions, size: stage)
            case .chat:
                NapaChat(session: session, actions: actions, size: stage, requestedMessage: requestedChatMessage,
                         callInUse: call.isActive, voice: voice, leave: leaveChat)
            case .forum:
                NapaForum(session: session, actions: actions, size: stage, startComposer: showcaseEditor)
            case .workspace:
                NapaWorkspace(session: session, actions: actions, size: stage)
            case .admin:
                NapaAdmin(session: session, actions: actions, size: stage)
            }
        }
        .transition(style.motion.page)
    }

    private func navigate(_ next: NapaPage) {
        if page == next { return }
        #if UNI_CONVERGENCE_STUDIO
        ConvergenceStudio.shared.recordState("navigate-" + String(describing: next))
        #endif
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
        guard !classic else { show(.settings); return }
        withAnimation(style.fast) {
            transientTheme = nil
            theme = style.dark ? .light : .dark
        }
    }

    private func switchAccount() {
        if session.user != nil {
            confirmSwitch = true
        } else {
            session.logOut()
            account = ""
            password = ""
            nickname = ""
            registration = false
            status = nil
        }
    }

    private func openChat(_ target: ChatTarget) {
        requestedChatMessage = nil
        withAnimation(style.fast) { overlay = nil }
        if session.selection?.id != target.id || session.room == nil { session.open(target) }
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
                                reduceMotion: $reduceMotion, sound: $sound, desktopNotices: $desktopNotices, remember: $remember,
                                classic: $classic,
                                address: customServer, defaultAddress: defaultForMode, activeAddress: resolvedServer,
                                serverMode: serverMode, selectServer: selectServer, saveAddress: saveAddress,
                                keychain: useKeychain, switchAccount: switchAccount, openProfile: actions.profile, openNetwork: { show(.network) },
                                openAppearance: { show(.appearance) }, openPerformance: { show(.performance) })
            case .notices:
                NapaNotifications(session: session, open: { jump(type: $0, id: $1) })
            case .bulletins:
                NapaBulletins(session: session)
            case .profile:
                NapaProfile(session: session, openChat: openChat)
            case .search:
                NapaSearch(session: session, query: $searchText) { item in
                    jump(type: item.targetType, id: item.targetId, message: item.type == "message" ? item.sourceID : nil)
                }
            case .network:
                AuroraNetworkPanel(session: session, address: resolvedServer)
            case .appearance:
                AuroraAppearancePanel(appearance: appearance)
            case .performance:
                VelocityStudio(session: session, appearance: appearance)
            }
        }
        .transition(style.motion.popup)
    }

    private func overlayTitle(_ panel: NapaOverlay) -> String {
        switch panel {
        case .network: "高级网络诊断"
        case .appearance: "高级外观"
        case .performance: "Uni Performance Studio"
        case .settings: "账户与设置"
        case .notices: "通知"
        case .bulletins: "公告信箱"
        case .profile: "用户主页"
        case .search: "全局搜索"
        }
    }

    private func selectServer(_ mode: NapaServerMode) {
        guard mode != serverMode else { return }
        let saved = mode == .local ? lastLocalServer : lastPublicServer
        let fallback = mode == .local ? Self.defaultLocalAddress : Self.defaultAddress
        if let parsed = try? ServerAddress(saved), parsed.isLoopback == (mode == .local) {
            _ = saveAddress(parsed.origin)
        } else {
            _ = saveAddress(fallback)
        }
    }

    private func saveAddress(_ input: String) -> String {
        guard !session.isSigningIn, !session.isSending else { return "请等待当前操作完成后切换服务。" }
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let next = try ServerAddress(value.isEmpty ? defaultForMode : value)
            guard next.origin != resolvedServer else { return "当前服务器已应用。" }
            if serverMode == .local { lastLocalServer = resolvedServer }
            else { lastPublicServer = resolvedServer }
            if next.isLoopback { lastLocalServer = next.origin }
            else { lastPublicServer = next.origin }
            session.logOut()
            password = ""
            status = nil
            customServer = next.origin == Self.defaultAddress ? "" : next.origin
            return "已切换服务器，请重新登录。"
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

    private func jump(type: String, id: String, message: String? = nil) {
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
            if let target = session.targets.first(where: { $0.serverID == peer }) {
                openChat(target)
                requestedChatMessage = message
            } else { show(.notices) }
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
        case "group-light", "group-dark", "group-narrow-dark", "private-light":
            navigate(.lobby)
            try? await Task.sleep(for: .milliseconds(600))
            if let target = session.targets.first(where: { $0.kind == (demo.hasPrefix("private") ? .person : .group) }) {
                openChat(target)
                await wait { session.room != nil }
            }
        case "forum-light", "editor-light":
            showcaseEditor = demo == "editor-light"
            navigate(.forum)
        case "forum-detail-light":
            navigate(.forum)
            await wait { !session.forumPosts.isEmpty }
            if let post = session.forumPosts.first(where: { $0.title == "Napa Valley 交流" }) { session.openPost(post.id) }
        case "appearance-light": show(.appearance)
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
