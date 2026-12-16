import Foundation

@main
struct ImportChecks {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("汐光 试验.TXT")
        let bytes = Data("文件内容，不只是文件名".utf8)
        try bytes.write(to: path)
        let item = try ImportedDocument(url: path)
        try FileManager.default.removeItem(at: path)
        let loaded = try item.read()
        precondition(loaded == bytes && item.ext == "txt")
        precondition((try? ImportedDocument(url: path)) == nil)
        try Data().write(to: path)
        precondition((try? ImportedDocument(url: path).read()) == nil)
        let handle = try FileHandle(forWritingTo: path)
        try handle.truncate(atOffset: UInt64(ImportedDocument.limit + 1))
        try handle.close()
        precondition((try? ImportedDocument(url: path).read()) == nil)
        let archive = folder.appendingPathComponent("test.ZIP")
        try bytes.write(to: archive)
        precondition((try? ImportedDocument(url: archive)) == nil)
        print("Import checks passed: temporary copy, Unicode, missing, empty, oversized, archive")
    }
}
