import Foundation
import Testing

@testable import PKPane

@MainActor
struct FolderReadGrantPersistenceTests {
  @Test("ホームの案内で子フォルダを選んだ許可は再起動後も案内なしで配下を開く")
  func childGrantSurvivesRestart() throws {
    let fixture = Fixture()
    defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
    let works = fixture.home.appending(path: "works")
    let first = works.appending(path: "first")
    let second = works.appending(path: "second")
    var prompts = 0

    let outside = URL(filePath: "/tmp/grant-outside-\(UUID().uuidString)")
    let sandbox = FakeSandbox()
    let model = fixture.makeModel(
      sandbox: sandbox,
      authorize: { requested in
        prompts += 1
        let chosen = requested == fixture.home ? works : requested
        sandbox.grant(chosen)
        return chosen
      })
    model.restoreSavedFolder()
    #expect(model.openLocalFolder(at: first) == first)
    #expect(model.openLocalFolder(at: second) == second)
    // 別の場所を開くと、最後に開いた場所の保存は works から外れる。
    #expect(model.openLocalFolder(at: outside) == outside)
    #expect(model.openLocalFolder(at: first) == first)
    #expect(prompts == 2)

    // 再起動ではプロセスが開始したスコープは消え、保存した許可だけが残る。
    let restartedSandbox = FakeSandbox(persistentGrants: sandbox.persistentGrants)
    let restarted = fixture.makeModel(
      sandbox: restartedSandbox,
      authorize: { _ in
        prompts += 1
        return nil
      })
    restarted.restoreSavedFolder()
    #expect(restarted.openLocalFolder(at: second) == second)
    #expect(restarted.openLocalFolder(at: outside) == outside)
    #expect(restarted.openLocalFolder(at: first) == first)
    #expect(prompts == 2)
  }

  @Test("古いブックマークを作り直せなくても保存先の場所は解決済みとして扱う")
  func staleBookmarkRefreshFailureKeepsLocation() throws {
    let url = URL(filePath: "/Users/test/Documents")
    let codec = StaleRefreshFailingCodec(url: url)

    let suite = "stale-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let storage = UserDefaultsFolderBookmarkStore(defaults: defaults, key: "selected")
    storage.saveBookmarkData(Data("stale".utf8))
    let repository = FolderBookmarkRepository(storage: storage, codec: codec)
    #expect(try repository.restore() == url)

    let list = FolderLocationListRepository(
      storage: UserDefaultsFolderLocationListStore(defaults: defaults, key: "favorites"),
      codec: codec, mode: .favorites)
    codec.canCreate = true
    _ = try list.add(url)
    codec.canCreate = false
    let reloaded = FolderLocationListRepository(
      storage: UserDefaultsFolderLocationListStore(defaults: defaults, key: "favorites"),
      codec: codec, mode: .favorites)
    #expect(try reloaded.load().first?.url == url)
  }
}

/// 開くパネルで許可した場所と、プロセスが開始したスコープを分けて再現する。
@MainActor
private final class FakeSandbox {
  private(set) var persistentGrants: Set<String>
  private var started: Set<String> = []

  init(persistentGrants: Set<String> = []) {
    self.persistentGrants = persistentGrants
  }

  func grant(_ url: URL) {
    persistentGrants.insert(url.standardizedFileURL.path)
    started.insert(url.standardizedFileURL.path)
  }

  func startAccess(_ url: URL) -> Bool {
    let path = url.standardizedFileURL.path
    guard persistentGrants.contains(path) else { return false }
    started.insert(path)
    return true
  }

  func canRead(_ url: URL) -> Bool {
    let components = url.standardizedFileURL.pathComponents
    return started.contains { components.starts(with: URL(filePath: $0).pathComponents) }
  }

  func makeManager() -> FolderBookmarkAccessManager {
    FolderBookmarkAccessManager(
      startAccess: { [unowned self] url in self.startAccess(url) },
      stopAccess: { _ in }, isSandboxed: { true },
      canReadDirectory: { [unowned self] url in self.canRead(url) })
  }
}

@MainActor
private struct Fixture {
  let home = URL(filePath: "/tmp/grant-home-\(UUID().uuidString)")
  let suite = "test-folder-grant.\(UUID().uuidString)"
  let defaults: UserDefaults
  let codec = PathBookmarkCodec()

  init() {
    defaults = UserDefaults(suiteName: suite)!
  }

  func makeModel(
    sandbox: FakeSandbox, authorize: @escaping @MainActor (URL) -> URL?
  ) -> FolderSelectionModel {
    func list(_ key: String, _ mode: FolderLocationListMode) -> FolderLocationListRepository {
      FolderLocationListRepository(
        storage: UserDefaultsFolderLocationListStore(defaults: defaults, key: key),
        codec: codec, mode: mode)
    }
    return FolderSelectionModel(
      repository: FolderBookmarkRepository(
        storage: UserDefaultsFolderBookmarkStore(defaults: defaults), codec: codec),
      homeRepository: FolderBookmarkRepository(
        storage: UserDefaultsFolderBookmarkStore(defaults: defaults, key: "home-folder-bookmark"),
        codec: codec),
      favoriteRepository: list("favorites", .favorites),
      recentRepository: list("recent", .recent(limit: 5)),
      cloudRootRepository: list("cloud", .favorites),
      accessManager: sandbox.makeManager(),
      defaults: defaults, homeDirectory: home,
      volumesDirectory: FileManager.default.temporaryDirectory.appending(path: suite),
      folderAuthorizationProvider: authorize,
      grantRepository: FolderReadGrantRepository(defaults: defaults, codec: codec))
  }
}

private final class PathBookmarkCodec: FolderBookmarkCoding, @unchecked Sendable {
  func createBookmark(for url: URL) throws -> Data { Data(url.path.utf8) }

  func resolveBookmark(_ data: Data) throws -> ResolvedFolderBookmark {
    guard let path = String(data: data, encoding: .utf8), !path.isEmpty else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return ResolvedFolderBookmark(url: URL(filePath: path), isStale: false)
  }
}

/// 常に古いと判定され、作り直しは許可されたときだけ成功する。
private final class StaleRefreshFailingCodec: FolderBookmarkCoding, @unchecked Sendable {
  let url: URL
  var canCreate = false

  init(url: URL) { self.url = url }

  func createBookmark(for url: URL) throws -> Data {
    guard canCreate else { throw CocoaError(.fileReadNoPermission) }
    return Data("stale".utf8)
  }

  func resolveBookmark(_ data: Data) throws -> ResolvedFolderBookmark {
    ResolvedFolderBookmark(url: url, isStale: true)
  }
}
