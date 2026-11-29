import SwiftUI
import UniformTypeIdentifiers
import UniNativeEditor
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
    @StateObject private var formatting = UniEditorFormatting()
    @NapaState private var comment = ""
    @NapaState private var preview = false
    @NapaState private var sort = "latest"
    @NapaState private var filter = "all"
    @NapaState private var replyTarget: ForumComment?
    @NapaState private var editTarget: ForumPost?
    @NapaState private var deletePostTarget: ForumPost?
    @NapaState private var deleteCommentTarget: ForumComment?
    @NapaState private var confirmDelete = false
    @NapaState private var importingImage = false
    @NapaState private var inputMode: EditorInput?
    @NapaState private var input = ""
    @NapaState private var editorNotice: String?

    private enum EditorInput: String, Identifiable {
        case link = "插入链接", markdown = "导入 Markdown"
        var id: Self { self }
    }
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
                    .disabled(session.isUpdatingPost || session.isUploadingPostImage)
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
            restoreNewDraft()
            if startComposer { composing = true }
        }
        .onChange(of: draftTitle) { _, _ in saveDraft() }
        .onChange(of: draftBody) { _, _ in saveDraft() }
        .onChange(of: draftHTML) { _, _ in saveDraft() }
        .onChange(of: session.forumRevision) { _, _ in
            let updated = editTarget != nil
            closeEditor()
            if !updated {
                draftTitle = ""
                draftBody = ""
                draftHTML = ""
                saveDraft()
            }
        }
        .confirmationDialog("确认删除？", isPresented: $confirmDelete) {
            if let post = deletePostTarget {
                Button("删除帖子", role: .destructive) { session.deletePost(post) }
            }
            if let comment = deleteCommentTarget {
                Button("删除评论", role: .destructive) { session.deleteComment(comment) }
            }
        }
        .fileImporter(isPresented: $importingImage, allowedContentTypes: [.image]) { result in
            do {
                guard (UniEditorMarkup.native(draftHTML).map { UniEditorMarkup.imagePaths(in: $0).count } ?? 0) < 9 else {
                    editorNotice = "每个帖子最多插入 9 张图片。"
                    return
                }
                let attachment = try NapaAttachment(url: result.get(), limit: ChatSession.maximumImageBytes)
                session.uploadPostImage(attachment.bytes, mime: attachment.mime) { path in
                    if let path { formatting.insertImage(path: path) }
                }
            } catch { editorNotice = error.localizedDescription }
        }
        .sheet(item: $inputMode) { mode in
            VStack(alignment: .leading, spacing: 14) {
                Text(mode.rawValue).font(.headline)
                if mode == .link {
                    TextField("https://", text: $input).textFieldStyle(.roundedBorder)
                    Text("链接将应用到选中的文字。").font(.footnote).foregroundStyle(.secondary)
                } else {
                    TextEditor(text: $input).font(.system(.body, design: .monospaced)).frame(minHeight: 180)
                }
                HStack {
                    Spacer()
                    Button("取消") { inputMode = nil }.keyboardShortcut(.cancelAction)
                    Button("插入") {
                        if mode == .link {
                            if !formatting.setLink(input) { editorNotice = "请先选中文字，并输入有效的 HTTP 或 HTTPS 链接。" }
                        } else {
                            formatting.insertMarkdown(input)
                        }
                        inputMode = nil
                    }.keyboardShortcut(.defaultAction).disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(18).frame(width: 450)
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
                    .disabled(session.isUpdatingPost)
                }
                if session.canLoadMorePosts {
                    Button("加载更多帖子") { session.loadMorePosts() }.buttonStyle(NapaButtonStyle())
                        .frame(maxWidth: .infinity)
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
                    richContent(detail.post.contentHtml ?? "", fallback: detail.post.contentText)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).napaField(radius: 16)
                    HStack {
                        Button((detail.post.likedByMe == true ? "已点赞 " : "点赞 ") + String(detail.post.likeCount ?? 0)) {
                            session.toggleLike(detail.post.id)
                        }
                        Button((detail.post.favoritedByMe == true ? "已收藏 " : "收藏 ") + String(detail.post.favoriteCount ?? 0)) {
                            session.toggleFavorite(detail.post.id)
                        }
                        if session.mayManageForumContribution(authorID: detail.post.userId) {
                            Button("编辑帖子") { startEdit(detail.post) }.disabled(session.isUpdatingPost)
                            Button("删除帖子") {
                                deleteCommentTarget = nil
                                deletePostTarget = detail.post
                                confirmDelete = true
                            }.disabled(session.isUpdatingPost)
                        }
                    }
                    .buttonStyle(NapaButtonStyle(height: 32))
                    Text("评论").font(.system(size: 17, weight: .bold))
                    ForEach(detail.comments) { item in
                        NapaPanelSection(item.floorLabel + " " + item.username) {
                            Text(item.content).textSelection(.enabled)
                            if item.isDeleted != true {
                                HStack {
                                    if item.parentCommentId?.isEmpty != false {
                                        Button("回复") { replyTarget = item }
                                    }
                                    Button((item.likedByMe == true ? "已点赞 " : "点赞 ") + String(item.likeCount ?? 0)) {
                                        session.toggleCommentLike(item)
                                    }
                                    if session.mayManageForumContribution(authorID: item.userId) {
                                        Button("删除评论") {
                                            deletePostTarget = nil
                                            deleteCommentTarget = item
                                            confirmDelete = true
                                        }
                                    }
                                }.buttonStyle(NapaButtonStyle(height: 28))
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
                if let notice = editorNotice ?? session.communityNotice { Text(notice).foregroundStyle(style.danger) }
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
        guard editTarget == nil, let draftKey else { return }
        if draftTitle.isEmpty && draftBody.isEmpty {
            UserDefaults.standard.removeObject(forKey: draftKey)
        } else {
            UserDefaults.standard.set([draftTitle, draftBody, draftHTML], forKey: draftKey)
        }
    }

    private func restoreNewDraft() {
        let saved = draftKey.flatMap { UserDefaults.standard.stringArray(forKey: $0) } ?? []
        draftTitle = saved.first ?? ""
        draftBody = saved.dropFirst().first ?? ""
        draftHTML = saved.dropFirst(2).first ?? ""
    }

    private func startEdit(_ post: ForumPost) {
        let html = post.contentHtml ?? ""
        guard html.isEmpty || UniEditorMarkup.native(html) != nil else {
            editorNotice = "此帖包含原生编辑器暂无法安全往返的旧格式。"
            return
        }
        editTarget = post
        draftTitle = post.title
        draftHTML = html
        draftBody = UniEditorMarkup.native(html)?.string ?? post.contentText
        composing = true
    }

    private func closeEditor() {
        composing = false
        preview = false
        editorNotice = nil
        if editTarget != nil {
            editTarget = nil
            restoreNewDraft()
        }
    }

    private func richContent(_ html: String, fallback: String) -> some View {
        let document = UniEditorMarkup.native(html)
        let converted = document.flatMap { try? AttributedString($0, including: \.appKit) }
        return VStack(alignment: .leading, spacing: 10) {
            if let converted { Text(converted).textSelection(.enabled) }
            else { Text(fallback).textSelection(.enabled) }
            ForEach(document.map(UniEditorMarkup.imagePaths(in:)) ?? [], id: \.self) { path in
                AuroraServerImage(path: path, endpoint: session.endpoint, size: 250, isPostImage: true)
            }
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    NapaHeading(title: editTarget == nil ? "发布帖子" : "编辑帖子", subtitle: "写下你的想法")
                    Button("返回论坛", action: closeEditor).buttonStyle(NapaButtonStyle())
                        .disabled(session.isUpdatingPost || session.isUploadingPostImage)
                }
                TextField("帖子标题", text: $draftTitle).textFieldStyle(.plain)
                    .font(.system(size: 25, weight: .bold)).padding(13).napaField(radius: 17)
                editorToolbar
                if preview {
                    richContent(draftHTML, fallback: draftBody).padding(14)
                        .frame(maxWidth: .infinity, minHeight: 240, alignment: .topLeading)
                        .background(editorCanvas, in: RoundedRectangle(cornerRadius: 17))
                } else {
                    ZStack(alignment: .topLeading) {
                        if draftBody.isEmpty {
                            Text("写下你的内容。").foregroundStyle(style.placeholder).padding(13).allowsHitTesting(false)
                        }
                        UniRichEditor(formatting: formatting, plain: $draftBody, html: $draftHTML).padding(7)
                    }
                    .frame(minHeight: 240).background(editorCanvas, in: RoundedRectangle(cornerRadius: 17))
                }
                HStack {
                    Text("正文最多 3000 字。").font(.system(size: 13)).foregroundStyle(style.secondary)
                    Spacer()
                    if session.isUploadingPostImage { ProgressView().controlSize(.small).accessibilityLabel("上传帖子图片") }
                    Button("取消", action: closeEditor).buttonStyle(NapaButtonStyle())
                        .disabled(session.isUpdatingPost || session.isUploadingPostImage)
                    Button(editTarget == nil ? "发布" : "保存") {
                        if let editTarget {
                            session.editPost(editTarget, title: draftTitle, content: draftBody, html: draftHTML)
                        } else {
                            session.publishPost(title: draftTitle, content: draftBody, html: draftHTML)
                        }
                    }
                    .buttonStyle(NapaButtonStyle(fill: .selected))
                    .disabled(session.isUpdatingPost || session.isUploadingPostImage)
                }
                if let notice = editorNotice ?? session.communityNotice { Text(notice).foregroundStyle(style.danger) }
            }
            .padding(17)
            .napaGlass(.overlay, radius: 24)
            .padding(.horizontal, 14).padding(.vertical, 11)
            .frame(maxWidth: 1020).frame(maxWidth: .infinity)
        }
    }

    private var editorCanvas: Color {
        if style.reduceTransparency { return style.opaque }
        return style.dark ? Color(hex: 0x162238).opacity(0.78) : Color(hex: 0xfffefc).opacity(0.78)
    }

    private var editorToolbar: some View {
        HStack(spacing: 7) {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(UniEditorFormatting.Format.allCases) { format in
                        toolbarButton(format.label, label: format.rawValue) { formatting.toggle(format) }
                    }
                    toolbarButton("H2", label: "一级标题") { formatting.setBlock(.heading) }
                    toolbarButton("H3", label: "二级标题") { formatting.setBlock(.subheading) }
                    toolbarButton("正文") { formatting.setBlock(.paragraph) }
                    toolbarButton("• 列表", label: "项目列表") { formatting.setBlock(.bullet) }
                    toolbarButton("1. 列表", label: "编号列表") { formatting.setBlock(.ordered) }
                    toolbarButton("引用") { formatting.setBlock(.quote) }
                    toolbarButton("代码") { formatting.setBlock(.code) }
                    toolbarButton("左", label: "左对齐") { formatting.setAlignment(.left) }
                    toolbarButton("中", label: "居中") { formatting.setAlignment(.center) }
                    toolbarButton("右", label: "右对齐") { formatting.setAlignment(.right) }
                    toolbarButton("链接") { input = ""; inputMode = .link }
                    toolbarButton("图片") { importingImage = true }
                        .disabled(session.isUploadingPostImage)
                    toolbarButton("清除", label: "清除格式") { formatting.clearInlineFormatting() }
                    toolbarButton("Markdown") { input = ""; inputMode = .markdown }
                    toolbarButton("↶", label: "撤销") { formatting.undo() }
                    toolbarButton("↷", label: "重做") { formatting.redo() }
                }
                .disabled(preview)
            }
            .scrollIndicators(.hidden)
            Button(preview ? "编辑" : "预览") { preview.toggle() }
                .buttonStyle(NapaButtonStyle(height: 30))
                .disabled(session.isUploadingPostImage)
        }
        .padding(4).napaGlass(.compact, radius: 17)
    }

    private func toolbarButton(_ title: String, label: String? = nil, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(NapaButtonStyle(height: 26, radius: 12, padding: 7))
            .font(.system(size: 12, weight: .medium))
            .fixedSize().help(label ?? title).accessibilityLabel(label ?? title)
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
    @Environment(\.napa) private var style
    @ObservedObject var session: ChatSession
    @NapaState private var bulletinTitle = ""
    @NapaState private var bulletinBody = ""
    @NapaState private var confirmPublication = false
    let actions: NapaActions
    let size: CGSize
    var body: some View {
        NapaStage(size: size) {
            HStack {
                NapaHeading(title: "管理后台", subtitle: "账号、频道概况与公告发布")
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
                            NapaPanelSection("发布全站公告") {
                                TextField("公告标题", text: $bulletinTitle).textFieldStyle(.plain).padding(8).napaField(radius: 8)
                                TextField("公告正文", text: $bulletinBody, axis: .vertical)
                                    .lineLimit(3...7).textFieldStyle(.plain).padding(8).napaField(radius: 8)
                                Button("核对并发布") { confirmPublication = true }
                                    .buttonStyle(NapaButtonStyle(fill: .primary, height: 32))
                                    .disabled(bulletinTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                              bulletinBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                              session.isPublishingBulletin)
                                if let notice = session.adminNotice { Text(notice).foregroundStyle(style.secondary) }
                            }
                            NapaPanelSection("审核与维护") { Text("举报处理、封禁、账号修改和数据维护待移植。") }
                        }
                    }
                    .padding(18)
                }
            } else {
                ProgressView("正在载入后台概况…")
            }
        }
        .confirmationDialog("向所有 Uni 账号发布公告？", isPresented: $confirmPublication, titleVisibility: .visible) {
            Button("确认发布") { session.publishAdminBulletin(title: bulletinTitle, content: bulletinBody) }
        } message: {
            Text(bulletinTitle)
        }
        .onChange(of: session.adminBulletinRevision) { _, _ in
            bulletinTitle = ""
            bulletinBody = ""
        }
    }
}
