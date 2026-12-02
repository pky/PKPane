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

  @Test("NASへのコピーでAppleDoubleの識別子を持たない同名のドットファイルを保持する")
  func copiesPairedDotFileWithoutAppleDoubleMagic() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let payload = root.appending(path: "Payload", directoryHint: .isDirectory)
    let mount = root.appending(path: "mount", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
    let notes = Data("メモ".utf8)
    let dotFile = Data("別に保存したメモ".utf8)
    try notes.write(to: payload.appending(path: "notes.txt"))
    try dotFile.write(to: payload.appending(path: "._notes.txt"))
    let source = LocalFileProvider()
    let item = try source.item(at: payload)
    let target = MountedVolumeProvider(volumeURL: mount, sharePathResolver: { _ in nil })
    let parent = FileLocation(localURL: mount, providerID: target.id)

    try await ProviderFileTransferService().copyTree(
      item: item, from: source, toDirectory: parent, using: target)

    let targetPayload = mount.appending(path: "Payload", directoryHint: .isDirectory)
    #expect(try Data(contentsOf: targetPayload.appending(path: "notes.txt")) == notes)
    let copiedDotFile = targetPayload.appending(path: "._notes.txt")
    try #require(FileManager.default.fileExists(atPath: copiedDotFile.path))
    #expect(try Data(contentsOf: copiedDotFile) == dotFile)
  }

  @Test("AppleDouble側車の保持を指定するとNASへの転送で各階層の側車を保持する")
  func preservesPairedSidecarsWhenRequested() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let payload = root.appending(path: "Payload", directoryHint: .isDirectory)
    try writeSourceTree(at: payload)
    let mount = root.appending(path: "mount", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
    let source = LocalFileProvider()
    let item = try source.item(at: payload)
    let target = MountedVolumeProvider(volumeURL: mount, sharePathResolver: { _ in nil })
    let parent = FileLocation(localURL: mount, providerID: target.id)

    try await ProviderFileTransferService().copyTree(
      item: item, from: source, toDirectory: parent, using: target,
      preservingAppleDoubleSidecars: true)

    let targetPayload = mount.appending(path: "Payload", directoryHint: .isDirectory)
    for (path, bytes) in pairedSidecars {
      let actual = try Data(contentsOf: targetPayload.appending(path: path))
      #expect(actual == bytes, "\(path) の内容")
    }
  }

  @MainActor
  @Test("異なるプロバイダ間のNASへのフォルダ移動でAppleDouble側車を保持する")
  func preservesAppleDoubleSidecarWhenMovingAcrossSessions() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let payload = root.appending(path: "source/Payload", directoryHint: .isDirectory)
    let mount = root.appending(path: "mount", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
    let movie = try #require(copiedFiles["movie.mp4"])
    let sidecar = try #require(pairedSidecars["._movie.mp4"])
    try movie.write(to: payload.appending(path: "movie.mp4"))
    try sidecar.write(to: payload.appending(path: "._movie.mp4"))

    let queue = TransferQueue.isolatedForTesting()
    let source = LocalTreeWithRemoteRoot(payload: payload)
    let target = MountedVolumeProvider(volumeURL: mount, sharePathResolver: { _ in nil })
    let destination = FileLocation(localURL: mount, providerID: target.id)
    let sourceSession = FileBrowserSession(
      provider: source, initialLocation: FileLocation(remotePath: "/", providerID: source.id),
      transferQueue: queue)
    let destinationSession = FileBrowserSession(
      provider: target, initialLocation: destination, transferQueue: queue)
    let item = source.rootItem
    try #require(source.id != target.id)
    try #require(!LocalSameVolumeTransfer.canMove(item, toDirectory: destination))

    sourceSession.move([item], to: destinationSession)
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while sourceSession.isTransferring && ContinuousClock.now < deadline { await Task.yield() }
    try #require(!sourceSession.isTransferring, "移動が期限内に完了しなかった")

    #expect(!FileManager.default.fileExists(atPath: payload.path))
    let targetPayload = mount.appending(path: "Payload", directoryHint: .isDirectory)
    #expect(try Data(contentsOf: targetPayload.appending(path: "movie.mp4")) == movie)
    let movedSidecar = targetPayload.appending(path: "._movie.mp4")
    try #require(FileManager.default.fileExists(atPath: movedSidecar.path))
    #expect(try Data(contentsOf: movedSidecar) == sidecar)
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

  @Test("NASのマウント経由書き込みで宛先の親がなければ項目が見つからないと報告する")
  func reportsMissingItemForMissingMountedWriteParent() async throws {
    let root = FileManager.default.temporaryDirectory
      .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let target = MountedVolumeProvider(volumeURL: root, sharePathResolver: { _ in nil })
    let fileURL = root.appending(path: "missing/report.txt")
    let destination = FileLocation(localURL: fileURL, providerID: target.id)
    let chunks = AsyncThrowingStream<Data, Error> { continuation in
      continuation.yield(Data("書き込む内容".utf8))
      continuation.finish()
    }

    do {
      try await target.writeFileChunks(chunks, to: destination, replacingExisting: false) { _ in }
      Issue.record("親ディレクトリのない宛先への書き込みが成功した")
    } catch {
      let classified = PKPaneErrorClassifier.classify(error)
      #expect(classified.category == .notFound)
      #expect(classified.userMessage == "項目が見つかりません。")
    }
  }

  private let copiedFiles: [String: Data] = [
    "movie.mp4": Data("動画".utf8),
    "notes.txt": Data("メモ".utf8),
    "._orphan.bin": Data([0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00, 0x03]),
    "sub/clip.mov": Data("短い動画".utf8),
  ]

  private let pairedSidecars: [String: Data] = [
    "._movie.mp4": Data([0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00, 0x01]),
    "sub/._clip.mov": Data([0x00, 0x05, 0x16, 0x07, 0x00, 0x02, 0x00, 0x00, 0x02]),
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

  /// 最上位をリモート扱いにして同一ボリュームの高速移動を避け、子は実ファイルを使う。
  private struct LocalTreeWithRemoteRoot: FileBrowserTransferProvider, FileStreamReadableProvider {
    let payload: URL
    private let local = LocalFileProvider()
    var id: FileProviderID { local.id }
    var connectionID: FileProviderConnectionID? { nil }
    var capabilities: FileProviderCapabilities { [.read] }

    var rootItem: FileItem {
      FileItem(
        remotePath: "/\(payload.lastPathComponent)", url: payload, providerID: id,
        isDirectory: true)
    }

    func contents(of location: FileLocation) async throws -> [FileItem] {
      if location.remotePath == "/" { return [rootItem] }
      guard location == rootItem.location else { throw CocoaError(.fileReadNoSuchFile) }
      return try FileSystemDirectoryEntries.children(of: payload).map { try local.item(at: $0) }
    }

    func parent(of _: FileLocation) -> FileLocation? { nil }
    func breadcrumbs(
      for _: FileLocation, constrainedTo _: FileLocation?
    ) -> [FileBrowserBreadcrumb] { [] }

    func fileChunks(for item: FileItem, chunkSize: Int) -> AsyncThrowingStream<Data, Error> {
      local.fileChunks(for: item, chunkSize: chunkSize)
    }

    func removeAfterCrossProviderMove(_ item: FileItem) async throws {
      try await local.removeAfterCrossProviderMove(item)
    }

    func createDirectory(named _: String, in _: FileLocation) async throws {
      throw ProviderFileTransferServiceError.unsupportedSource
    }

    func rename(_: FileItem, to _: String) async throws {
      throw ProviderFileTransferServiceError.unsupportedSource
    }

    func delete(_: FileItem) async throws {
      throw ProviderFileTransferServiceError.unsupportedSource
    }

    func move(_: FileItem, to _: FileLocation, replacingExisting _: Bool) async throws {
      throw ProviderFileTransferServiceError.unsupportedSource
    }

    func copy(_: FileItem, to _: FileLocation, replacingExisting _: Bool) async throws {
      throw ProviderFileTransferServiceError.unsupportedSource
    }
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
