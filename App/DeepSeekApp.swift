import AVFoundation
import Combine
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main
@MainActor
struct DeepSeekApp: App {
    var body: some Scene { WindowGroup { ChatView() } }
}

@MainActor
struct ChatView: View {
    private struct MessageEdit: Identifiable {
        let id: UUID
        let chatID: UUID
        let originalText: String
    }

    @StateObject private var store = ChatStore()
    @AppStorage("thinking") private var thinking = true
    @AppStorage("thinkingEffort") private var thinkingEffort = ThinkingEffort.high
    @AppStorage("search") private var webSearch = true
    @AppStorage("richLayout") private var richLayout = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var showEffortPicker = false
    @FocusState private var inputFocused: Bool
    @State private var drawer = false
    @State private var query = ""
    @State private var settings = false
    @State private var showLab = false
    @State private var keyDraft = ""
    @State private var keyError: String?
    @State private var picker = false
    @State private var photo: PhotosPickerItem?
    @State private var photoPicker = false
    @State private var camera = false
    @State private var renameTarget: Conversation?
    @State private var nameDraft = ""
    @State private var deleteTarget: Conversation?
    @State private var messageEdit: MessageEdit?
    @State private var submittedEdit: (target: MessageEdit, text: String)?
    @State private var transcriptRevision = UUID()
    @State private var holding = false
    @State private var photoLoading = false

    private var canSend: Bool {
        !store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.attachments.isEmpty
    }

    private var activeEffort: ThinkingEffort? { thinking ? thinkingEffort : nil }

