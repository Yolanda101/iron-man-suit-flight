import Foundation

/// Only the packaged player has a protected runtime asset. SwiftPM builds
/// resolve an explicitly supplied local file or the default importer output.
enum SuitAsset {
    static func data(from url: URL?) throws -> Data {
        #if PACKAGED_PLAYER
        if url == nil { return try BundledFlightAsset.read() }
        #endif
        let file = url ?? URL(fileURLWithPath: "LocalAssets/Mark7/Mark7.glb")
        guard file.isFileURL, FileManager.default.isReadableFile(atPath: file.path) else {
            throw LabError("""
            Mark 7 is missing. See Docs/Mark7.md to import a licensed copy.
            To fly without building assets, download the Mac player from GitHub Releases.
            缺少 Mark 7 本地模型。请按 Docs/Mark7.md 导入，或下载 GitHub Release 中的 Mac 体验版。
            """)
        }
        let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize,
              (28...268_435_456).contains(size) else {
            throw LabError("Expected a regular GLB file smaller than 256 MiB.")
        }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }
}
