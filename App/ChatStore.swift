import AVFoundation
import Combine
import Foundation
import Security
import UIKit

@MainActor
final class ChatStore: ObservableObject {
    struct Generation {
        var reply: Message
        var searching = false
        var teamStatus: String?
    }

    @Published private(set) var chats: [Conversation] = []
    @Published private(set) var selected: UUID?
    @Published private(set) var activeGeneration: Generation?
    @Published private(set) var working = false
    @Published private(set) var recording = false
    @Published private(set) var readingMessageID: UUID?
    @Published var error: String?
    @Published var key = ""
    private struct ComposerDraft: Codable {
        let text: String
        let attachments: [Attachment]
    }
    private var drafts: [String: ComposerDraft] = [:]
    private var draftKey: String { selected?.uuidString ?? "new" }
    private var restoringDraft = false
    private var draftsDirty = false
    private var mayWriteDrafts = true
    private var draftSaveTask: Task<Void, Never>?
    private let draftsURL = URL.applicationSupportDirectory.appendingPathComponent("DeepSeekAPI/drafts.json")
    @Published var draft = "" { didSet { updateDraft() } }
    @Published var attachments: [Attachment] = [] { didSet { updateDraft() } }
    @Published var autoplay = UserDefaults.standard.bool(forKey: "autoplay") {
        didSet {
            UserDefaults.standard.set(autoplay, forKey: "autoplay")
            if !autoplay { stopSpeech() }
        }
    }

    private let historyURL = URL.applicationSupportDirectory.appendingPathComponent("DeepSeekAPI/chats.json")
    private var generations: [UUID: Generation] = [:]
    private var responseTasks: [UUID: Task<Void, Never>] = [:]
    private var generationBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var backgroundDeadline: ContinuousClock.Instant?
    private var backgroundStopTask: Task<Void, Never>?
    private var recorder: AVAudioRecorder?
    private var recorderDelegate: RecorderDelegate?
    private var recordingID: UUID?
    private var player: AVAudioPlayer?
    private var playbackDelegate: PlaybackDelegate?
    private var speechTask: Task<Void, Never>?
    private var speechID: UUID?
    private var mayWriteHistory = true
    private(set) var draftID = UUID()

    var activeChat: Conversation? { chats.first { $0.id == selected } }
    var messages: [Message] { activeChat?.messages ?? [] }

    init() {
        key = Keychain.load()
        do {
            if FileManager.default.fileExists(atPath: draftsURL.path) {
                drafts = try JSONDecoder().decode([String: ComposerDraft].self, from: Data(contentsOf: draftsURL))
                restoreDraft()
            }
        } catch {
            mayWriteDrafts = false
            if self.error == nil { self.error = "无法读取本机草稿。" }
        }

        do {
            if FileManager.default.fileExists(atPath: historyURL.path) {
                chats = try JSONDecoder().decode([Conversation].self, from: Data(contentsOf: historyURL))
                for chatIndex in chats.indices {
                    if let last = chats[chatIndex].messages.last, last.isUser {
                        chats[chatIndex].messages.append(Message(isUser: false, text: "", issue: "上次生成已中断。"))
                    }
                }
            }
        } catch {
            mayWriteHistory = false
            self.error = "无法读取本机对话记录，本次打开期间将暂停写入历史。"
        }
    }

    private func restoreDraft() {
        restoringDraft = true
        draft = drafts[draftKey]?.text ?? ""
        attachments = drafts[draftKey]?.attachments ?? []
        restoringDraft = false
    }