    var body: some View {
        GeometryReader { geometry in
            let drawerWidth = min(geometry.size.width * 0.825, 410)
            ZStack(alignment: .leading) {
                if drawer { sidebar(width: drawerWidth).transition(.opacity) }
                chatPage
                    .frame(width: geometry.size.width)
                    .background(Palette.page)
                    .clipShape(RoundedRectangle(cornerRadius: drawer ? 36 : 0))
                    .overlay {
                        if drawer {
                            RoundedRectangle(cornerRadius: 36).strokeBorder(Palette.border, lineWidth: 0.5)
                            Color.clear.contentShape(Rectangle()).onTapGesture { showDrawer(false) }
                        }
                    }
                    .shadow(color: .black.opacity(drawer ? 0.09 : 0), radius: 18, x: -5)
                    .scaleEffect(drawer ? 0.95 : 1, anchor: .leading)
                    .offset(x: drawer ? drawerWidth : 0)
                    .accessibilityHidden(drawer)

                if !drawer {
                    Color.clear.contentShape(Rectangle()).frame(width: 18)
                        .gesture(DragGesture(minimumDistance: 20).onEnded {
                            if $0.translation.width > 40 { showDrawer(true) }
                        })
                        .accessibilityHidden(true)
                }
            }
        }
        .background(Palette.page.ignoresSafeArea())
        .tint(Palette.blue)
        .sheet(item: $messageEdit, onDismiss: resendSubmittedEdit) { edit in
            EditMessageSheet(originalText: edit.originalText,
                             onCancel: { messageEdit = nil }) { text in
                submittedEdit = (target: edit, text: text)
                messageEdit = nil
            }
        }
        .sheet(isPresented: $showLab) { NavigationStack { BetaLab().toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("关闭") { showLab = false } }
        } } }
        .sheet(isPresented: $settings) {
            SettingsPage(key: $keyDraft, richLayout: $richLayout, autoplay: $store.autoplay) {
                if store.saveKey(keyDraft) {
                    settings = false
                } else {
                    keyError = store.error
                    store.error = nil
                }
            } close: {
                settings = false
            }
            .presentationDragIndicator(.visible)
            .alert("无法保存设置", isPresented: Binding(get: { keyError != nil }, set: { if !$0 { keyError = nil } })) {
                Button("好", role: .cancel) { keyError = nil }
            } message: {
                Text(keyError ?? "")
            }
        }
        .modifier(AttachmentImport(presented: $picker, onError: { store.error = $0 }) { document in
            Task { await store.addFile(document, rich: richLayout) }
        })
        .photosPicker(isPresented: $photoPicker, selection: $photo, matching: .images)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            let destination = store.draftID
            photoLoading = true
            Task {
                defer { photo = nil; photoLoading = false }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data) else {
                        throw DeepSeekAPI.Failure(message: "无法打开所选照片。")
                    }
                    await uploadPhoto(image, destination: destination)
                } catch { store.error = error.localizedDescription }
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraPicker { image in
                camera = false
                if let image { let destination = store.draftID; Task { await uploadPhoto(image, destination: destination) } }
            }
            .ignoresSafeArea()
        }
        .alert("重命名对话", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("对话名称", text: $nameDraft)
            Button("取消", role: .cancel) { renameTarget = nil }
            Button("保存") {
                if let target = renameTarget { store.rename(target.id, to: nameDraft) }
                renameTarget = nil
            }
        }
        .alert("删除这条对话？", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) {
                if let target = deleteTarget { store.delete(target.id) }
                deleteTarget = nil
            }
        }
        .alert("提示", isPresented: Binding(get: { store.error != nil && !settings }, set: { if !$0 { store.error = nil } })) {
            Button("好", role: .cancel) { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { holding = false }
            if phase == .background {
                store.checkpointBeforeSuspension()
                if store.recording { Task { await store.finishRecording(discard: true) } }
            } else if phase == .active {
                store.resumeFromBackground()
            }
        }
        .onChange(of: store.recording) { _, isRecording in
            if !isRecording { holding = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { notification in
            guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  type == AVAudioSession.InterruptionType.began.rawValue else { return }
            holding = false
            store.stopSpeech()
            if store.recording { Task { await store.finishRecording() } }
        }
    }

    private var chatPage: some View {
        VStack(spacing: 0) {
            header
            if store.messages.isEmpty {
                GeometryReader { proxy in
                    Text("今天想聊些什么？")
                        .font(.system(size: 19, weight: .semibold))
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .frame(width: proxy.size.width - 32)
                        .position(x: proxy.size.width / 2, y: proxy.size.height * 0.50)
                }
                .contentShape(Rectangle())
                .onTapGesture { inputFocused = false }
            } else {
                transcript
            }
            composer
        }
        .safeAreaPadding(.bottom, 2)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { showDrawer(true) } label: {
                MenuMark().stroke(style: StrokeStyle(lineWidth: 1.65, lineCap: .square))
                    .frame(width: 18, height: 13)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .modifier(HeaderGlass(shape: Circle()))
            .accessibilityLabel("历史对话")

            Spacer(minLength: 0)
            if let title = store.activeChat?.title {
                Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            }
            Spacer(minLength: 0)

            HStack(spacing: 0) {
                Button { store.autoplay.toggle() } label: {
                    Image(systemName: store.autoplay ? "speaker.wave.2" : "speaker.slash")
                        .font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(store.autoplay ? "关闭自动朗读" : "开启自动朗读")
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    newChat()
                } label: {
                    NewChatMark()
                        .stroke(style: StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round))
                        .frame(width: 20, height: 20).frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("开启新对话")
            }
            .modifier(HeaderGlass(shape: Capsule()))
        }
        .foregroundStyle(Palette.ink)
        .buttonStyle(.plain)
        .padding(.horizontal, 17)
        .padding(.top, 5)
        .padding(.bottom, 9)
    }

    private func resendSubmittedEdit() {
        guard let edit = submittedEdit else { return }
        submittedEdit = nil
        guard store.resendEdited(edit.target.id, in: edit.target.chatID, text: edit.text,
                                 effort: activeEffort, search: webSearch) else {
            store.error = "暂时无法重新发送，请确认这条消息仍在当前对话中。"
            return
        }
        // A shorter history needs a fresh layout and scroll position after the editor closes.
        transcriptRevision = UUID()
    }

    private var transcript: some View {
        let completed = store.messages
        let generation = store.activeGeneration
        // Keep the row identity and its disclosure state as a streaming reply becomes a saved message.
        let pendingReply = generation?.reply.id != completed.last?.id ? generation?.reply : nil
        let messages = completed + (pendingReply.map { [$0] } ?? [])
        let horizontalInset: CGFloat = 19
        return GeometryReader { viewport in
            let rowWidth = max(0, viewport.size.width - 2 * horizontalInset)
            ScrollViewReader { scroll in
                ScrollView {
                    // Use measured row heights when editing removes a large suffix of the conversation.
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(messages) { message in
                            let pending = message.id == pendingReply?.id
                            MessageView(message: message, contentWidth: rowWidth, pending: pending,
                                        searching: pending && generation?.searching == true,
                                        teamStatus: pending ? generation?.teamStatus : nil,
                                        isReading: store.readingMessageID == message.id,
                                        onRead: { requireKey { store.toggleSpeech(for: message) } },
                                        onRetry: completed.last?.id == message.id && !message.isUser && generation == nil
                                        ? { requireKey { store.retry(effort: activeEffort, search: webSearch) } } : nil,
                                        onEdit: message.isUser ? {
                                            guard let chatID = store.selected else { return }
                                            if store.activeGeneration != nil || store.working || store.recording || photoLoading {
                                                store.error = "请等待当前操作结束后再编辑。"
                                                return
                                            }
                                            requireKey {
                                                inputFocused = false
                                                messageEdit = MessageEdit(id: message.id, chatID: chatID, originalText: message.text)
                                            }
                                        } : nil)
                                .frame(width: rowWidth, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("latest")
                    }
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .transaction { transaction in
                    if #available(iOS 18.0, *) {
                        // Let the reader control the offset while streamed text changes the content height.
                        transaction.scrollContentOffsetAdjustmentBehavior = .disabled
                    }
                }
                .onAppear {
                    if pendingReply != nil || completed.count > 2 {
                        scroll.scrollTo("latest", anchor: .bottom)
                    }
                }
                .onChange(of: pendingReply?.id) { _, id in
                    if id != nil { scroll.scrollTo("latest", anchor: .bottom) }
                }
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        scroll.scrollTo("latest", anchor: .bottom)
                    } label: {
                        Image(systemName: "arrow.down").font(.system(size: 14, weight: .semibold))
                            .frame(width: 33, height: 33).background(Glass(radius: 17))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("跳到最新回复")
                    .padding(.trailing, 28)
                    .padding(.bottom, 5)
                }
            }
        }
        .id(transcriptRevision)
        .id(store.selected)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let name = store.uploadingName {
                Text("正在读取并上传 · " + name).lineLimit(1).font(.footnote).foregroundStyle(.secondary)
            }
            attachmentStrip
            ZStack(alignment: .topLeading) {
                TextField("", text: $store.draft,
                          prompt: Text("发消息或按住说话").foregroundStyle(Palette.placeholder),
                          axis: .vertical)
                    .font(.system(size: 16))
                    .lineLimit(2...6)
                    .focused($inputFocused)
                    .accessibilityLabel("消息")
                    .padding(.horizontal, 4)
                    .padding(.top, 3)
                    .opacity(store.recording ? 0 : 1)
                if store.recording {
                    Label(holding ? "录音中 · 松开转写" : "录音中 · 点按结束", systemImage: "waveform")
                        .font(.system(size: 16, weight: .medium)).foregroundStyle(Palette.blue)
                        .padding(.vertical, 6)
                }
            }
            HStack(spacing: 8) {
                HStack(spacing: 1) {
                    TogglePill(label: "深度思考",
                               symbol: "atom", isOn: $thinking)
                        .accessibilityValue(activeEffort?.label ?? "关闭")
                    effortMenu
                }
                TogglePill(label: "智能搜索", symbol: "globe", isOn: $webSearch)
                Spacer(minLength: 0)
                attachmentMenu
                composerAction
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 13)
        .padding(.bottom, 10)
        .background(Glass(radius: 27, composer: true))
        .padding(.horizontal, 12)
        .padding(.top, 5)
        .padding(.bottom, 0)
    }

    private var effortMenu: some View {
        Button {
            inputFocused = false
            showEffortPicker = true
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(thinking ? Palette.blue : Palette.muted)
                .frame(width: 25, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("推理等级")
        .accessibilityValue(activeEffort?.label ?? "关闭")
        .sheet(isPresented: $showEffortPicker) {
            ReasoningPicker(levels: ThinkingEffort.allCases, selection: thinkingEffort,
                            enabled: thinking) { effort in
                if thinkingEffort != effort { thinkingEffort = effort }
                if !thinking { thinking = true }
            }
            .presentationDetents([.height(300), .large])
            .presentationBackground(.ultraThinMaterial)
            .presentationDragIndicator(.visible)
        }
    }

    @ViewBuilder private var attachmentStrip: some View {
        if !store.attachments.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(store.attachments) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.isPhoto ? "photo" : "doc")
                            Text(item.name).lineLimit(1)
                            Button {
                                store.attachments.removeAll { $0.id == item.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .accessibilityLabel("移除附件")
                        }
                        .font(.system(size: 12))
                        .padding(8)
                        .background(Palette.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var attachmentMenu: some View {
        Menu {
            Button("多模型实验室", systemImage: "flask") { showLab = true }
            if store.key.isEmpty {
                Button("配置 API Key", systemImage: "key") { showSettings() }
            } else {
                Button("照片", systemImage: "photo") { photoPicker = true }
                Button("拍照", systemImage: "camera") {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) { camera = true }
                    else { store.error = "当前设备无法使用相机。" }
                }
                Button("文件", systemImage: "folder") { picker = true }
            }
        } label: {
            Image(systemName: "plus.circle")
                .font(.system(size: 25, weight: .regular))
                .frame(width: 34, height: 34)
        }
        .accessibilityLabel("添加附件")
        .disabled(store.working || photoLoading || store.recording || store.attachments.count >= 10)
        .foregroundStyle(Palette.ink)
    }

    @ViewBuilder private var composerAction: some View {
        if (store.working || photoLoading) && !holding {
            ProgressView().frame(width: 34, height: 34)
        } else if store.activeGeneration != nil {
            Button { store.stop() } label: { actionImage("stop.fill", blue: true) }
                .buttonStyle(.plain).accessibilityLabel("停止生成")
        } else if canSend && !store.recording {
            Button {
                requireKey {
                    inputFocused = false
                    store.send(effort: activeEffort, search: webSearch)
                }
            } label: { actionImage("arrow.up", blue: true) }
                .buttonStyle(.plain).accessibilityLabel("发送")
        } else {
            Button { toggleRecord() } label: {
                if store.recording {
                    actionImage("stop.fill", blue: true)
                } else {
                    Image(systemName: "waveform.circle").font(.system(size: 25))
                        .foregroundStyle(Palette.ink).frame(width: 34, height: 34)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.recording ? "结束录音" : "语音输入")
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.25).onEnded { _ in
                guard !store.recording else { return }
                guard !store.key.isEmpty else {
                    showSettings()
                    return
                }
                holding = true
                inputFocused = false
                Task {
                    await store.startRecording()
                    if !store.recording {
                        holding = false
                    } else if !holding {
                        await store.finishRecording()
                    }
                }
            }.sequenced(before: DragGesture(minimumDistance: 0)).onEnded { _ in
                guard holding else { return }
                holding = false
                if store.recording { Task { await store.finishRecording() } }
            })
        }
    }

    private func actionImage(_ label: String, blue: Bool) -> some View {
        Image(systemName: label).font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white).frame(width: 32, height: 32)
            .background(blue ? Palette.blue : Palette.ink, in: Circle())
            .frame(width: 34, height: 34)
    }

    private func sidebar(width: CGFloat) -> some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let chats = store.chats.sorted { $0.updated > $1.updated }.filter { chat in
            trimmed.isEmpty || chat.title.localizedCaseInsensitiveContains(trimmed)
                || chat.messages.contains { $0.text.localizedCaseInsensitiveContains(trimmed) }
        }
        return VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").font(.system(size: 18))
                    .foregroundStyle(Palette.placeholder)
                TextField("搜索对话内容...", text: $query)
                    .font(.system(size: 16)).submitLabel(.search)
                    .accessibilityLabel("搜索对话内容")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 15).frame(height: 48).background(Glass(radius: 24))
            .padding(.leading, 17).padding(.trailing, 25).padding(.top, 9)

            if chats.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Text(trimmed.isEmpty ? "暂无对话" : "没有匹配的对话")
                        .font(.system(size: 17, weight: .semibold))
                    if trimmed.isEmpty {
                        Text("你与汐光回信的对话\n将展示在这里")
                            .font(.system(size: 15)).lineSpacing(6).multilineTextAlignment(.center)
                            .foregroundStyle(Palette.muted)
                        Button { newChat() } label: {
                            Text("开启新对话").font(.system(size: 15, weight: .medium))
                                .padding(.horizontal, 15).frame(height: 43)
                                .foregroundStyle(.white).background(Palette.blue, in: Capsule())
                        }
                        .buttonStyle(.plain).padding(.top, 6)
                    }
                }
                .padding(.trailing, 9)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        Button { newChat() } label: {
                            Label("开启新对话", systemImage: "plus.message")
                                .font(.system(size: 15, weight: .medium)).foregroundStyle(Palette.blue)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        }
                        .buttonStyle(.plain)
                        ForEach(chats) { chat in
                            Button {
                                store.open(chat.id)
                                showDrawer(false)
                            } label: {
                                Text(chat.title).lineLimit(1).font(.system(size: 15))
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                                    .background(store.selected == chat.id ? Palette.blue.opacity(0.10) : .clear,
                                                in: RoundedRectangle(cornerRadius: 13))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("重命名", systemImage: "pencil") { nameDraft = chat.title; renameTarget = chat }
                                Button("删除", systemImage: "trash", role: .destructive) { deleteTarget = chat }
                            }
                        }
                    }
                    .padding(.leading, 10).padding(.trailing, 24).padding(.top, 13)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            Button { showDrawer(false); showLab = true } label: {
                Label("多模型实验室 · Beta", systemImage: "flask").frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 10)
            Button { showSettings() } label: {
                HStack(spacing: 13) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 31)).foregroundStyle(Palette.placeholder)
                    Text(store.key.isEmpty ? "未配置 API Key" : "DeepSeek API")
                        .font(.system(size: 16)).lineLimit(1)
                    Spacer()
                    Image(systemName: "ellipsis").font(.system(size: 19, weight: .bold))
                        .foregroundStyle(Palette.placeholder)
                }
                .frame(height: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 16).padding(.trailing, 25).padding(.bottom, 14)
            .accessibilityLabel("API 设置")
        }
        .frame(width: width)
        .foregroundStyle(Palette.ink)
        .gesture(DragGesture(minimumDistance: 25).onEnded {
            if $0.translation.width < -45 && abs($0.translation.height) < 35 { showDrawer(false) }
        })
    }

    private func showDrawer(_ visible: Bool) {
        inputFocused = false
        holding = false
        if store.recording { Task { await store.finishRecording(discard: true) } }
        withAnimation(.easeInOut(duration: 0.25)) { drawer = visible }
    }

    private func newChat() {
        store.newChat()
        showDrawer(false)
    }

    private func showSettings() {
        keyDraft = store.key
        settings = true
    }

    private func requireKey(_ action: () -> Void) {
        if store.key.isEmpty { showSettings() } else { action() }
    }

    private func toggleRecord() {
        if holding { return }
        if store.recording {
            Task { await store.finishRecording() }
        } else {
            requireKey {
                inputFocused = false
                Task { await store.startRecording() }
            }
        }
    }

    private func uploadPhoto(_ photo: UIImage, destination: UUID) async {
        let longest = max(photo.size.width, photo.size.height)
        guard longest > 0 else { return }
        let factor = min(1, 2400 / longest)
        let size = CGSize(width: photo.size.width * factor, height: photo.size.height * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            photo.draw(in: CGRect(origin: .zero, size: size))
        }
        if let data = image.jpegData(compressionQuality: 0.90) {
            await store.addPhoto(data, destination: destination)
        } else {
            store.error = "照片转换失败。"
        }
    }
}

