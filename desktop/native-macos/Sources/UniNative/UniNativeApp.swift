import AppKit
import SwiftUI
import UniNativeCore

// Resolve the SwiftUI property wrapper when the SDK also offers a State macro.
private typealias ViewState<Value> = SwiftUI.State<Value>

@main
struct UniNativeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var session = ChatSession()

    var body: some Scene {
        Window("Uni", id: "uni-main") {
            Group {
                if session.user == nil {
                    LoginView(session: session)
                } else {
                    ChatView(session: session)
                }
            }
            .frame(minWidth: 660, minHeight: 480)
        }
        .defaultSize(width: 940, height: 640)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

private struct LoginView: View {
    @ObservedObject var session: ChatSession
    @AppStorage("lastServer") private var address = ""
    @AppStorage("lastAccount") private var account = ""
    @ViewState private var password = ""
    @ViewState private var remember = false
    @ViewState private var keychainNotice: String?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 37, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.indigo)
                    .accessibilityHidden(true)
                Text("Uni")
                    .font(.system(size: 52, weight: .semibold, design: .rounded))
                Text("Napa Valley")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 44)
                Text("macOS 原生预览")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(36)
            .frame(width: 239, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(.regularMaterial)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("登录 Uni").font(.largeTitle.weight(.semibold))
                    Text("使用你已有的 Uni 账号连接服务器。")
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("服务器").font(.subheadline.weight(.medium))
                        TextField("https://uni.example.com", text: $address)
                            .accessibilityLabel("服务器")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("账号").font(.subheadline.weight(.medium))
                        TextField("Uni 账号", text: $account)
                            .accessibilityLabel("账号")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("密码").font(.subheadline.weight(.medium))
                        SecureField("Uni 密码", text: $password)
                            .accessibilityLabel("密码")
                    }
                    Toggle("登录后将密码存入 Mac 钥匙串", isOn: $remember)
                    HStack {
                        Button("填充已保存密码") { useKeychain(remove: false) }
                        Button("移除已保存密码") { useKeychain(remove: true) }
                    }
                    .buttonStyle(.link)
                    .disabled(address.isEmpty || account.isEmpty)

                    if let notice = keychainNotice ?? session.signInNotice {
                        Text(notice).font(.callout).foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        Button("连接并登录", action: signIn)
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.defaultAction)
                            .disabled(address.isEmpty || account.isEmpty || password.isEmpty)
                        if session.isSigningIn {
                            ProgressView().controlSize(.small).accessibilityLabel("正在登录")
                        }
                    }
                    .padding(.top, 8)
                }
                .frame(maxWidth: 365)
                .padding(.horizontal, 32)
                .padding(.vertical, 36)
                .frame(maxWidth: .infinity)
                .textFieldStyle(.roundedBorder)
                .disabled(session.isSigningIn)
            }
        }
        .onChange(of: address) { _, _ in clearPassword() }
        .onChange(of: account) { _, _ in clearPassword() }
    }

    private func signIn() {
        keychainNotice = nil
        session.logIn(address: address, account: account, password: password, remember: remember)
        if session.isSigningIn { password = "" }
    }

    private func clearPassword() {
        password = ""
        keychainNotice = nil
    }

    private func useKeychain(remove: Bool) {
        do {
            let server = try ServerAddress(address)
            let name = try ChatSession.normalizedAccount(account)
            if remove {
                try KeychainPasswords.remove(server: server, account: name)
                password = ""
                remember = false
                keychainNotice = "已清除此服务器和账号的已保存密码。"
            } else {
                let stored = try KeychainPasswords.load(server: server, account: name)
                password = stored ?? ""
                keychainNotice = stored == nil ? "此服务器和账号没有已保存密码。" : nil
            }
        } catch {
            keychainNotice = error.localizedDescription
        }
    }
}

private struct ChatView: View {
    @ObservedObject var session: ChatSession
    @ViewState private var draft = ""

    private var selected: Binding<String?> {
        Binding(get: { session.selection?.id }, set: { id in
            if let target = session.targets.first(where: { $0.id == id }), target.id != session.selection?.id {
                session.open(target)
            }
        })
    }

    var body: some View {
        NavigationSplitView {
            List(selection: selected) {
                roster("群聊", kind: .group, symbol: "person.2")
                roster("私聊", kind: .person, symbol: "person.crop.circle")
            }
            .disabled(session.isOpening || session.isSending)
            .navigationTitle("会话")
            .navigationSplitViewColumnWidth(min: 206, ideal: 252, max: 350)
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Image(systemName: "person.crop.circle.fill").foregroundStyle(.secondary)
                    Text(session.user?.name ?? "").lineLimit(1)
                    Spacer()
                    Button(action: session.logOut) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                    }
                    .help("退出登录")
                    .accessibilityLabel("退出登录")
                }
                .padding(12)
                .background(.bar)
            }
        } detail: {
            if session.isOpening {
                ProgressView("正在载入会话…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let room = session.room {
                conversation(room)
            } else {
                ContentUnavailableView("选择一个会话", systemImage: "bubble.left.and.bubble.right",
                                       description: Text(session.chatNotice ?? "从侧栏打开群聊或私聊。"))
            }
        }
        .onChange(of: session.selection?.id) { _, _ in draft = "" }
    }

    @ViewBuilder
    private func roster(_ title: String, kind: ChatTarget.Kind, symbol: String) -> some View {
        let targets = session.targets.filter { $0.kind == kind }
        if !targets.isEmpty {
            Section(title) {
                ForEach(targets) { target in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(target.title).lineLimit(1)
                            if let detail = target.detail {
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: symbol).foregroundStyle(.indigo)
                    }
                    .tag(target.id)
                }
            }
        }
    }

    private func conversation(_ room: UniRoom) -> some View {
        VStack(spacing: 0) {
            if session.messages.isEmpty {
                ContentUnavailableView("暂无消息", systemImage: "bubble.left", description: Text("发送第一条消息。"))
            } else {
                messageList
            }
            Divider()
            if let notice = session.chatNotice {
                Text(notice).font(.callout)
                    .padding(.horizontal, 16).padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(alignment: .bottom, spacing: 12) {
                TextField("输入消息", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .disabled(session.isSending)
                Button("发送", action: send)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("发送消息（⌘↩）")
                    .disabled(session.isSending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)
            .background(.bar)
        }
        .navigationTitle(room.name)
        .navigationSubtitle(session.endpoint?.url.host ?? "")
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(session.messages) { message in
                        messageRow(message)
                    }
                }
                .padding(22)
            }
            .onAppear {
                if let last = session.messages.last?.id { proxy.scrollTo(last, anchor: .bottom) }
            }
            .onChange(of: session.messages.last?.id) { _, last in
                if let last { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }

    private func messageRow(_ message: UniMessage) -> some View {
        let mine = message.userId == session.user?.id
        return VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            Text(message.displayName ?? message.username)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(message.text)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(mine ? Color.indigo.opacity(0.18) : Color.primary.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 10))
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private func send() {
        session.send(draft) { result in
            if case .confirmed = result { draft = "" }
        }
    }
}
