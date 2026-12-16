import Foundation

// Open the imported copy during the delegate callback. The descriptor stays valid
// even if the provider removes its temporary URL while the sheet is closing.
struct ImportedDocument: Sendable {
    let name: String
    let ext: String
    let handle: FileHandle
    static let limit = 32 * 1024 * 1024

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ detail: String) { errorDescription = detail }
    }

    init(url: URL) throws {
        name = url.lastPathComponent
        ext = url.pathExtension.lowercased()
        if ["zip", "rar", "7z", "tar", "gz"].contains(ext) {
            throw Problem("请先解压缩，再添加要发送的文件。")
        }
        guard url.isFileURL else { throw Problem("请先将文件下载到本机。") }
        handle = try FileHandle(forReadingFrom: url)
    }

    func read() throws -> Data {
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        guard length > 0 else { throw Problem("文件为空，请选择有内容的文件。") }
        guard length <= UInt64(Self.limit) else { throw Problem("单个附件上限为 32 MiB。") }
        try handle.seek(toOffset: 0)
        let data = try handle.read(upToCount: Int(length) + 1) ?? Data()
        guard data.count == Int(length) else { throw Problem("文件读取不完整，请重新选择。") }
        return data
    }
}

#if canImport(UIKit)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension ImportedDocument {
    func send(to service: DeepSeekAPI, rich: Bool) async throws -> Attachment {
        let data = try await Task.detached(priority: .userInitiated) { try self.read() }.value
        try Task.checkCancellation()
        let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        let image = ["jpg", "jpeg", "png", "webp", "gif"].contains(ext)
        let result = try await service.upload(name: name, mime: mime, data: data, photo: image, rich: rich)
        guard !result.remoteID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Problem("上传未返回有效的文件标识，请重新添加。")
        }
        return result
    }
}

private struct FileSheet: UIViewControllerRepresentable {
    let complete: (Result<ImportedDocument, Error>?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(complete) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var callback: ((Result<ImportedDocument, Error>?) -> Void)?
        init(_ completion: @escaping (Result<ImportedDocument, Error>?) -> Void) {
            callback = completion
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            callback?(nil)
            callback = nil
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            defer { callback = nil }
            guard let url = urls.first else {
                callback?(.failure(ImportedDocument.Problem("文件提供方没有返回文件，请重新选择。")))
                return
            }
            callback?(Result { try ImportedDocument(url: url) })
        }
    }
}

struct AttachmentImport: ViewModifier {
    @Binding var presented: Bool
    let onError: (String) -> Void
    let selected: (ImportedDocument) -> Void
    @State private var pending: Result<ImportedDocument, Error>?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $presented, onDismiss: {
            guard let result = pending else { return }
            pending = nil
            switch result {
            case .success(let document): selected(document)
            case .failure(let error): onError("无法添加文件 · " + error.localizedDescription)
            }
        }) {
            FileSheet { result in
                pending = result
                presented = false
            }
        }
    }
}
#endif
