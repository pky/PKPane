import Foundation
import Testing

@testable import PKPane

@MainActor
struct FinderAliasListingTests {
  @Test("ローカルの一括列挙とツリー展開でFinderエイリアスの属性が一致する")
  func streamedListingMatchesTreeListing() async throws {
    let fixture = try Fixture()
    defer { fixture.removeDirectory() }

    let folderURL = try fixture.createFolderAlias()
    let fileURL = fixture.rootURL.appending(path: "File.txt")
    try Data("source".utf8).write(to: fileURL)
    try fixture.writeAlias(named: "File Alias", to: fileURL)
    try FileManager.default.createSymbolicLink(
      at: fixture.rootURL.appending(path: "Folder Symlink"), withDestinationURL: folderURL)

    let provider = LocalFileProvider()
    let location = FileLocation(directoryURL: fixture.rootURL, providerID: provider.id)
    var streamedItems: [FileItem] = []
    for try await batch in provider.contentsStream(
      of: location, includingHidden: false, batchSize: 256)
    {
      streamedItems.append(contentsOf: batch)
    }

    let folderAlias = try #require(streamedItems.first { $0.name == Fixture.folderAliasName })
    #expect(folderAlias.isAliasFile)
    #expect(!folderAlias.isDirectory)
    #expect(!folderAlias.isSymbolicLink)
    let fileAlias = try #require(streamedItems.first { $0.name == "File Alias" })
    #expect(fileAlias.isAliasFile)
    let file = try #require(streamedItems.first { $0.name == "File.txt" })
    #expect(!file.isAliasFile)
    let symlink = try #require(streamedItems.first { $0.name == "Folder Symlink" })
    #expect(symlink.isSymbolicLink)
    #expect(!symlink.isAliasFile)

    let treeItems = try await provider.contents(of: location)
    let treeFolderAlias = try #require(treeItems.first { $0.name == Fixture.folderAliasName })
    let treeFileAlias = try #require(treeItems.first { $0.name == "File Alias" })
    #expect(treeFolderAlias.isAliasFile)
    #expect(treeFileAlias.isAliasFile)
    #expect(streamedItems.map(\.name).sorted() == treeItems.map(\.name).sorted())
    for item in streamedItems {
      let treeItem = try #require(treeItems.first { $0.name == item.name })
      #expect(item.isAliasFile == treeItem.isAliasFile, "\(item.name) のエイリアス判定")
      #expect(item.isSymbolicLink == treeItem.isSymbolicLink, "\(item.name) のシンボリックリンク判定")
      #expect(item.isDirectory == treeItem.isDirectory, "\(item.name) のフォルダ判定")
    }
  }

