import SwiftUI
import UniNativeCore


struct NapaLogin: View {
    @Environment(\.napa) private var style
    @Binding var account: String
    @Binding var password: String
    @Binding var nickname: String
    @Binding var registration: Bool
    let isBusy: Bool
    let notice: String?
    let serverMode: NapaServerMode
    let serverAddress: String
    let selectServer: (NapaServerMode) -> Void
    @ObservedObject var session: ChatSession
    let onSubmit: () -> Void
    let actions: NapaActions

    private enum Field: Hashable { case account, password, nickname }
    @FocusState private var focus: Field?

    var body: some View {
        ViewThatFits(in: .vertical) {
            panel
            ScrollView { panel.padding(.vertical, 20) }.scrollIndicators(.hidden)
        }
        .padding(.horizontal, 20)
        .onAppear { focus = .account }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Spacer()
                NapaIconButton(icon: style.dark ? "sun" : "moon", title: "切换外观", action: actions.appearance)
                NapaIconButton(icon: "settings", title: "账户与设置", showTitle: true) { actions.show(.settings) }
                NapaIconButton(icon: "switch", title: "切换用户", showTitle: true, action: actions.switchAccount)
            }
            .padding(.bottom, 14)
            Text(style.classic ? "加入 Beluga Chat" : "进入 Uni 5.6 Napa Valley").font(.system(size: 22, weight: .bold))
                .frame(height: 30, alignment: .leading)
            Text(style.classic ? "登录后头像、昵称和消息撤回都会绑定到你的账号。" : "一个账号，连接频道与私聊。")
                .font(.system(size: 16)).foregroundStyle(style.secondary)
                .padding(.top, 8)
                .frame(height: 50, alignment: .topLeading)
            HStack(spacing: 8) {
                tab("登录", register: false)
                tab("注册", register: true)
            }
            .padding(.bottom, 14)
            VStack(spacing: 10) {
                TextField("", text: $account, prompt: prompt("账号：英文/数字/下划线"))
                    .focused($focus, equals: .account)
                    .accessibilityLabel("账号")
                    .onSubmit { focus = .password }
                    .modifier(LoginField(active: focus == .account))
                SecureField("", text: $password, prompt: prompt("密码至少 6 位"))
                    .focused($focus, equals: .password)
                    .accessibilityLabel("密码")
                    .onSubmit { registration ? (focus = .nickname) : onSubmit() }
                    .modifier(LoginField(active: focus == .password))
                if registration {
                    TextField("", text: $nickname, prompt: prompt("昵称（注册时填写）"))
                        .focused($focus, equals: .nickname)
                        .accessibilityLabel("昵称")
                        .onSubmit(onSubmit)
                        .modifier(LoginField(active: focus == .nickname))
                        .transition(.opacity.combined(with: .offset(y: -5)))
                }
                Button(action: onSubmit) {
                    if isBusy {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                    } else {
                        Text(registration ? "注册并登录" : "登录").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(NapaButtonStyle(fill: .primary, height: 42, radius: 21))
                .accessibilityLabel(registration ? "注册并登录" : "登录")
            }
            .disabled(isBusy)
            NapaServerSwitch(mode: serverMode, address: serverAddress, select: selectServer)
                .disabled(isBusy)
                .padding(.top, 12)
            if let notice {
                Text(notice).font(.system(size: 13)).foregroundStyle(style.danger)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 11)
            }
            HStack {
                AuroraConnectionIndicator(session: session) { actions.show(.network) }
                Spacer()
                Button("网络诊断") { actions.show(.network) }.buttonStyle(.link).font(.system(size: 12))
            }
            .padding(.top, 12)
            NapaRule().padding(.top, 12).padding(.bottom, 2)
            NapaFooter(inside: false)
        }
        .padding(.horizontal, 25)
        .padding(.top, 25)
        .padding(.bottom, 15)
        .frame(width: 420)
        .napaGlass(.login, radius: 35.4)
    }

    private func prompt(_ text: String) -> Text { Text(text).foregroundColor(style.placeholder) }

    private func tab(_ label: String, register: Bool) -> some View {
        Button {
            withAnimation(style.fast) {
                registration = register
                focus = .account
            }
        } label: { Text(label).frame(maxWidth: .infinity) }
        .buttonStyle(NapaButtonStyle(fill: register == registration ? .selected : .regular, height: 38, radius: 20))
        .accessibilityAddTraits(register == registration ? .isSelected : [])
    }
}

private struct LoginField: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).font(.system(size: 16))
            .padding(.horizontal, 13).frame(height: 42).napaField(radius: 24, focused: active)
    }
}

struct NapaAuthBackdrop: View {
    @Environment(\.napa) private var style
    let size: CGSize

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 12).fill(style.blue.opacity(0.54)).frame(width: 38, height: 38)
                    Capsule().fill(style.ink.opacity(0.20)).frame(width: 142, height: 9)
                }
                HStack {
                    RoundedRectangle(cornerRadius: 14).fill(style.tint.opacity(0.16)).frame(height: 58)
                    RoundedRectangle(cornerRadius: 14).fill(style.tint.opacity(0.19)).frame(height: 58)
                }
                Spacer()
                Capsule().fill(style.tint.opacity(0.20)).frame(width: 128, height: 20)
                Spacer()
            }
            .padding(22)
            .frame(width: min(size.width * 0.25, 310))
            NapaRule().frame(width: 1).opacity(0.35)
            VStack(alignment: .trailing) {
                HStack(spacing: 10) {
                    Capsule().fill(style.ink.opacity(0.16)).frame(width: 96, height: 13)
                    Spacer()
                    Capsule().fill(style.tint.opacity(0.28)).frame(width: 123, height: 20)
                }
                Spacer()
                HStack {
                    Capsule().fill(style.tint.opacity(0.52)).frame(height: 42)
                    Capsule().fill(style.blue.opacity(0.55)).frame(width: 47, height: 44)
                }
            }
            .padding(19)
        }
        .frame(width: size.width * 0.807, height: size.height * 0.757)
        .background(style.tint.opacity(style.dark ? 0.14 : 0.13), in: RoundedRectangle(cornerRadius: 34))
        .blur(radius: 11)
        .opacity(0.67)
        .offset(y: 4)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
