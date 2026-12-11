import AppKit
import Foundation
import SwiftUI
import Testing

@testable import PKPane

struct FileBrowserPreferencesHeadlessE2ETests {
  @Test("リストの列幅、隠しファイル表示、タブの並べ替えを作り直しても復元する")
  @MainActor
  func restoresBrowserPreferences() throws {
    let suiteName = "test-browser-preferences.\(UUID().uuidString)"
    let directory = FileManager.default.temporaryDirectory
      .appending(path: suiteName, directoryHint: .isDirectory)
    let workspaceURL = directory.appending(path: "workspace.json")
    try #require(suiteName.hasPrefix("test-browser-preferences."))
    try #require(workspaceURL.path.hasPrefix(FileManager.default.temporaryDirectory.path))
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: directory)
    }

    let optionsStore = FileBrowserDisplayOptionsStore(defaults: defaults)
    var options = optionsStore.load()
    let (coordinator, table) = makeList(options: options, defaults: defaults, viewportWidth: 650)
    let name = try #require(
      table.tableColumns.first { $0.identifier == FileListColumn.name.identifier })
    let enlargedWidth = name.width + 80
    name.width = enlargedWidth
    coordinator.tableViewColumnDidResize(
      Notification(
        name: NSTableView.columnDidResizeNotification, object: table,
        userInfo: ["NSTableColumn": name]))
    let (_, rebuiltTable) = makeList(options: options, defaults: defaults, viewportWidth: 1_000)
    let rebuiltName = try #require(
      rebuiltTable.tableColumns.first { $0.identifier == FileListColumn.name.identifier })
    #expect(rebuiltName.width == enlargedWidth)

    #expect(!options.showsHiddenFiles)
    options.showsHiddenFiles = true
    optionsStore.save(options)
    let reloadedOptionsStore = FileBrowserDisplayOptionsStore(defaults: defaults)
    #expect(reloadedOptionsStore.load().showsHiddenFiles)

    let codec = SystemFolderBookmarkCodec()
    let queue = TransferQueue.isolatedForTesting()
    let provider = LocalFileProvider()
    let browser = FileBrowserSession(
      provider: provider,
      initialLocation: FileLocation(directoryURL: directory, providerID: provider.id),
      transferQueue: queue,
      startsBrowsing: false)
    let workspace = FileWorkspaceModel(initialBrowser: browser)
    let session = ProviderBrowserSession(title: directory.lastPathComponent, workspace: workspace)
    session.prepareForPresentation(displayOptionsStore: reloadedOptionsStore)
    #expect(workspace.tabs.allSatisfy { $0.browser.showsHiddenFiles })
    let tabID = workspace.activeTab.id
    let store = JSONWorkspaceStateStore(url: workspaceURL)
    let persistence = WorkspacePersistenceController(store: store, bookmarkCodec: codec)
    workspace.onStateChange = { persistence.scheduleSave(of: workspace) }
    defer { workspace.onStateChange = nil }
    workspace.applySortRequest(.size, in: workspace.activePane)
    #expect(persistence.hasPendingSave)
    persistence.saveNow(workspace)
    let state = try #require(try store.load())
    let restored = FileWorkspaceModel(
      restoring: state,
      browserFactory: WorkspaceBrowserFactory(
        bookmarkCodec: codec, homeDirectory: directory, transferQueue: queue))
    let restoredTab = try #require(restored.tabs.first { $0.id == tabID })
    #expect(restoredTab.sortOrder == .size)
    #expect(!restoredTab.sortAscending)
    let otherTab = try #require(restored.tabs.first { $0.id != tabID })
    #expect(otherTab.sortOrder == .size)
    #expect(!otherTab.sortAscending)
  }

  @Test("タブごとに別の並べ替えで保存された状態は、復元時に操作対象タブの並べ替えへそろう")
  @MainActor
  func restoringPerTabSortStatesUnifiesToActiveTab() throws {
    let directory = FileManager.default.temporaryDirectory
      .appending(path: "test-sort-restore.\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let codec = SystemFolderBookmarkCodec()
    let queue = TransferQueue.isolatedForTesting()
    let provider = LocalFileProvider()
    let workspace = FileWorkspaceModel(
      initialBrowser: FileBrowserSession(
        provider: provider,
        initialLocation: FileLocation(directoryURL: directory, providerID: provider.id),
        transferQueue: queue,
        startsBrowsing: false))
    let secondary = try #require(workspace.tab(for: .secondary))
    // 共通化より前の版が保存した、ペインごとに異なる並べ替えを再現する。
    secondary.applySortRequest(.size)
    workspace.activatePane(.secondary)
    let store = JSONWorkspaceStateStore(url: directory.appending(path: "workspace.json"))
    let persistence = WorkspacePersistenceController(store: store, bookmarkCodec: codec)
    persistence.saveNow(workspace)
    let state = try #require(try store.load())
    #expect(Set(state.tabs.map(\.sortOrder)) == [.name, .size])

    let restored = FileWorkspaceModel(
      restoring: state,
      browserFactory: WorkspaceBrowserFactory(
        bookmarkCodec: codec, homeDirectory: directory, transferQueue: queue))

    #expect(restored.activePane == .secondary)
    for tab in restored.tabs {
      #expect(tab.sortState == FileListSortState(order: .size, ascending: false))
    }
  }

  @MainActor
  private func makeList(
    options: FileBrowserDisplayOptions, defaults: UserDefaults, viewportWidth: CGFloat
  ) -> (FileListView<Text, EmptyView>.Coordinator, ActivatingTableView) {
    let view = FileListView(
      items: [], selectedItemURLs: .constant([]), displayOptions: options, gitStatuses: nil,
      nameCell: { item in Text(item.name) }, contextMenu: { _ in EmptyView() }, open: { _ in })
    let coordinator = FileListView<Text, EmptyView>.Coordinator(
      parent: view, columnWidthsStore: FileListColumnWidthsStore(defaults: defaults))
    let table = ActivatingTableView()
    FileListPresentation.standard.configure(table)
    coordinator.tableView = table
    table.delegate = coordinator
    coordinator.rebuildColumns(displayOptions: options, tableView: table)
    coordinator.redistributeColumns(toAvailableWidth: viewportWidth)
    return (coordinator, table)
  }
}