private struct EditMessageSheet: View {
    let originalText: String
    let onCancel: () -> Void
    let onSend: (String) -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(originalText: String, onCancel: @escaping () -> Void,
         onSend: @escaping (String) -> Void) {
        self.originalText = originalText
        self.onCancel = onCancel
        self.onSend = onSend
        _text = State(initialValue: originalText)
    }

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text("重新发送会清除这条消息之后的内容。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                TextEditor(text: $text)
                    .focused($focused)
                    .accessibilityLabel("消息内容")
            }
            .padding(.horizontal, 12)
            .navigationTitle("编辑消息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("重新发送") {
                        focused = false
                        onSend(trimmed)
                    }
                    .disabled(trimmed.isEmpty || trimmed == originalText)
                }
            }
        }
        .defaultFocus($focused, true)
    }
}

private struct SettingsPage: View {
    @Binding var key: String
    @Binding var richLayout: Bool
    @Binding var autoplay: Bool
    var save: () -> Void
    var close: () -> Void
    @AppStorage("voice") private var voice = "stella"
    @State private var showKey = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Group {
                            if showKey { TextField("sk-…", text: $key) }
                            else { SecureField("sk-…", text: $key) }
                        }
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button { showKey.toggle() } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showKey ? "隐藏密钥" : "显示密钥")
                    }
                    LabeledContent("模型", value: "DeepSeek V4.1 Flash")
                    Link("获取 DeepSeek API Key", destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                } header: {
                    Text("DeepSeek API")
                } footer: {
                    Text("密钥保存在本机钥匙串。对话、录音及附件会发送至 DeepSeek API，按 API 账户计费。")
                }
                Section("公开测试") {
                    NavigationLink("多模型实验室") { BetaLab() }
                }
                RateEditor()
                Section("对话") {
                    Toggle("保留文档图表", isOn: $richLayout)
                    Toggle("自动朗读回复", isOn: $autoplay)
                    Picker("朗读音色", selection: $voice) {
                        Text("Stella").tag("stella")
                        Text("Tide").tag("tide")
                    }
                }
            }
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭", action: close) }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).fontWeight(.semibold) }
            }
        }
    }
}

