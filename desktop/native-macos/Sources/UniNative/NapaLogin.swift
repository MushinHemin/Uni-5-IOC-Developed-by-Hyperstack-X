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
    let onModeChange: () -> Void
    let actions: NapaActions

    private enum Field: Hashable { case account, password, nickname }
    @FocusState private var focus: Field?
    @NapaState private var switchStart = ContinuousClock.now
    @NapaState private var fieldNotice: String?

    var body: some View {
        ViewThatFits(in: .vertical) {
            loginContent
            ScrollView { loginContent.padding(.vertical, 20) }.scrollIndicators(.hidden)
        }
        .padding(.horizontal, 20)
    }

    private var loginContent: some View {
        NapaAuthStack(spacing: NapaTokens.Auth.connectionGap) {
            panel
            connectionControls
        }
        .frame(maxWidth: NapaTokens.Auth.width)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Spacer()
                NapaIconButton(icon: style.dark ? "sun" : "moon", title: "切换外观", action: actions.appearance)
                NapaIconButton(icon: "settings", title: "账户与设置", showTitle: true) { actions.show(.settings) }
                NapaIconButton(icon: "switch", title: "切换用户", showTitle: true, action: actions.switchAccount)
            }
            .padding(.bottom, NapaTokens.groupGap)
            Text(style.classic ? "加入 Beluga Chat" : "进入 Uni 5.6 Napa Valley")
                .font(.system(size: NapaTokens.Auth.titleSize, weight: .bold))
                .padding(.bottom, NapaTokens.Auth.titleGap)
            Text(style.classic ? "登录后头像、昵称和消息撤回都会绑定到你的账号。" : "一个账号，连接频道与私聊。")
                .font(.system(size: NapaTokens.fieldSize)).foregroundStyle(style.secondary)
                .frame(minHeight: NapaTokens.Auth.descriptionHeight, alignment: .topLeading)
                .padding(.bottom, NapaTokens.Auth.descriptionGap)
            HStack(spacing: NapaTokens.controlGap) {
                tab("登录", register: false)
                tab("注册", register: true)
            }
            .padding(.bottom, NapaTokens.groupGap)
            form
            Text(fieldNotice ?? notice ?? "")
                .font(.system(size: NapaTokens.mutedSize)).foregroundStyle(style.danger)
                .frame(maxWidth: .infinity, minHeight: NapaTokens.Auth.errorHeight, alignment: .topLeading)
                .padding(.top, NapaTokens.Auth.formGap)
                .accessibilityHidden(fieldNotice == nil && notice == nil)
            NapaRule().padding(.top, NapaTokens.Auth.footerGap)
            NapaFooter(inside: false).padding(.top, 2)
        }
        .padding(.horizontal, NapaTokens.panelPadding)
        .padding(.top, NapaTokens.panelPadding)
        .padding(.bottom, 14)
        .frame(maxWidth: NapaTokens.Auth.width)
        .napaGlass(.login, radius: NapaTokens.dialogRadius(viewport: viewport.width))
    }

    @Environment(\.napaSize) private var viewport

    private var form: some View {
        VStack(spacing: NapaTokens.Auth.formGap) {
                TextField("", text: $account, prompt: prompt("账号：英文/数字/下划线"))
                    .focused($focus, equals: .account)
                    .accessibilityLabel("账号")
                    .modifier(LoginField(active: focus == .account))
                SecureField("", text: $password, prompt: prompt("密码至少 6 位"))
                    .focused($focus, equals: .password)
                    .accessibilityLabel("密码")
                    .modifier(LoginField(active: focus == .password))
                if registration {
                    TextField("", text: $nickname, prompt: prompt("昵称（注册时填写）"))
                        .focused($focus, equals: .nickname)
                        .accessibilityLabel("昵称")
                        .modifier(LoginField(active: focus == .nickname))
                }
                Button(action: submit) {
                    Text(isBusy ? "正在连接…" : registration ? "注册并进入" : "登录").frame(maxWidth: .infinity)
                }
                .buttonStyle(NapaButtonStyle(fill: .primary, height: NapaTokens.controlHeight, radius: NapaTokens.controlHeight / 2))
                .convergenceTarget("submit")
        }
        .disabled(isBusy)
        .onSubmit(submit)
        .napaEntrance(.authForm, start: switchStart, evidenceID: "auth-form")
    }

    private var connectionControls: some View {
        VStack(spacing: 3) {
            NapaServerSwitch(mode: serverMode, address: serverAddress, select: selectServer)
                .disabled(isBusy)
            HStack {
                AuroraConnectionIndicator(session: session) { actions.show(.network) }
                Spacer()
                Button("网络诊断") { actions.show(.network) }.buttonStyle(.link).font(.system(size: 12))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .napaGlass(.compact, radius: NapaTokens.controlRadius)
    }

    private func prompt(_ text: String) -> Text { Text(text).foregroundColor(style.placeholder) }

    private func submit() {
        guard !isBusy else { return }
        fieldNotice = nil
        guard !account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fieldNotice = "请输入账号。"
            focus = .account
            return
        }
        guard password.utf16.count >= 6 else {
            fieldNotice = "密码至少需要 6 位。"
            focus = .password
            return
        }
        guard !registration || !nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fieldNotice = "请输入昵称。"
            focus = .nickname
            return
        }
        onSubmit()
    }

    private func tab(_ label: String, register: Bool) -> some View {
        Button {
            registration = register
            if !register && focus == .nickname { focus = nil }
            fieldNotice = nil
            onModeChange()
            #if UNI_CONVERGENCE_STUDIO
            ConvergenceStudio.shared.recordState(register ? "register-selected" : "login-selected")
            #endif
            switchStart = ContinuousClock.now
        } label: { Text(label).frame(maxWidth: .infinity) }
        .buttonStyle(NapaButtonStyle(fill: register == registration ? .selected : .regular,
                                   height: NapaTokens.Auth.tabHeight, radius: NapaTokens.Auth.tabHeight / 2))
        .disabled(isBusy)
        .convergenceTarget(register ? "register" : "login")
        .accessibilityAddTraits(register == registration ? .isSelected : [])
    }
}

