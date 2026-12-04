import Foundation
import ZIPFoundation

@MainActor
protocol PKPaneLaunchFixtureActions {
  func resetStoredState()
  func prepareFolder(path: String)
  func saveSFTPProfile()
  func addFavoriteLocation()
  func recordRecentNASConnection()
}

@MainActor
enum PKPaneLaunchFixtures {
  static func apply(
    arguments: [String], environment: [String: String], actions: any PKPaneLaunchFixtureActions
  ) {
    guard environment["PKPANE_UI_TESTING"] == "1" else { return }

    if arguments.contains("-reset-folder-bookmark") {
      actions.resetStoredState()
    }
    if let path = folderPath(in: arguments) {
      actions.prepareFolder(path: path)
    }
    if arguments.contains("-ui-test-sftp-profile") {
      actions.saveSFTPProfile()
    }
    if arguments.contains("-ui-test-favorite-location") {
      actions.addFavoriteLocation()
    }
    if arguments.contains("-ui-test-recent-nas-connection") {
      actions.recordRecentNASConnection()
    }
  }

  fileprivate static func folderPath(in arguments: [String]) -> String? {
    guard let index = arguments.firstIndex(of: "-ui-test-folder-path"),
      arguments.indices.contains(index + 1)
    else {
      return nil
    }
    return arguments[index + 1]
  }
}

struct PKPaneStoredLaunchFixtureActions: PKPaneLaunchFixtureActions {
  let arguments: [String]
  let settingsModel: PKPaneSettingsModel

  func resetStoredState() {
    let suiteName = "com.pky.PKPane.ui-tests"
    UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    UserDefaultsFolderBookmarkStore().removeBookmarkData()
    UserDefaultsFolderLocationListStore(key: "favorite-folder-bookmarks")
      .removeLocationListData()
    UserDefaultsFolderLocationListStore(key: "recent-folder-bookmarks")
      .removeLocationListData()
    SFTPFolderFavoriteRepository().removeAll()
    FileBrowserDisplayOptionsStore().remove()
    AppearancePreferencesStore().remove()
    TransferPreferencesStore.shared.remove()
    ArchivePreferencesStore.shared.remove()
    KeymapPreferencesStore.shared.remove()
    settingsModel.reloadAppearancePreference()
    settingsModel.reloadDefaultArchiveFormat()
    settingsModel.reloadKeymap()
    RemoteEditController.shared.resetForUITesting()
  }

  func prepareFolder(path: String) {
    guard let folderURL = try? makeUITestFolder(path: path) else { return }
    try? FolderBookmarkRepository(
      storage: UserDefaultsFolderBookmarkStore(),
      codec: SystemFolderBookmarkCodec()
    ).save(folderURL)
  }

  func saveSFTPProfile() {
    guard
      let target = try? SFTPConnectionTarget(
        host: "host-key-test.invalid",
        port: 22,
        username: "tester",
        initialDirectory: "/srv/projects")
    else { return }
    SFTPConnectionProfileStore().save(target)
  }

  func addFavoriteLocation() {
    let path = PKPaneLaunchFixtures.folderPath(in: arguments)
    guard let folderURL = try? makeUITestFolder(path: path) else { return }
    _ = try? FolderLocationListRepository(
      storage: UserDefaultsFolderLocationListStore(key: "favorite-folder-bookmarks"),
      codec: SystemFolderBookmarkCodec(),
      mode: .favorites
    ).add(folderURL.appending(path: "FavoriteFixture", directoryHint: .isDirectory))
  }

  func recordRecentNASConnection() {
    guard let connection = try? RecentSMBConnection(host: "ui-test.local", shareName: "TestShare")
    else { return }
    RecentSMBConnectionStore().record(connection)
  }

  private func makeUITestFolder(path: String?) throws -> URL {
    let fileManager = FileManager.default
    // テストごとに指定された一時フォルダを使い、前回の実行で作ったファイルとの混在を防ぐ。
    let defaultFolderURL = fileManager.temporaryDirectory
      .appending(path: "PKPaneUITestFixture", directoryHint: .isDirectory)
    let folderURL = path.map { URL(filePath: $0) } ?? defaultFolderURL
    let documentsURL = folderURL.appending(path: "Documents/caria", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: documentsURL, withIntermediateDirectories: true)
    if arguments.contains("-ui-test-favorite-location") {
      try fileManager.createDirectory(
        at: folderURL.appending(path: "FavoriteFixture", directoryHint: .isDirectory),
        withIntermediateDirectories: true)
    }

    let linkURL = folderURL.appending(path: "caria-link", directoryHint: .notDirectory)
    if !fileManager.fileExists(atPath: linkURL.path) {
      try fileManager.createSymbolicLink(
        atPath: linkURL.path,
        withDestinationPath: "Documents/caria")
    }
    try fileManager.createDirectory(
      at: folderURL.appending(path: ".hidden-folder", directoryHint: .isDirectory),
      withIntermediateDirectories: true)

    let reportURL = folderURL.appending(path: "report.txt", directoryHint: .notDirectory)
    if !fileManager.fileExists(atPath: reportURL.path) {
      try Data("表示形式テスト".utf8).write(to: reportURL)
    }
    let deleteMeURL = folderURL.appending(path: "delete-me.txt", directoryHint: .notDirectory)
    if !fileManager.fileExists(atPath: deleteMeURL.path) {
      try Data("複数削除テスト".utf8).write(to: deleteMeURL)
    }
    let archiveURL = folderURL.appending(path: "archive.zip", directoryHint: .notDirectory)
    if arguments.contains("-ui-test-zip-fixture") {
      try? fileManager.removeItem(at: archiveURL)
      let archive = try Archive(url: archiveURL, accessMode: .create)
      try archive.addEntry(with: "inside.txt", fileURL: reportURL, compressionMethod: .deflate)
    } else {
      try? fileManager.removeItem(at: archiveURL)
    }
    return folderURL
  }
}
