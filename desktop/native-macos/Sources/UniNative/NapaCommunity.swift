import SwiftUI
import UniNativeCore

struct NapaForum: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    let actions: NapaActions
    let size: CGSize
    var startComposer = false
    @NapaState private var composing = false
    @NapaState private var draftTitle = ""
    @NapaState private var draftBody = ""
    @NapaState private var draftHTML = ""
    @StateObject private var formatting = AuroraFormatting()
    @NapaState private var comment = ""
    @NapaState private var preview = false
    @NapaState private var sort = "latest"
    @NapaState private var filter = "all"
    @NapaState private var replyTarget: ForumComment?
    private let sorts = [("latest", "最新发布"), ("updated", "最近更新"), ("comments", "最多评论"),
                         ("likes", "最多点赞"), ("favorites", "最多收藏")]
    private let filters = [("all", "全部"), ("mine", "我发布的"), ("favorites", "我收藏的"),
                           ("has_images", "有图片"), ("edited", "已编辑")]
    private var draftKey: String? {
        guard let endpoint = session.endpoint, let user = session.user else { return nil }
        return "napa.forum.draft.\(endpoint.origin).\(user.id)"
    }

    var body: some View {
        NapaStage(size: size) {
            HStack(spacing: 8) {
                NapaHeading(title: "论坛", subtitle: "发帖、阅读和评论。")
                NapaToolSet(session: session, actions: actions, labels: size.width > 870)
                NapaIconButton(icon: "home", title: "首页", showTitle: size.width > 870) { actions.navigate(.home) }
                NapaIconButton(icon: "workspace", title: "我的内容", showTitle: size.width > 920) { actions.navigate(.workspace) }
                Button("刷新") { session.refreshForum(sort: sort, filter: filter) }.buttonStyle(NapaButtonStyle())
            }
        } pane: {
            if composing {
                editor
            } else {
                HStack(spacing: 0) {
                    list.frame(width: min(380, max(244, size.width * 0.34)))
                    Rectangle().fill(style.line).frame(width: 1)
                    details.frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear {
            if let draftKey, let saved = UserDefaults.standard.stringArray(forKey: draftKey), saved.count >= 2 {
                draftTitle = saved[0]
                draftBody = saved[1]
                draftHTML = saved.count > 2 ? saved[2] : ""
            }
            if startComposer { composing = true }
        }
        .onChange(of: draftTitle) { _, _ in saveDraft() }
        .onChange(of: draftBody) { _, _ in saveDraft() }
        .onChange(of: draftHTML) { _, _ in saveDraft() }
        .onChange(of: session.forumRevision) { _, _ in
            composing = false
            draftTitle = ""
            draftBody = ""
            draftHTML = ""
            preview = false
        }
        .onChange(of: session.forumDetail?.post.id) { _, _ in
            comment = ""
            replyTarget = nil
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text("发布帖子").font(.system(size: 15, weight: .bold))
                Text("打开独立编辑器，编写和预览帖子。").font(.system(size: 13)).foregroundStyle(style.secondary)
                Button { withAnimation(style.fast) { composing = true } } label: {
                    Text(draftTitle.isEmpty && draftBody.isEmpty ? "发布帖子" : "继续本机草稿").frame(maxWidth: .infinity)
                }
                .buttonStyle(NapaButtonStyle(fill: .selected))
                NapaRule()
                Text("帖子").font(.system(size: 15, weight: .bold))
                filterBar(sorts, selection: $sort)
                filterBar(filters, selection: $filter)
                if session.forumPosts.isEmpty { Text("暂无帖子。").foregroundStyle(style.secondary) }
                ForEach(session.forumPosts) { post in
                    Button { session.openPost(post.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(post.title).font(.system(size: 16, weight: .bold)).lineLimit(2)
                            Text(post.contentText).font(.system(size: 13)).lineLimit(2)
                            Text("\(post.username) · \(post.commentCount) 条评论")
                                .font(.system(size: 12)).foregroundStyle(style.secondary)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(style.tint.opacity(0.35), in: RoundedRectangle(cornerRadius: 17))
                        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
                            session.forumDetail?.post.id == post.id ? style.blue : style.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
        }
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let detail = session.forumDetail {
                    Text(detail.post.title).font(.system(size: 25, weight: .bold))
                    Button { actions.profile(detail.post.userId) } label: {
                        HStack {
                            NapaAvatar(value: detail.post.avatar, name: detail.post.username)
                            Text(detail.post.username)
                            Text(NapaDate.time(detail.post.createdAt)).font(.system(size: 12)).foregroundStyle(style.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    richText(detail.post.contentHtml ?? "", fallback: detail.post.contentText).textSelection(.enabled)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).napaField(radius: 16)
                    HStack {
                        Button((detail.post.likedByMe == true ? "已点赞 " : "点赞 ") + String(detail.post.likeCount ?? 0)) {
                            session.toggleLike(detail.post.id)
                        }
                        Button((detail.post.favoritedByMe == true ? "已收藏 " : "收藏 ") + String(detail.post.favoriteCount ?? 0)) {
                            session.toggleFavorite(detail.post.id)
                        }
                    }
                    .buttonStyle(NapaButtonStyle(height: 32))
                    Text("评论").font(.system(size: 17, weight: .bold))
                    ForEach(detail.comments) { item in
                        NapaPanelSection(item.floorLabel + " " + item.username) {
                            Text(item.content).textSelection(.enabled)
                            if item.parentCommentId?.isEmpty != false {
                                Button("回复") { replyTarget = item }.buttonStyle(NapaButtonStyle(height: 28))
                            }
                        }
                    }
                    if let replyTarget {
                        HStack {
                            Text("回复 " + replyTarget.username).font(.system(size: 13))
                            Spacer()
                            Button("取消回复") { self.replyTarget = nil }.buttonStyle(NapaButtonStyle(height: 28))
                        }
                    }
                    TextField("写评论", text: $comment, axis: .vertical)
                        .textFieldStyle(.plain).padding(10).napaField(radius: 14)
                    Button("评论") {
                        session.comment(on: detail.post.id, content: comment, parent: replyTarget?.id)
                        comment = ""
                        replyTarget = nil
                    }
                    .buttonStyle(NapaButtonStyle(fill: .selected))
                    .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Text("选择一个帖子查看详情。")
                        .foregroundStyle(style.secondary)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading).napaField(radius: 18)
                }
                if let notice = session.communityNotice { Text(notice).foregroundStyle(style.danger) }
            }
            .padding(18)
        }
    }

    private func filterBar(_ choices: [(String, String)], selection: Binding<String>) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 77), spacing: 5)], alignment: .leading, spacing: 5) {
            ForEach(choices, id: \.0) { key, title in
                Button(title) {
                    selection.wrappedValue = key
                    session.refreshForum(sort: sort, filter: filter)
                }
                .buttonStyle(NapaButtonStyle(fill: selection.wrappedValue == key ? .selected : .regular,
                                            height: 27, radius: 13, padding: 7))
                .font(.system(size: 12))
            }
        }
    }

    private func saveDraft() {
        guard let draftKey else { return }
        if draftTitle.isEmpty && draftBody.isEmpty {
            UserDefaults.standard.removeObject(forKey: draftKey)
        } else {
            UserDefaults.standard.set([draftTitle, draftBody, draftHTML], forKey: draftKey)
        }
    }

    private func richText(_ html: String, fallback: String) -> Text {
        if let attributed = AuroraRichHTML.native(html),
           let converted = try? AttributedString(attributed, including: \.appKit) {
            return Text(converted)
        }
        return Text(fallback)
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    NapaHeading(title: "发布帖子", subtitle: "写下你的想法")
                    Button("返回论坛") { composing = false }.buttonStyle(NapaButtonStyle())
                }
                TextField("帖子标题", text: $draftTitle).textFieldStyle(.plain)
                    .font(.system(size: 25, weight: .bold)).padding(13).napaField(radius: 17)
                HStack {
                    ForEach(AuroraFormatting.Format.allCases) { format in
                        Button(format.label) { formatting.toggle(format) }
                            .buttonStyle(NapaButtonStyle(height: 32, padding: 10))
                            .disabled(preview).help(format.rawValue).accessibilityLabel(format.rawValue)
                    }
                    Spacer()
                    Button(preview ? "编辑" : "预览") { preview.toggle() }.buttonStyle(NapaButtonStyle())
                }
                if preview {
                    richText(draftHTML, fallback: draftBody).textSelection(.enabled).padding(14)
                        .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading).napaField(radius: 17)
                } else {
                    ZStack(alignment: .topLeading) {
                        if draftBody.isEmpty {
                            Text("写下你的内容。").foregroundStyle(style.placeholder).padding(13).allowsHitTesting(false)
                        }
                        AuroraRichEditor(formatting: formatting, plain: $draftBody, html: $draftHTML).padding(7)
                    }
                    .frame(minHeight: 240).napaField(radius: 17)
                }
                HStack {
                    Text("正文最多 3000 字。").font(.system(size: 13)).foregroundStyle(style.secondary)
                    Spacer()
                    Button("取消") { composing = false }.buttonStyle(NapaButtonStyle())
                    Button("发布") { session.publishPost(title: draftTitle, content: draftBody, html: draftHTML) }
                        .buttonStyle(NapaButtonStyle(fill: .selected))
                }
                if let notice = session.communityNotice { Text(notice).foregroundStyle(style.danger) }
            }
            .padding(18).frame(maxWidth: 850)
            .frame(maxWidth: .infinity)
        }
    }
}