    private func updateDraft() {
        guard !restoringDraft else { return }
        drafts[draftKey] = draft.isEmpty && attachments.isEmpty
            ? nil : ComposerDraft(text: draft, attachments: attachments)
        draftsDirty = true
        draftSaveTask?.cancel()
        draftSaveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch { return }
            self?.persistDrafts()
        }
    }

    private func persistDrafts() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        guard mayWriteDrafts, draftsDirty else { return }
        do {
            try FileManager.default.createDirectory(at: draftsURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(drafts).write(to: draftsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            draftsDirty = false
        } catch { self.error = "无法保存本机草稿。\(error.localizedDescription)" }
    }

    func saveKey(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            error = "API Key 中不能有空格或换行。"
            return false
        }
        guard Keychain.save(trimmed) else {
            error = "无法保存 API Key 到钥匙串。"
            return false
        }
        key = trimmed
        return true
    }

    func open(_ id: UUID?) {
        guard selected != id else { return }
        persistDrafts()
        selected = id
        activeGeneration = id.flatMap { generations[$0] }
        draftID = UUID()
        restoreDraft()
        stopSpeech()
    }

    func newChat() { open(nil) }

    func rename(_ id: UUID, to value: String) {
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let index = chats.firstIndex(where: { $0.id == id }) else { return }
        chats[index].title = String(title.prefix(100))
        persist()
    }

    func delete(_ id: UUID) {
        responseTasks.removeValue(forKey: id)?.cancel()
        setGeneration(nil, for: id)
        chats.removeAll { $0.id == id }
        drafts[id.uuidString] = nil
        draftsDirty = true
        if selected == id { newChat() }
        persistDrafts()
        persist()
        if generations.isEmpty {
            clearBackgroundDeadline()
            endGenerationBackgroundTask()
        }
    }

    func send(effort: ThinkingEffort?, search: Bool) {
        guard activeGeneration == nil, !working, !recording, !key.isEmpty else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        drafts[draftKey] = nil
        draftsDirty = true
        let userMessage = Message(isUser: true, text: text, attachments: attachments)
        let id: UUID
        if let selected, let index = chats.firstIndex(where: { $0.id == selected }) {
            chats[index].messages.append(userMessage)
            id = selected
        } else {
            let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init)
            let chat = Conversation(title: String((firstLine ?? attachments.first?.name ?? "新对话").prefix(35)),
                                    messages: [userMessage])
            chats.insert(chat, at: 0)
            id = chat.id
            selected = id
        }
        restoreDraft()
        persistDrafts()
        generate(id, effort: effort, search: search)
    }

    func retry(effort: ThinkingEffort?, search: Bool) {
        guard activeGeneration == nil, !working, !recording, !key.isEmpty,
              let selected, let index = chats.firstIndex(where: { $0.id == selected }),
              let last = chats[index].messages.last, !last.isUser else { return }
        generate(selected, effort: effort, search: search, retrying: true)
    }

    func resendEdited(_ messageID: UUID, in chatID: UUID, text: String,
                      effort: ThinkingEffort?, search: Bool) -> Bool {
        let edited = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard selected == chatID, activeGeneration == nil, !working, !recording, !key.isEmpty,
              !edited.isEmpty, let chatIndex = chats.firstIndex(where: { $0.id == chatID }) else { return false }
        let chat = chats[chatIndex]
        guard let messageIndex = chat.messages.firstIndex(where: { $0.id == messageID && $0.isUser }),
              edited != chat.messages[messageIndex].text else { return false }

        var history = Array(chat.messages.prefix(through: messageIndex))
        history[messageIndex].text = edited
        chats[chatIndex].messages = history
        generate(chatID, effort: effort, search: search)
        return true
    }

    func stop() {
        guard let selected else { return }
        responseTasks[selected]?.cancel()
    }

    private func setGeneration(_ generation: Generation?, for id: UUID) {
        generations[id] = generation
        if selected == id { activeGeneration = generation }
    }

    private func generate(_ id: UUID, effort: ThinkingEffort?, search: Bool, retrying: Bool = false, continuing: Bool = false) {
        guard generations[id] == nil, let index = chats.firstIndex(where: { $0.id == id }) else { return }
        stopSpeech()
        chats[index].updated = Date()
        var history = chats[index].messages.filter { $0.isUser || ($0.hasText && $0.superseded != true) }
        if retrying, let lastUser = history.lastIndex(where: { $0.isUser }) {
            history = Array(history.prefix(through: lastUser))
        }
        let service = DeepSeekAPI(key: key)
        let pendingReply = Message(isUser: false, text: "", superseded: retrying ? true : nil)
        let initial = Generation(reply: pendingReply)
        setGeneration(initial, for: id)
        beginGenerationBackgroundTask()
        persist()
        responseTasks[id] = Task {
            var result = pendingReply
            var latest = initial
            var lengthTruncated = false
            let usage = UsageLedger { [weak self] entries in
                guard let self, var current = self.generations[id], current.reply.id == pendingReply.id else { return }
                current.reply.turnUsage = entries
                self.setGeneration(current, for: id)
                self.persist()
            }
            do {
                try Task.checkCancellation()
                try await service.stream(history, effort: effort, search: search, usage: usage) { event in
                    self.stopExpiredBackgroundGenerations()
                    guard !Task.isCancelled, self.generations[id]?.reply.id == pendingReply.id else { return }
                    result.text += event.text
                    result.reasoning += event.reasoning
                    if let toolHistory = event.toolHistory { result.toolHistory = mergedHistory(result.toolHistory, toolHistory) }
                    if let searching = event.searching { latest.searching = searching }
                    if let status = event.teamStatus { latest.teamStatus = status }
                    if let notice = event.teamNotice { result.teamNotice = notice }
                    for source in event.sources where !result.sources.contains(where: { $0.url == source.url }) {
                        result.sources.append(source)
                    }
                    if event.finish == "length" {
                        lengthTruncated = true
                        result.issue = "已达到输出长度上限。"
                    }
                    result.turnUsage = self.generations[id]?.reply.turnUsage
                    latest.reply = result
                    self.setGeneration(latest, for: id)
                }
                try Task.checkCancellation()
                if !result.hasText, result.issue == nil {
                    result.issue = "未收到正文，可以重新生成。"
                }
            } catch {
                lengthTruncated = false
                result.issue = Task.isCancelled ? "已停止生成" : error.localizedDescription
            }
            result.turnUsage = await usage.entries
            guard self.generations[id]?.reply.id == pendingReply.id else { return }
            if let index = self.chats.firstIndex(where: { $0.id == id }) {
                if retrying && result.hasText && (result.issue == nil || lengthTruncated) {
                    result.superseded = nil
                    for i in self.chats[index].messages.indices.reversed() {
                        if self.chats[index].messages[i].isUser { break }
                        self.chats[index].messages[i].superseded = true
                    }
                } else if retrying { result.superseded = true }
                self.chats[index].messages.append(result)
                self.persist()
            }
            self.setGeneration(nil, for: id)
            self.responseTasks.removeValue(forKey: id)
            if self.generations.isEmpty {
                self.clearBackgroundDeadline()
                self.endGenerationBackgroundTask()
            }
            if self.autoplay, self.selected == id, result.issue == nil { self.speak(result) }
        }
    }

    func checkpointBeforeSuspension() {
        persistDrafts()
        guard !generations.isEmpty, backgroundDeadline == nil else { historyQueue.sync {}; return }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3600))
        backgroundDeadline = deadline
        backgroundStopTask = Task { [weak self] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            self?.stopExpiredBackgroundGenerations()
        }
        beginGenerationBackgroundTask()
        persist()
        historyQueue.sync {}
    }

    func resumeFromBackground() {
        stopExpiredBackgroundGenerations()
        clearBackgroundDeadline()
        if !generations.isEmpty { beginGenerationBackgroundTask() }
    }

    private func beginGenerationBackgroundTask() {
        guard generationBackgroundTask == .invalid else { return }
        generationBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "生成聊天回复") { [weak self] in
            guard let self else { return }
            self.persist()
            self.historyQueue.sync {}
            self.endGenerationBackgroundTask()
        }
    }

    private func endGenerationBackgroundTask() {
        guard generationBackgroundTask != .invalid else { return }
        let identifier = generationBackgroundTask
        generationBackgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(identifier)
    }

    private func clearBackgroundDeadline() {
        backgroundDeadline = nil
        backgroundStopTask?.cancel()
        backgroundStopTask = nil
    }

    private func stopExpiredBackgroundGenerations() {
        guard let backgroundDeadline, ContinuousClock().now >= backgroundDeadline else { return }
        clearBackgroundDeadline()
        defer { endGenerationBackgroundTask() }

        for task in responseTasks.values { task.cancel() }
        responseTasks.removeAll()
        for index in chats.indices {
            guard var partial = generations[chats[index].id]?.reply,
                  chats[index].messages.last?.id != partial.id else { continue }
            partial.issue = "生成已中断。"
            chats[index].messages.append(partial)
        }
        generations.removeAll()
        activeGeneration = nil
        persist()
        historyQueue.sync {}
    }

    @Published private(set) var uploadingName: String?

    func addFile(_ document: ImportedDocument, rich: Bool) async {
        guard !key.isEmpty else { error = "请先配置 API Key。"; return }
        guard !working else { error = "请等待当前操作完成后重新添加文件。"; return }
        guard attachments.count < 10 else { error = "每条消息最多添加 10 个附件。"; return }
        let target = draftKey
        let uploadKey = key
        working = true
        uploadingName = document.name
        defer { working = false; uploadingName = nil }
        do {
            let item = try await document.send(to: DeepSeekAPI(key: uploadKey), rich: rich)
            guard key == uploadKey else { error = "密钥已变化，请重新添加文件。"; return }
            if target == draftKey {
                attachments.append(item)
            } else {
                guard chats.contains(where: { $0.id.uuidString == target }) || target == "new" else {
                    error = "原对话已删除，附件未添加。"
                    return
                }
                let previous = drafts[target]
                var items = previous?.attachments ?? []
                guard items.count < 10 else { error = "原草稿附件已满。"; return }
                items.append(item)
                drafts[target] = ComposerDraft(text: previous?.text ?? "", attachments: items)
                draftsDirty = true
                persistDrafts()
                error = "文件已添加到原对话草稿。"
            }
        } catch { self.error = "\(document.name) · \(error.localizedDescription)" }
    }

    func addPhoto(_ data: Data, destination: UUID) async {
        guard destination == draftID else { return }
        guard !key.isEmpty else { error = "请先配置 API Key。"; return }
        guard !working else { error = "请等待当前操作完成后重新添加照片。"; return }
        guard attachments.count < 10 else { error = "每条消息最多添加 10 个附件。"; return }
        let target = draftKey
        let uploadKey = key
        working = true
        uploadingName = "照片.jpg"
        defer { working = false; uploadingName = nil }
        do {
            guard data.count <= 32 * 1024 * 1024 else {
                throw DeepSeekAPI.Failure(message: "此版本单个附件上限为 32 MiB。")
            }
            let item = try await DeepSeekAPI(key: uploadKey).upload(name: "照片.jpg", mime: "image/jpeg",
                                                                    data: data, photo: true, rich: false)
            guard key == uploadKey else { error = "密钥已变化，请重新添加照片。"; return }
            if target == draftKey {
                attachments.append(item)
            } else {
                guard chats.contains(where: { $0.id.uuidString == target }) || target == "new" else {
                    error = "原对话已删除，照片未添加。"
                    return
                }
                let previous = drafts[target]
                var items = previous?.attachments ?? []
                guard items.count < 10 else { error = "原草稿附件已满。"; return }
                items.append(item)
                drafts[target] = ComposerDraft(text: previous?.text ?? "", attachments: items)
                draftsDirty = true
                persistDrafts()
                error = "照片已添加到原对话草稿。"
            }
        } catch { self.error = error.localizedDescription }
    }

    func startRecording() async {
        guard !key.isEmpty, !recording, !working else { return }
        working = true
        defer { working = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            error = "请在 iPhone 设置中给此 App 开启麦克风权限。"
            return
        }
        stopSpeech()
        var recordingURL: URL?
        var sessionActivated = false
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
            sessionActivated = true
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
            recordingURL = url
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsFloatKey: false
            ])
            let id = UUID()
            let delegate = RecorderDelegate { [weak self] success in
                Task { @MainActor in
                    guard let self, self.recordingID == id else { return }
                    await self.finishRecording(discard: !success)
                    if !success { self.error = "录音中断，请重试。" }
                }
            }
            recorder.delegate = delegate
            guard recorder.record(forDuration: 119) else {
                recorder.delegate = nil
                throw DeepSeekAPI.Failure(message: "麦克风录音启动失败。")
            }
            self.recorder = recorder
            self.recorderDelegate = delegate
            self.recordingID = id
            recording = true
        } catch {
            if let recordingURL { try? FileManager.default.removeItem(at: recordingURL) }
            if sessionActivated {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
            self.error = error.localizedDescription
        }
    }

    func finishRecording(discard: Bool = false) async {
        guard let recorder else { return }
        self.recorder = nil
        self.recorderDelegate = nil
        self.recordingID = nil
        recording = false
        recorder.delegate = nil
        recorder.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        defer { try? FileManager.default.removeItem(at: recorder.url) }
        guard !discard, !key.isEmpty else { return }
        working = true
        let target = draftID
        defer { working = false }
        do {
            let audio = try Data(contentsOf: recorder.url)
            guard audio.count > 44 else { return }
            let result = try await DeepSeekAPI(key: key).transcribe(audio)
            if target == draftID, !result.isEmpty {
                draft += draft.isEmpty ? result : " " + result
            }
        } catch { self.error = error.localizedDescription }
    }

    func toggleSpeech(for message: Message) {
        if readingMessageID == message.id {
            stopSpeech()
        } else {
            speak(message)
        }
    }

    private func speak(_ message: Message) {
        guard !key.isEmpty, !message.text.isEmpty, !recording else { return }
        stopSpeech()
        let id = UUID()
        let service = DeepSeekAPI(key: key)
        let voice = UserDefaults.standard.string(forKey: "voice") ?? "stella"
        let text = String(message.text.prefix(8000))
        speechID = id
        readingMessageID = message.id
        speechTask = Task {
            do {
                let audio = try await service.speech(text, voice: voice)
                try Task.checkCancellation()
                guard self.speechID == id else { return }
                guard !audio.isEmpty else {
                    throw DeepSeekAPI.Failure(message: "DeepSeek 未返回可朗读的音频。")
                }
                let player = try AVAudioPlayer(data: Self.wav(audio))
                let delegate = PlaybackDelegate { [weak self] success in
                    Task { @MainActor in
                        guard let self, self.speechID == id else { return }
                        self.stopSpeech()
                        if !success { self.error = "朗读音频播放失败。" }
                    }
                }
                self.player = player
                self.playbackDelegate = delegate
                player.delegate = delegate
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback)
                try session.setActive(true)
                guard player.play() else {
                    throw DeepSeekAPI.Failure(message: "无法播放朗读音频。")
                }
                self.speechTask = nil
            } catch {
                guard self.speechID == id else { return }
                let cancelled = Task.isCancelled
                self.stopSpeech()
                if !cancelled { self.error = error.localizedDescription }
            }
        }
    }

    func stopSpeech() {
        speechID = nil
        readingMessageID = nil
        speechTask?.cancel()
        speechTask = nil
        if let player {
            player.delegate = nil
            player.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        player = nil
        playbackDelegate = nil
    }

    private static func wav(_ pcm: Data) -> Data {
        var header = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { header.append(contentsOf: $0) }
        }
        append(UInt32(pcm.count + 36))
        header.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(24_000))
        append(UInt32(48_000))
        append(UInt16(2))
        append(UInt16(16))
        header.append(contentsOf: "data".utf8)
        append(UInt32(pcm.count))
        header.append(pcm)
        return header
    }

    private let historyQueue = DispatchQueue(label: "xiguang.history", qos: .utility)
    private var pendingWrite: DispatchWorkItem?
    private func persist() {
        guard mayWriteHistory else { return }
        do {
            try FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let snapshot = chats.map { chat in
                guard var partial = generations[chat.id]?.reply, chat.messages.last?.id != partial.id,
                      partial.superseded == true || !partial.text.isEmpty || !partial.reasoning.isEmpty || partial.turnUsage != nil else { return chat }
                var savedChat = chat
                partial.issue = "上次生成已中断。"
                savedChat.messages.append(partial)
                return savedChat
            }
            pendingWrite?.cancel()
            let destination = historyURL
            let item = DispatchWorkItem { [weak self] in
                do {
                    try JSONEncoder().encode(snapshot).write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                } catch {
                    let detail = error.localizedDescription
                    Task { @MainActor in self?.error = "无法保存本机对话。" + detail }
                }
            }
            pendingWrite = item
            historyQueue.async(execute: item)
        } catch { self.error = "无法保存本机对话。\(error.localizedDescription)" }
    }
}

private final class RecorderDelegate: NSObject, AVAudioRecorderDelegate {
    private let didEnd: @Sendable (Bool) -> Void

    init(didEnd: @escaping @Sendable (Bool) -> Void) {
        self.didEnd = didEnd
    }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        didEnd(flag)
    }

    func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        didEnd(false)
    }
}

private final class PlaybackDelegate: NSObject, AVAudioPlayerDelegate {
    private let didEnd: @Sendable (Bool) -> Void

    init(didEnd: @escaping @Sendable (Bool) -> Void) {
        self.didEnd = didEnd
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        didEnd(flag)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        didEnd(false)
    }
}

private enum Keychain {
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "com.deepseekapi.ios",
        kSecAttrAccount as String: "DeepSeekAPIKey"
    ]

    static func load() -> String {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func save(_ value: String) -> Bool {
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}



enum LabVault {
    static func query(_ p: LabProvider) -> [String: Any] { [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "com.deepseekapi.ios",
        kSecAttrAccount as String: "beta." + p.host
    ] }

    static func load(_ p: LabProvider) -> String {
        var search = query(p)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func save(_ value: String, _ p: LabProvider) -> Bool {
        let query = Self.query(p)
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