  @Test("現在地一覧のフォルダエイリアスを開くと参照先に移動する")
  func opensFolderAliasFromCurrentListing() async throws {
    let fixture = try Fixture()
    defer { fixture.removeDirectory() }
    let targetURL = try fixture.createFolderAlias()
    let session = fixture.makeSession()
    defer { session.invalidate() }

    session.load()
    let loaded = await waitUntil("現在地の一覧が読み込まれませんでした") {
      !session.isLoading && !session.isRefreshing
        && session.items.contains { $0.name == Fixture.folderAliasName }
    }
    try #require(loaded)
    let alias = try #require(session.items.first { $0.name == Fixture.folderAliasName })
    #expect(alias.isAliasFile)

    session.open(alias)
    #expect(
      session.currentLocation.localURL?.resolvingSymlinksInPath().path
        == targetURL.resolvingSymlinksInPath().path)
  }

  @Test("カラム一覧はフォルダエイリアスを識別する")
  func preservesFolderAliasInColumnListing() async throws {
    let fixture = try Fixture()
    defer { fixture.removeDirectory() }
    _ = try fixture.createFolderAlias()
    let session = fixture.makeSession()
    defer { session.invalidate() }

    session.beginColumnBrowsing()
    session.load()
    let loaded = await waitUntil("先頭カラムの一覧が読み込まれませんでした") {
      guard !session.isLoading, !session.isRefreshing,
        let column = session.columnState.columns.first, !column.isLoading
      else { return false }
      return column.items.contains { $0.name == Fixture.folderAliasName }
    }
    try #require(loaded)
    let alias = try #require(
      session.columnState.columns.first?.items.first { $0.name == Fixture.folderAliasName })
    #expect(alias.isAliasFile)
  }

  @Test("属性取得エラーがあるフォルダへのシンボリックリンクを識別する")
  func identifiesFolderSymlinkWithAttributeError() throws {
    let fixture = try Fixture()
    defer { fixture.removeDirectory() }
    let name = try fixture.createFolderSymlink()

    let item = try fixture.parseEntryWithoutFinderInfo(
      named: name, objectType: 1, hasAttributeError: true)

    #expect(item.isSymbolicLink)
    #expect(!item.isAliasFile)
  }

  @Test("項目種別が不明なフォルダへのシンボリックリンクを識別する")
  func identifiesFolderSymlinkWithUnknownObjectType() throws {
    let fixture = try Fixture()
    defer { fixture.removeDirectory() }
    let name = try fixture.createFolderSymlink()

    let item = try fixture.parseEntryWithoutFinderInfo(
      named: name, objectType: 0, hasAttributeError: false)

    #expect(item.isSymbolicLink)
    #expect(!item.isAliasFile)
  }

  @Test("FinderInfoが返らない通常ファイルの属性からフォルダエイリアスを識別する")
  func identifiesFolderAliasWithoutFinderInfo() throws {
    let fixture = try Fixture()
    defer { fixture.removeDirectory() }
    _ = try fixture.createFolderAlias()

    let item = try fixture.parseEntryWithoutFinderInfo(
      named: Fixture.folderAliasName, objectType: 1, hasAttributeError: false)

    #expect(item.isAliasFile)
    #expect(!item.isDirectory)
  }

  @Test("属性取得エラーがあるフォルダエイリアスを識別する")
  func identifiesFolderAliasWithAttributeError() throws {
    let fixture = try Fixture()
    defer { fixture.removeDirectory() }
    _ = try fixture.createFolderAlias()

    let item = try fixture.parseEntryWithoutFinderInfo(
      named: Fixture.folderAliasName, objectType: 1, hasAttributeError: true)

    #expect(item.isAliasFile)
    #expect(!item.isSymbolicLink)
  }

  @Test("先頭カラムのフォルダエイリアスを開くと参照先に移動する")
  func opensFolderAliasFromColumnListing() async throws {
    let fixture = try Fixture()
    defer { fixture.removeDirectory() }
    let targetURL = try fixture.createFolderAlias()
    let session = fixture.makeSession()
    defer { session.invalidate() }

    session.beginColumnBrowsing()
    session.load()
    let loaded = await waitUntil("先頭カラムの一覧が読み込まれませんでした") {
      guard !session.isLoading, !session.isRefreshing,
        let column = session.columnState.columns.first, !column.isLoading
      else { return false }
      return column.items.contains { $0.name == Fixture.folderAliasName }
    }
    try #require(loaded)
    let alias = try #require(
      session.columnState.columns.first?.items.first { $0.name == Fixture.folderAliasName })

    session.open(alias)
    #expect(
      session.currentLocation.localURL?.resolvingSymlinksInPath().path
        == targetURL.resolvingSymlinksInPath().path)
  }

  @Test("FinderInfoが返らず属性の参照前に消えた通常ファイルを一覧に残す")
  func preservesVanishedRegularFileWithoutFinderInfo() throws {
    let fixture = try Fixture()
    defer { fixture.removeDirectory() }
    let name = "Vanished.txt"

    let item = try fixture.parseEntryWithoutFinderInfo(
      named: name, objectType: 1, hasAttributeError: false)

    #expect(item.name == name)
    #expect(!item.isAliasFile)
    #expect(!item.isDirectory)
    #expect(!item.isSymbolicLink)
  }

  @MainActor
  private struct Fixture {
    static let folderAliasName = "Folder Alias"

    let rootURL: URL

    init() throws {
      let directory = FileManager.default.temporaryDirectory.appending(
        path: "pkpane-finder-alias-listing-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
      rootURL = directory.resolvingSymlinksInPath()
    }

    func createFolderAlias() throws -> URL {
      let targetURL = rootURL.appending(path: "Folder", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: false)
      try writeAlias(named: Self.folderAliasName, to: targetURL)
      return targetURL
    }

    func writeAlias(named name: String, to targetURL: URL) throws {
      let aliasData = try targetURL.bookmarkData(
        options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
      try URL.writeBookmarkData(aliasData, to: rootURL.appending(path: name))
    }

    func createFolderSymlink() throws -> String {
      let targetURL = rootURL.appending(path: "Folder", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: false)
      let name = "Folder Symlink"
      try FileManager.default.createSymbolicLink(
        at: rootURL.appending(path: name), withDestinationURL: targetURL)
      return name
    }

    func parseEntryWithoutFinderInfo(
      named name: String, objectType: UInt32, hasAttributeError: Bool
    ) throws -> FileItem {
      let attributeSetStart = 4
      let errorOffset = attributeSetStart + 20
      let nameReferenceOffset = errorOffset + (hasAttributeError ? 4 : 0)
      let objectTypeOffset = nameReferenceOffset + 8
      let nameBytesStart = objectTypeOffset + 4
      let nameBytes = Array(name.utf8) + [0]
      let unpaddedLength = nameBytesStart + nameBytes.count
      let entryLength = (unpaddedLength + 3) & ~3

      // ATTR_CMN_RETURNED_ATTRS、ATTR_CMN_NAME、ATTR_CMN_OBJTYPEを返す。
      var commonAttr: UInt32 = 0x8000_0000 | 0x0000_0001 | 0x0000_0008
      if hasAttributeError {
        commonAttr |= 0x2000_0000  // ATTR_CMN_ERROR
      }

      var buffer = [UInt8](repeating: 0, count: entryLength)
      buffer.withUnsafeMutableBytes { raw in
        raw.storeBytes(of: UInt32(entryLength), toByteOffset: 0, as: UInt32.self)
        raw.storeBytes(of: commonAttr, toByteOffset: attributeSetStart, as: UInt32.self)
        if hasAttributeError {
          raw.storeBytes(of: Int32(1), toByteOffset: errorOffset, as: Int32.self)
        }
        raw.storeBytes(
          of: Int32(nameBytesStart - nameReferenceOffset), toByteOffset: nameReferenceOffset,
          as: Int32.self)
        raw.storeBytes(
          of: UInt32(nameBytes.count), toByteOffset: nameReferenceOffset + 4, as: UInt32.self)
        raw.storeBytes(of: objectType, toByteOffset: objectTypeOffset, as: UInt32.self)
        for (index, byte) in nameBytes.enumerated() {
          raw.storeBytes(of: byte, toByteOffset: nameBytesStart + index, as: UInt8.self)
        }
      }

      let items = try buffer.withUnsafeBytes { raw in
        try LocalFileProvider.parseGetattrlistbulkEntries(
          raw, entryCount: 1, directoryURL: rootURL, includingHidden: false)
      }
      return try #require(items.first { $0.name == name })
    }

    func makeSession() -> FileBrowserSession {
      let provider = LocalFileProvider()
      return FileBrowserSession(
        provider: provider,
        initialLocation: FileLocation(directoryURL: rootURL, providerID: provider.id),
        transferQueue: .isolatedForTesting())
    }

    func removeDirectory() {
      try? FileManager.default.removeItem(at: rootURL)
    }
  }
}