struct NapaWorkspace: View {
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    let actions: NapaActions
    let size: CGSize
    @NapaState private var section = "概览"

    var body: some View {
        NapaStage(size: size) {
            HStack {
                NapaHeading(title: "我的内容", subtitle: "社区工作台")
                NapaIconButton(icon: "home", title: "首页", showTitle: true) { actions.navigate(.home) }
                NapaIconButton(icon: "forum", title: "论坛", showTitle: true) { actions.navigate(.forum) }
                Button("刷新") { Task { await session.refreshWorkspace() } }.buttonStyle(NapaButtonStyle())
            }
        } pane: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(["概览", "帖子", "评论", "回复", "收藏", "本机草稿", "通知偏好"], id: \.self) { tab in
                        Button(tab) { section = tab }.buttonStyle(NapaButtonStyle(fill: section == tab ? .selected : .regular,
                                                                                height: 31, padding: 8))
                    }
                }
                .padding(14)
                NapaRule()
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        if let notice = session.workspaceNotice { Text(notice).foregroundStyle(style.danger) }
                        if let workspace = session.workspace { content(workspace) }
                        else if session.workspaceNotice == nil { ProgressView("正在加载社区工作台…") }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                }
            }
        }
        .task { await session.refreshWorkspace() }
    }

    @ViewBuilder private func content(_ workspace: CommunityWorkspace) -> some View {
        switch section {
        case "帖子": posts("最近帖子", items: workspace.recentPosts)
        case "收藏": posts("最近收藏", items: workspace.recentFavorites)
        case "评论": comments("最近评论", items: workspace.recentComments)
        case "回复": comments("最近回复", items: workspace.recentReplies)
        case "本机草稿":
            NapaPanelSection("本机草稿") {
                Text("编辑器会按服务器和当前账号保存一篇本机草稿。")
                Button("打开论坛编辑器", action: actions.openEditor).buttonStyle(NapaButtonStyle())
            }
        case "通知偏好":
            NapaPanelSection("通知偏好") {
                ForEach(session.noticePreferences) { option in
                    Toggle(preferenceLabel(option.key), isOn: Binding(get: { option.enabled }, set: { value in
                        Task { await session.setNoticePreference(option.key, enabled: value) }
                    }))
                    .disabled(option.locked || session.isUpdatingPreferences)
                }
            }
        default:
            NapaPanelSection("概览") {
                Text("帖子 \(workspace.stats.posts) · 评论 \(workspace.stats.comments) · 回复 \(workspace.stats.replies) · 收藏 \(workspace.stats.favorites)")
                Text("未读通知 \(workspace.stats.unreadNotifications)").foregroundStyle(style.secondary)
            }
            posts("最近帖子", items: workspace.recentPosts)
            comments("最近评论", items: workspace.recentComments)
        }
    }

    private func posts(_ title: String, items: [CommunityWorkspace.Post]) -> some View {
        NapaPanelSection(title) {
            if items.isEmpty { Text("暂无记录。").foregroundStyle(style.secondary) }
            ForEach(items.indices, id: \.self) { index in
                let post = items[index]
                if let id = post.postId, let title = post.title {
                    Button(title) { open(id) }.buttonStyle(NapaButtonStyle(height: 30))
                } else {
                    Text("相关内容已不可用").foregroundStyle(style.secondary)
                }
            }
        }
    }

    private func comments(_ title: String, items: [CommunityWorkspace.Comment]) -> some View {
        NapaPanelSection(title) {
            if items.isEmpty { Text("暂无记录。").foregroundStyle(style.secondary) }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.content)
                    Button(item.postTitle) { open(item.postId) }
                        .buttonStyle(NapaButtonStyle(height: 28)).disabled(item.postUnavailable)
                }
            }
        }
    }

    private func open(_ id: String) {
        actions.navigate(.forum)
        session.openPost(id)
    }

    private func preferenceLabel(_ key: String) -> String {
        ["forum_comment": "帖子收到评论", "forum_reply": "评论收到回复", "post_like": "帖子收到点赞",
         "comment_like": "评论收到点赞", "star_received": "收到 Star", "sticker_review": "表情包审核",
         "creator_result": "创作者申请结果", "system": "系统通知", "security": "安全通知"][key] ?? key
    }
}

