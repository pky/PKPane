import Foundation
import Synchronization
import Testing

@testable import PKPane

struct TrashEmptierTests {
  @Test("確認後に同名の別ファイルへ差し替わると削除せず失敗として返す")
  func rejectsReplacementAfterConfirmation() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    try Data("元の内容".utf8).write(to: fixture.item)
    let emptier = TrashEmptier(home: fixture.home)
    let confirmed = try emptier.items()
    try #require(confirmed.map(\.path) == [fixture.item.path])
    let replacement = try fixture.replaceItem()

    let failures = await emptier.remove(confirmed)

    #expect(failures == confirmed)
    #expect(try Data(contentsOf: fixture.item) == replacement)
  }

  @Test("フォルダへのシンボリックリンクを削除してもリンク先とその中身は残る")
  func removesDirectoryLinkWithoutFollowingIt() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let target = fixture.home.appending(path: "target", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
    let child = target.appending(path: "child")
    let content = Data("本文".utf8)
    try content.write(to: child)
    try FileManager.default.createSymbolicLink(at: fixture.item, withDestinationURL: target)
    let emptier = TrashEmptier(home: fixture.home)
    let confirmed = try emptier.items()
    try #require(confirmed.map(\.path) == [fixture.item.path])

    let failures = await emptier.remove(confirmed)

    #expect(failures.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.trash.path).isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: target.path) == ["child"])
    #expect(try Data(contentsOf: child) == content)
  }

  @MainActor
  @Test("差し替え後に再確認しても最初の確認では新しいファイルを削除できない")
  func keepsFirstConfirmationAfterListingReplacement() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    try Data("元の内容".utf8).write(to: fixture.item)
    let model = fixture.makeModel { _ in nil }
    let first = try #require(await model.itemsInTrash())
    try #require(first.map(\.path) == [fixture.item.path])
    let firstEmptier = model.trashEmptier
    let replacement = try fixture.replaceItem()
    let second = try #require(await model.itemsInTrash())
    try #require(second == first)

    let failures = await firstEmptier.remove(first)

    #expect(failures == first)
    #expect(try Data(contentsOf: fixture.item) == replacement)
  }

  @Test("確認時の直下項目だけを削除し、後から入った項目と.DS_Storeは残す")
  func removesOnlyConfirmedItems() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let folder = fixture.trash.appending(path: "folder", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    try Data().write(to: folder.appending(path: "child"))
    let hidden = fixture.trash.appending(path: ".hidden")
    let metadata = fixture.trash.appending(path: ".DS_Store")
    try Data().write(to: hidden)
    try Data().write(to: metadata)

    let emptier = TrashEmptier(home: fixture.home)
    let confirmed = try emptier.items()
    try #require(confirmed.count == 2)
    try #require(Set(confirmed.map(\.path)) == [folder.path, hidden.path])
    let added = fixture.trash.appending(path: "added")
    try Data().write(to: added)

    let failures = await emptier.remove(confirmed)
    #expect(failures.isEmpty)
    let remaining = try FileManager.default.contentsOfDirectory(atPath: fixture.trash.path)
    #expect(Set(remaining) == [".DS_Store", "added"])
  }

  @Test("ゴミ箱内のシンボリックリンクを削除してもリンク先の内容は残る")
  func removesLinkWithoutFollowingIt() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let target = fixture.home.appending(path: "target")
    let content = Data("本文".utf8)
    try content.write(to: target)
    let link = fixture.trash.appending(path: "link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

    let emptier = TrashEmptier(home: fixture.home)
    let confirmed = try emptier.items()
    try #require(confirmed.map(\.path) == [link.path])
    let failures = await emptier.remove(confirmed)

    #expect(failures.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.trash.path).isEmpty)
    #expect(try Data(contentsOf: target) == content)
  }

  @Test("直下以外のURLは削除処理を呼ばずに全件を失敗として返す")
  func rejectsNonChildrenBeforeCallingRemoveItem() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let outside = fixture.home.appending(path: "outside")
    let escaped = URL(filePath: fixture.trash.path + "/../outside", directoryHint: .notDirectory)
    let grandchild = fixture.trash.appending(path: "folder/child")
    try FileManager.default.createDirectory(
      at: grandchild.deletingLastPathComponent(), withIntermediateDirectories: false)
    try Data().write(to: outside)
    try Data().write(to: grandchild)
    try #require(escaped.pathComponents.contains(".."))
    let invalid = [outside, escaped, grandchild, fixture.trash]
    let calls = Mutex<[URL]>([])
    let emptier = TrashEmptier(home: fixture.home) { url in
      calls.withLock { $0.append(url) }
    }

    let failures = await emptier.remove(invalid)

    #expect(calls.withLock { $0.isEmpty })
    #expect(failures.count == invalid.count)
    #expect(Set(failures) == Set(invalid))
  }

  @Test("確認後に.Trashがリンクに差し替わると一覧取得も削除も拒否する")
  func rejectsTrashReplacedBySymlink() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let names = ["first", "second"]
    for name in names {
      try Data().write(to: fixture.trash.appending(path: name))
    }
    let calls = Mutex<[URL]>([])
    let emptier = TrashEmptier(home: fixture.home) { url in
      calls.withLock { $0.append(url) }
    }
    let confirmed = try emptier.items()
    try #require(Set(confirmed.map(\.lastPathComponent)) == Set(names))
    let target = fixture.home.appending(path: "target", directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: fixture.trash, to: target)
    try FileManager.default.createSymbolicLink(at: fixture.trash, withDestinationURL: target)

    #expect(throws: (any Error).self) { try emptier.items() }
    let failures = await emptier.remove(confirmed)

    #expect(failures.count == confirmed.count)
    #expect(Set(failures) == Set(confirmed))
    #expect(calls.withLock { $0.isEmpty })
    let remaining = try FileManager.default.contentsOfDirectory(atPath: target.path)
    #expect(Set(remaining) == Set(names))
  }

  @Test("削除に失敗しても後続を処理し、消失済みの項目を失敗件数に含めない")
  @MainActor
  func continuesAfterFailureAndIgnoresMissingItem() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let denied = fixture.trash.appending(path: "denied")
    let missing = fixture.trash.appending(path: "missing")
    let last = fixture.trash.appending(path: "last")
    try Data().write(to: denied)
    try Data().write(to: last)
    let emptier = TrashEmptier(home: fixture.home) { url in
      #expect(!Thread.isMainThread)
      if url.path == denied.path { throw CocoaError(.fileWriteNoPermission) }
      try FileManager.default.removeItem(at: url)
    }

    let failures = await emptier.remove([denied, missing, last])

    #expect(failures == [denied])
    #expect(FileManager.default.fileExists(atPath: denied.path))
    #expect(!FileManager.default.fileExists(atPath: last.path))
  }

  @Test("一覧を読めるときは許可を求めず、空のゴミ箱は空配列で返す")
  @MainActor
  func readsTrashWithoutPrompting() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let model = fixture.makeModel { _ in
      Issue.record("読めるゴミ箱の許可を要求しました")
      return nil
    }
    #expect(await model.itemsInTrash() == [])
    let item = fixture.trash.appending(path: ".hidden")
    try Data().write(to: item)
    try Data().write(to: fixture.trash.appending(path: ".DS_Store"))

    #expect(await model.itemsInTrash()?.map(\.path) == [item.path])
  }

  @Test("保存済みのゴミ箱の許可を復元してから一覧を読む")
  @MainActor
  func restoresGrantBeforeListing() async throws {
    let fixture = try Fixture(createTrash: false)
    defer { fixture.cleanup() }
    try fixture.grants.save(fixture.trash)
    let model = fixture.makeModel(
      startAccess: { url in
        guard url.path == fixture.trash.path else { return false }
        return fixture.makeTrashReadable()
      },
      authorize: { _ in
        Issue.record("保存済みの許可を再要求しました")
        return nil
      })

    #expect(await model.itemsInTrash()?.map(\.path) == [fixture.item.path])
  }

  @Test("一覧を読めないときは許可を1回求め、許可後に再読込する")
  @MainActor
  func retriesListingAfterAuthorization() async throws {
    let fixture = try Fixture(createTrash: false)
    defer { fixture.cleanup() }
    var requests: [URL] = []
    let model = fixture.makeModel { requested in
      requests.append(requested)
      return fixture.makeTrashReadable() ? fixture.trash : nil
    }

    #expect(await model.itemsInTrash()?.map(\.path) == [fixture.item.path])
    #expect(requests == [fixture.trash])
  }

  @Test("許可を取り消すとnilを返し、失敗を通知しない")
  @MainActor
  func cancellationDoesNotReportFailure() async throws {
    let fixture = try Fixture(createTrash: false)
    defer { fixture.cleanup() }
    var requests: [URL] = []
    let model = fixture.makeModel { requested in
      requests.append(requested)
      return nil
    }

    let items = await model.itemsInTrash { _ in Issue.record("取り消しを失敗として通知しました") }

    #expect(items == nil)
    #expect(requests == [fixture.trash])
  }

  @Test("許可後も一覧を読めないときは再要求せず失敗を1回通知する")
  @MainActor
  func reportsFailedRetryWithoutPromptingAgain() async throws {
    let fixture = try Fixture(createTrash: false)
    defer { fixture.cleanup() }
    var requests: [URL] = []
    var messages: [String] = []
    let model = fixture.makeModel { requested in
      requests.append(requested)
      return fixture.trash
    }

    let items = await model.itemsInTrash { messages.append($0) }

    #expect(items == nil)
    #expect(requests == [fixture.trash])
    #expect(messages.count == 1)
    #expect(messages.first?.isEmpty == false)
  }

  private struct Fixture {
    let home: URL
    let trash: URL
    let suite = "test-trash-\(UUID().uuidString)"
    let defaults: UserDefaults
    let grants: FolderReadGrantRepository

    init(createTrash: Bool = true) throws {
      home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appending(path: UUID().uuidString, directoryHint: .isDirectory)
      trash = home.appending(path: ".Trash", directoryHint: .isDirectory)
      defaults = UserDefaults(suiteName: suite)!
      grants = FolderReadGrantRepository(defaults: defaults, codec: PathBookmarkCodec())
      try FileManager.default.createDirectory(
        at: createTrash ? trash : home, withIntermediateDirectories: true)
    }

    var item: URL { trash.appending(path: "item") }

    func replaceItem() throws -> Data {
      try FileManager.default.moveItem(at: item, to: home.appending(path: "original"))
      let replacement = Data("新しい内容".utf8)
      try replacement.write(to: item)
      return replacement
    }

    func makeTrashReadable() -> Bool {
      do {
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: false)
        try Data().write(to: item)
        return true
      } catch {
        Issue.record("テスト用のゴミ箱を作成できませんでした。\(error)")
        return false
      }
    }

    @MainActor
    func makeModel(
      startAccess: @escaping (URL) -> Bool = { _ in true },
      authorize: @escaping @MainActor (URL) -> URL?
    ) -> FolderSelectionModel {
      let manager = FolderBookmarkAccessManager(
        startAccess: startAccess, stopAccess: { _ in },
        isSandboxed: { true }, canReadDirectory: { _ in true })
      return FolderSelectionModel(
        accessManager: manager, defaults: defaults,
        cloudStorageURL: home.appending(path: "CloudStorage", directoryHint: .isDirectory),
        homeDirectory: home, volumesDirectory: home.appending(path: "Volumes"),
        folderAuthorizationProvider: authorize, grantRepository: grants)
    }

    func cleanup() {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: home)
    }
  }

  private struct PathBookmarkCodec: FolderBookmarkCoding {
    func createBookmark(for url: URL) throws -> Data { Data(url.path.utf8) }

    func resolveBookmark(_ data: Data) throws -> ResolvedFolderBookmark {
      guard let path = String(data: data, encoding: .utf8) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      return ResolvedFolderBookmark(url: URL(filePath: path), isStale: false)
    }
  }
}