private struct CameraPicker: UIViewControllerRepresentable {
    let finish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (UIImage?) -> Void
        init(finish: @escaping (UIImage?) -> Void) { self.finish = finish }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finish(info[.originalImage] as? UIImage)
        }
    }
}


private struct RateEditor: View {
    @State private var hitText: String
    @State private var missText: String
    @State private var outputText: String
    @State private var peakText: String
    @State private var saved = false

    init() {
        let current = ModelRates.current
        _hitText = State(initialValue: Self.format(current.hit))
        _missText = State(initialValue: Self.format(current.miss))
        _outputText = State(initialValue: Self.format(current.output))
        _peakText = State(initialValue: Self.format(current.peak))
    }

    private static func format(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...8)))
    }

    private static func parse(_ text: String) -> Double? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "，", with: ".")
        guard !normalized.isEmpty, let value = Double(normalized),
              value.isFinite, value >= 0, value <= 1_000_000 else { return nil }
        return value
    }

    private var parsedRates: ModelRates? {
        guard let hit = Self.parse(hitText),
              let miss = Self.parse(missText),
              let output = Self.parse(outputText),
              let peak = Self.parse(peakText),
              peak >= 1, hit <= miss else { return nil }
        return ModelRates(hit: hit, miss: miss, output: output, peak: peak)
    }

    var body: some View {
        Section {
            DisclosureGroup("模型估算单价") {
                rate("缓存命中", $hitText)
                rate("缓存未命中", $missText)
                rate("输出", $outputText)
                rate("高峰倍数", $peakText)
                Button(saved ? "已应用" : "应用估算单价") {
                    guard let rates = parsedRates else { return }
                    UserDefaults.standard.set(try? JSONEncoder().encode(rates), forKey: "modelRates")
                    saved = true
                }.disabled(parsedRates == nil)
                Link("核对官方单价", destination: URL(string:"https://api-docs.deepseek.com/zh-cn/quick_start/pricing/")!)
                Text("空闲时段人民币／百万 Token，默认单价截至 2026-12-16。调整仅影响后续统计。").font(.caption)
            }
        }
    }
    private func rate(_ name: String, _ binding: Binding<String>) -> some View {
        LabeledContent(name) {
            TextField(name, text: binding)
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                .onChange(of: binding.wrappedValue) { _, _ in saved = false }
        }
    }
}

