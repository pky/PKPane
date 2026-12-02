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