struct NapaAdmin: View {
    @ObservedObject var session: ChatSession
    let actions: NapaActions
    let size: CGSize
    var body: some View {
        NapaStage(size: size) {
            HStack {
                NapaHeading(title: "管理后台", subtitle: "账号和频道概况 · 只读")
                Button("刷新", action: session.refreshAdmin).buttonStyle(NapaButtonStyle())
                Button("返回") { actions.navigate(.home) }.buttonStyle(NapaButtonStyle())
            }
        } pane: {
            if session.user?.isAdmin != true {
                Text("需要管理员权限。")
            } else if let snapshot = session.adminSnapshot {
                ScrollView {
                    HStack(alignment: .top, spacing: 12) {
                        NapaPanelSection("用户 · \(snapshot.users.count)") {
                            ForEach(snapshot.users) { user in
                                Text((user.displayName ?? user.username) + (user.isBanned ? " · 已封禁" : user.online ? " · 在线" : " · 离线"))
                            }
                        }
                        VStack(spacing: 12) {
                            NapaPanelSection("概况") {
                                Text("在线连接 \(snapshot.onlineCount) · 历史消息 \(snapshot.messageCount)")
                            }
                            NapaPanelSection("聊天组 · \(snapshot.rooms.count)") {
                                ForEach(snapshot.rooms) { room in Text(room.name) }
                            }
                            NapaPanelSection("审核与维护") { Text("审核、封禁、账号修改及维护操作待移植。") }
                        }
                    }
                    .padding(18)
                }
            } else {
                ProgressView("正在载入后台概况…")
            }
        }
    }
}