@MainActor
private struct BetaLab: View {
    @State private var provider = LabProvider.openAI
    @State private var model = LabProvider.openAI.preset
    @State private var effort = ""
    @State private var key = ""
    @State private var draft = ""
    @State private var turns: [Turn] = []
    @State private var failure: String?
    @State private var running: Task<Void,Never>?
    @State private var current = UUID()

    private struct Turn: Identifiable {
        let id = UUID()
        let prompt: String
        let answer: String
        let usage: String
    }

    var body: some View {
        Form {
            Section {
                Picker("服务商", selection: $provider) {
                    ForEach(LabProvider.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
                }
                .onChange(of: provider) { _, p in
                    reset()
                    key = LabVault.load(p)
                    model = p.preset
                }
                TextField("模型 ID", text: $model).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: model) { _, _ in reset() }
                let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
                let levels = provider.levels(trimmedModel)
                if trimmedModel != provider.preset { Button("恢复预设模型") { model = provider.preset } }
                if !levels.isEmpty {
                    let options = [""] + levels
                    ReasoningSlider(labels: options.map { $0.isEmpty ? "官方默认" : $0 },
                                    index: options.firstIndex(of: effort) ?? 0,
                                    model: trimmedModel) { index in
                        guard options.indices.contains(index) else { return }
                        if effort != options[index] { effort = options[index] }
                    }
                    .id(trimmedModel)
                    .padding(.vertical, 8)
                } else { LabeledContent("推理", value: "官方默认") }
                SecureField("此服务商的 API Key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("删除已保存密钥", role: .destructive) {
                    if LabVault.save("", provider) { key = ""; reset() }
                    else { failure = "无法删除密钥" }
                }
            } header: { Text("实验性 · 尚未通过真实 API 验证") }
            footer: {
                Text("发送时密钥存入本机钥匙串。本页当前会话将发送至 \(provider.host)，按该平台 API 计费。仅支持文字，关闭页面或切换服务商、模型后清空。")
            }.disabled(running != nil)
            ForEach(turns) { turn in
                Section {
                    Text(turn.prompt).foregroundStyle(.secondary)
                    Text(turn.answer).textSelection(.enabled)
                    Text(turn.usage).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                if let failure { Text(failure).foregroundStyle(.red) }
                TextField("输入测试消息", text: $draft, axis: .vertical).lineLimit(1...6).disabled(running != nil)
                if running != nil {
                    HStack { ProgressView(); Text("等待回复…"); Spacer(); Button("停止") { stop() } }
                } else {
                    Button("发送至 \(provider.rawValue)") { send() }
                        .disabled(key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
                                  || model.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
                                  || draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    if !turns.isEmpty { Button("清空对话", role: .destructive) { reset() } }
                }
            }
        }
        .navigationTitle("多模型实验室")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { key = LabVault.load(provider) }
        .onDisappear { stop(); key = "" }
    }

    private func stop() {
        current = UUID()
        running?.cancel()
        running = nil
    }
    private func reset() {
        stop()
        effort = ""
        turns = []
        draft = ""
        failure = nil
    }
    private func send() {
        guard running == nil else { return }
        let p = provider
        let question = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        let token = key.trimmingCharacters(in:.whitespacesAndNewlines)
        let modelID = model.trimmingCharacters(in:.whitespacesAndNewlines)
        var messages: [[String:String]] = []
        for turn in turns {
            messages.append(["role":"user","content":turn.prompt])
            messages.append(["role":"assistant","content":turn.answer])
        }
        messages.append(["role":"user","content":question])
        failure = nil
        do {
            let request = try p.request(key:token, model:modelID, effort:effort, messages:messages)
            guard LabVault.save(token,p) else { throw LabError("钥匙串保存失败，未发送。") }
            let id = UUID()
            current = id
            running = Task { @MainActor in
                let session = URLSession(configuration:.ephemeral, delegate:LabNoRedirect(), delegateQueue:nil)
                defer {
                    session.invalidateAndCancel()
                    if current == id { running = nil }
                }
                do {
                    try Task.checkCancellation()
                    let (data,response) = try await session.data(for:request)
                    guard current == id, !Task.isCancelled else { return }
                    let result = try p.decode(data,status:(response as? HTTPURLResponse)?.statusCode ?? 0)
                    turns.append(Turn(prompt:question,answer:result.0,usage:result.1))
                    draft = ""
                } catch {
                    if current == id && !Task.isCancelled {
                        failure = (error as? LabError)?.errorDescription ?? "网络或响应异常，未自动重试。"
                    }
                }
            }
        } catch { failure = error.localizedDescription }
    }
}

private struct ReasoningPicker: View {
    let levels: [ThinkingEffort]
    let selection: ThinkingEffort
    let enabled: Bool
    let select: (ThinkingEffort) -> Void
    @Environment(\.dismiss) private var dismiss

    private var position: Int {
        levels.firstIndex(of: selection) ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Text("推理等级").font(.headline)
                    Spacer()
                    Button("完成") { dismiss() }
                }
                ReasoningSlider(labels: levels.map { $0.label },
                                index: position,
                                model: DeepSeekAPI.model == "deepseek-flash" ? "DeepSeek V4.1 Flash" : DeepSeekAPI.model,
                                enabled: enabled) { index in
                    guard levels.indices.contains(index) else { return }
                    if index != position || !enabled { select(levels[index]) }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
            .frame(maxWidth: 540)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}
