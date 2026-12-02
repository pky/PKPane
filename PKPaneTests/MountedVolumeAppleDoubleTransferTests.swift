import Darwin
import Foundation
import Testing

@testable import PKPane

@Suite
struct MountedVolumeAppleDoubleTransferTests {
  @Test("NASへの新規ツリー転送では対になるAppleDouble側車を除く")
  func skipsPairedSidecarsWhenCopyingNewTree() async throws {
    try await expectMountedCopy(mergingExistingDirectory: false)
  }

  @Test("NASへのツリー転送再開では対になるAppleDouble側車を除く")
  func skipsPairedSidecarsWhenMergingExistingTree() async throws {
    try await expectMountedCopy(mergingExistingDirectory: true)
  }

  @Test("非マウントのストリーム転送先には対になるAppleDouble側車も送る")
  func preservesPairedSidecarsForStreamDestination() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let payload = root.appending(path: "Payload", directoryHint: .isDirectory)
    try writeSourceTree(at: payload)
    let source = LocalFileProvider()
    let item = try source.item(at: payload)
    let target = StreamTransferProvider()
    let parent = FileLocation(remotePath: "/target", providerID: target.id)

    try await ProviderFileTransferService().copyTree(
      item: item, from: source, toDirectory: parent, using: target)

    for (path, bytes) in pairedSidecars {
      let destination = FileLocation(remotePath: "/target/Payload/\(path)", providerID: target.id)
      let actual = await target.writtenData(at: destination)
      #expect(actual == bytes, "\(path) の内容")
    }
  }

  @Test("NASのマウント経由書き込みは長すぎるファイル名をENAMETOOLONGで報告する")
  func reportsNameTooLongFromMountedWrite() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let target = MountedVolumeProvider(volumeURL: root, sharePathResolver: { _ in nil })
    let fileURL = root.appending(path: String(repeating: "a", count: 300))
    let destination = FileLocation(localURL: fileURL, providerID: target.id)
    let chunks = AsyncThrowingStream<Data, Error> { continuation in
      continuation.yield(Data("書き込む内容".utf8))
      continuation.finish()
    }

    do {
      try await target.writeFileChunks(chunks, to: destination, replacingExisting: false) { _ in }
      Issue.record("300文字のファイル名への書き込みが成功した")
    } catch {
      let cocoaCode = (error as? CocoaError)?.code
      #expect(cocoaCode != .fileNoSuchFile && cocoaCode != .fileReadNoSuchFile)
      #expect((error as? POSIXError)?.code == .ENAMETOOLONG, "実際のエラー: \(error)")
    }
  }

  @Test("NASのマウント経由書き込みは書き込み権限の不足をEACCESで報告する")
  func reportsPermissionDeniedFromMountedWrite() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let directory = root.appending(path: "read-only", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
    defer { #expect(chmod(directory.path, 0o755) == 0) }
    try #require(chmod(directory.path, 0o555) == 0)

    let target = MountedVolumeProvider(volumeURL: root, sharePathResolver: { _ in nil })
    let fileURL = directory.appending(path: "report.txt")
    let destination = FileLocation(localURL: fileURL, providerID: target.id)
    let chunks = AsyncThrowingStream<Data, Error> { continuation in
      continuation.yield(Data("書き込む内容".utf8))
      continuation.finish()
    }

    do {
      try await target.writeFileChunks(chunks, to: destination, replacingExisting: false) { _ in }
      Issue.record("読み取り専用ディレクトリへの書き込みが成功した")
    } catch {
      let cocoaCode = (error as? CocoaError)?.code
      #expect(cocoaCode != .fileNoSuchFile && cocoaCode != .fileReadNoSuchFile)
      #expect((error as? POSIXError)?.code == .EACCES, "実際のエラー: \(error)")
    }
  }

  private let copiedFiles: [String: Data] = [
    "movie.mp4": Data("動画".utf8),
    "notes.txt": Data("メモ".utf8),
    "._orphan.bin": Data("対のない側車".utf8),
    "sub/clip.mov": Data("短い動画".utf8),
  ]

  private let pairedSidecars: [String: Data] = [
    "._movie.mp4": Data("動画の側車".utf8),
    "sub/._clip.mov": Data("短い動画の側車".utf8),
  ]

  private func writeSourceTree(at payload: URL) throws {
    try FileManager.default.createDirectory(
      at: payload.appending(path: "sub", directoryHint: .isDirectory),
      withIntermediateDirectories: true)
    for (path, bytes) in copiedFiles {
      try bytes.write(to: payload.appending(path: path))
    }
    for (path, bytes) in pairedSidecars {
      try bytes.write(to: payload.appending(path: path))
    }
  }

  private func expectMountedCopy(mergingExistingDirectory: Bool) async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let sourcePayload = root.appending(path: "source/Payload", directoryHint: .isDirectory)
    try writeSourceTree(at: sourcePayload)
    let mount = root.appending(path: "mount", directoryHint: .isDirectory)
    let targetPayload = mount.appending(path: "Payload", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: mergingExistingDirectory ? targetPayload : mount, withIntermediateDirectories: true)
    let source = LocalFileProvider()
    let item = try source.item(at: sourcePayload)
    let target = MountedVolumeProvider(volumeURL: mount, sharePathResolver: { _ in nil })
    let parent = FileLocation(localURL: mount, providerID: target.id)

    try await ProviderFileTransferService().copyTree(
      item: item, from: source, toDirectory: parent, using: target,
      mergingExistingDirectory: mergingExistingDirectory)

    for (path, bytes) in copiedFiles {
      let actual = try Data(contentsOf: targetPayload.appending(path: path))
      #expect(actual == bytes, "\(path) の内容")
    }
    for path in pairedSidecars.keys.sorted() {
      let fileURL = targetPayload.appending(path: path)
      #expect(!FileManager.default.fileExists(atPath: fileURL.path), "\(path) が転送された")
    }
    let subdirectory = targetPayload.appending(path: "sub", directoryHint: .isDirectory)
    let directories = [mount, targetPayload, subdirectory]
    let entries = try directories.flatMap(FileSystemDirectoryEntries.children)
    let temporaryFiles = entries.map(\.lastPathComponent).filter {
      $0.hasPrefix(".") && $0.contains(".pkpane-transfer-")
    }
    #expect(temporaryFiles.isEmpty)
  }

  private actor StreamTransferProvider: FileStreamTransferProvider, FileTransferCommitProvider {
    nonisolated let id = FileProviderID(rawValue: "stream-destination")
    nonisolated let connectionID: FileProviderConnectionID? = nil
    nonisolated let capabilities: FileProviderCapabilities = [.write]
    private var writes: [FileLocation: Data] = [:]

    func contents(of _: FileLocation) async throws -> [FileItem] { [] }
    nonisolated func parent(of _: FileLocation) -> FileLocation? { nil }
    nonisolated func breadcrumbs(
      for _: FileLocation,
      constrainedTo _: FileLocation?
    ) -> [FileBrowserBreadcrumb] { [] }
    func createDirectory(named _: String, in _: FileLocation) async throws {}
    func rename(_: FileItem, to _: String) async throws {}
    func delete(_: FileItem) async throws {}

    nonisolated func fileChunks(
      for _: FileItem,
      chunkSize _: Int
    ) -> AsyncThrowingStream<Data, Error> {
      AsyncThrowingStream { continuation in
        continuation.finish(throwing: ProviderFileTransferServiceError.unsupportedSource)
      }
    }

    func writeFileChunks(
      _ chunks: AsyncThrowingStream<Data, Error>,
      to destination: FileLocation,
      replacingExisting _: Bool,
      progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
      var bytes = Data()
      for try await chunk in chunks {
        bytes.append(chunk)
        progress(Int64(bytes.count))
      }
      writes[destination] = bytes
    }

    func stagedFileSize(at location: FileLocation) async throws -> Int64? {
      writes[location].map { Int64($0.count) }
    }

    func commitTransferFile(
      from temporaryLocation: FileLocation,
      to destination: FileLocation,
      replacingExisting _: Bool
    ) async throws {
      writes[destination] = writes.removeValue(forKey: temporaryLocation)
    }

    func discardTransferFile(at location: FileLocation) async {
      writes.removeValue(forKey: location)
    }

    func writtenData(at location: FileLocation) -> Data? { writes[location] }
  }
}