// Keep the shared auth panel centered, using the space below it for Native connection controls.
private struct NapaAuthStack: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? NapaTokens.Auth.width
        let sizes = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)) }
        let minimumHeight = sizes.reduce(spacing) { $0 + $1.height }
        return CGSize(width: width, height: max(proposal.height ?? 0, minimumHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widthProposal = ProposedViewSize(width: bounds.width, height: nil)
        let panelHeight = subviews[0].sizeThatFits(widthProposal).height
        let controlsHeight = subviews[1].sizeThatFits(widthProposal).height
        let top = max(0, min((bounds.height - panelHeight) / 2, bounds.height - panelHeight - spacing - controlsHeight))
        subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.minY + top), anchor: .top, proposal: widthProposal)
        subviews[1].place(at: CGPoint(x: bounds.midX, y: bounds.minY + top + panelHeight + spacing),
                          anchor: .top, proposal: widthProposal)
    }
}

private struct LoginField: ViewModifier {
    @Environment(\.napa) private var style
    let active: Bool
    func body(content: Content) -> some View {
        let shape = Capsule()
        content.textFieldStyle(.plain).font(.system(size: NapaTokens.fieldSize))
            .padding(.horizontal, NapaTokens.Auth.fieldPadding).frame(height: NapaTokens.controlHeight)
            .background(style.reduceTransparency ? style.opaque : active ? NapaTokens.authFieldFocus(dark: style.dark) :
                        NapaTokens.authField(dark: style.dark), in: shape)
            .overlay(shape.strokeBorder(active ? style.blue : style.line, lineWidth: NapaTokens.focusStroke).allowsHitTesting(false))
            .overlay(shape.strokeBorder(active ? style.blue.opacity(0.22) : .clear, lineWidth: NapaTokens.focusHalo)
                .padding(-NapaTokens.focusHalo).allowsHitTesting(false))
            .animation(style.motion.webControl, value: active)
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
