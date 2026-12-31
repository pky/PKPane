import AppKit
import Foundation
import SwiftUI
import Testing

@testable import PKPane

@MainActor
struct FinderDropTests {
  enum Target: CaseIterable {
    case pane, folderRow, column, sidebar
  }

  @Test(
    "表示外のファイルを各ドロップ先へ移動し、コピー強制時は元を残す",
    arguments: Target.allCases, [false, true])
  func transfersExternalFile(to target: Target, copyForced: Bool) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let workspace = fixture.workspace
    let urls = [fixture.external]
    let destination: URL
    let accepted: Bool
    switch target {
    case .pane:
      destination = fixture.displayed
      accepted = workspace.transferDroppedItems(urls, to: .primary, copyForced: copyForced)
    case .folderRow:
      destination = fixture.folder
      let row = try #require(fixture.browser.items.first { $0.url == destination })
      accepted = workspace.transferDroppedItems(
        urls, into: row, in: .primary, copyForced: copyForced)
    case .column:
      destination = fixture.folder
      accepted = workspace.transferDroppedItems(
        urls, to: FileLocation(localURL: destination, providerID: .local),
        in: .primary, copyForced: copyForced)
    case .sidebar:
      destination = fixture.folder
      let session = FileBrowserSession(
        provider: LocalFileProvider(),
        initialLocation: FileLocation(localURL: destination, providerID: .local),
        transferQueue: fixture.browser.transferQueue)
      accepted = workspace.transferDroppedItems(urls, to: session, copyForced: copyForced)
    }
    try #require(accepted)
    try await fixture.checkTransfer(urls, to: destination, copied: copyForced)
  }

  @Test(
    "異なる親フォルダの項目を全件転送し、重複URLは1件として扱う",
    arguments: [false, true], [false, true])
  func transfersMultipleParents(includingVisibleItem: Bool, duplicatesURL: Bool) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let second = includingVisibleItem ? fixture.visible : fixture.other
    let files = [fixture.external, second]
    let urls = duplicatesURL ? files + [fixture.external] : files
    let row = try #require(fixture.browser.items.first { $0.url == fixture.folder })
    try #require(
      fixture.workspace.transferDroppedItems(urls, into: row, in: .primary, copyForced: false))
    try await fixture.checkTransfer(files, to: fixture.folder, copied: false)
  }

  @Test("転送先直下の表示外ファイルを同じフォルダへ落としても変更しない", arguments: [false, true])
  func rejectsSameDirectory(copyForced: Bool) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let file = fixture.folder.appending(path: "existing.txt")
    let content = Data("既存".utf8)
    try content.write(to: file)
    let row = try #require(fixture.browser.items.first { $0.url == fixture.folder })
    #expect(
      !fixture.workspace.transferDroppedItems(
        [file], into: row, in: .primary, copyForced: copyForced))
    #expect(try Data(contentsOf: file) == content)
    let names = try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path)
    #expect(names == [file.lastPathComponent])
  }

  @Test("外部ファイルの同名衝突をキャンセルすると両方の内容が残る")
  func cancelsExternalConflict() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let existing = fixture.displayed.appending(path: fixture.external.lastPathComponent)
    let content = Data("既存".utf8)
    try content.write(to: existing)
    fixture.browser.refresh()
    await waitUntil { fixture.browser.items.contains { $0.url == existing } }
    try #require(
      fixture.workspace.transferDroppedItems([fixture.external], to: .primary, copyForced: false))
    await waitUntil { fixture.workspace.pendingTransferConflictBrowser != nil }
    let source = try #require(fixture.workspace.pendingTransferConflictBrowser)
    #expect(source.pendingTransferConflict?.destinationName == existing.lastPathComponent)
    source.resolvePendingTransferConflict(.cancel)
    #expect(source.pendingTransferConflict == nil)
    #expect(try Data(contentsOf: fixture.external) == fixture.content)
    #expect(try Data(contentsOf: existing) == content)
  }

  @Test("存在しないURLが混ざると全件を拒否し、転送先ペインにエラーを表示する")
  func rejectsMissingFileWithoutPartialTransfer() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let missing = fixture.root.appending(path: "missing.txt")
    let urls = [fixture.external, missing, fixture.other]
    #expect(!fixture.workspace.transferDroppedItems(urls, to: .primary, copyForced: false))
    #expect(fixture.browser.errorMessage != nil)
    for file in [fixture.external, fixture.other] {
      #expect(try Data(contentsOf: file) == fixture.content)
      let destination = fixture.displayed.appending(path: file.lastPathComponent)
      #expect(!FileManager.default.fileExists(atPath: destination.path))
    }
  }

  @Test("フォルダを自分自身や配下に落としても中身を失わない", arguments: [false, true])
  func preservesFolder(droppingIntoChild: Bool) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let source = fixture.external.deletingLastPathComponent()
    let child = source.appending(path: "child", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
    let nestedFile = child.appending(path: "nested.txt")
    try fixture.content.write(to: nestedFile)
    let destination = droppingIntoChild ? child : source
    let accepted = fixture.workspace.transferDroppedItems(
      [source], to: FileLocation(localURL: destination, providerID: .local),
      in: .primary, copyForced: false)
    if accepted {
      await waitUntil {
        let jobs = await fixture.browser.transferQueue.allJobs()
        return !jobs.isEmpty && jobs.allSatisfy { $0.state.isTerminal }
      }
    }
    #expect(try Data(contentsOf: fixture.external) == fixture.content)
    #expect(try Data(contentsOf: nestedFile) == fixture.content)
  }

  @Test("未知の非file URLを拒否する")
  func rejectsNonFileURL() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let url = try #require(URL(string: "https://example.invalid/document.txt"))
    #expect(!fixture.workspace.transferDroppedItems([url], to: .primary, copyForced: false))
    let destination = fixture.displayed.appending(path: "document.txt")
    #expect(!FileManager.default.fileExists(atPath: destination.path))
  }

  enum RejectedDrop: CaseIterable {
    case mountedFile, mountedFileCopy
    case mountedFolder, mountedChild, localFolder, localChild
  }

  @Test("同じ場所や自分の配下へのドロップを転送前に拒否する", arguments: RejectedDrop.allCases)
  func rejectsDropWithoutTransfer(_ target: RejectedDrop) async throws {
    let mounted = target != .localFolder && target != .localChild
    let fixture = try await Fixture(mounted: mounted)
    defer { fixture.cleanup() }
    let browser = fixture.browser
    let workspace = fixture.workspace
    let manager = FileManager.default
    if mounted {
      try #require(browser.providerID != .local)
    }

    switch target {
    case .mountedFile, .mountedFileCopy:
      workspace.setShowsSecondaryPane(true)
      let secondary = try #require(workspace.tab(for: .secondary)?.browser)
      let location = FileLocation(localURL: fixture.folder, providerID: secondary.providerID)
      secondary.open(location: location)
      await waitUntil { !secondary.isLoading }
      try #require(secondary.currentLocation.representsSameDirectory(as: location))
      #expect(
        !workspace.transferDroppedItems(
          [fixture.visible], to: .primary, copyForced: target == .mountedFileCopy))
      let names = try manager.contentsOfDirectory(atPath: fixture.displayed.path)
      #expect(Set(names) == [fixture.folder.lastPathComponent, fixture.visible.lastPathComponent])
      #expect(try Data(contentsOf: fixture.visible) == fixture.content)
    case .mountedFolder, .mountedChild, .localFolder, .localChild:
      let source = fixture.external.deletingLastPathComponent()
      let child = source.appending(path: "child", directoryHint: .isDirectory)
      try manager.createDirectory(at: child, withIntermediateDirectories: false)
      let nested = child.appending(path: "nested.txt")
      try fixture.content.write(to: nested)
      let destination = target == .mountedChild || target == .localChild ? child : source
      let location = FileLocation(localURL: destination, providerID: browser.providerID)
      #expect(
        !workspace.transferDroppedItems(
          [source], to: location, in: .primary, copyForced: false))
      let names = try manager.contentsOfDirectory(atPath: source.path)
      let childNames = try manager.contentsOfDirectory(atPath: child.path)
      #expect(Set(names) == [fixture.external.lastPathComponent, child.lastPathComponent])
      #expect(childNames == [nested.lastPathComponent])
      #expect(try Data(contentsOf: fixture.external) == fixture.content)
      #expect(try Data(contentsOf: nested) == fixture.content)
    }
    #expect(workspace.pendingTransferConflictBrowser == nil)
    let jobs = await browser.transferQueue.allJobs()
    #expect(jobs.isEmpty)
  }

  @Test("反対ペインで展開した子項目を同じ表示先の直下へ移動する")
  func movesExpandedChildToSharedDirectory() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let sub = fixture.displayed.appending(path: "sub", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
    let file = sub.appending(path: "x.txt")
    try fixture.content.write(to: file)

    let workspace = fixture.workspace
    workspace.setShowsSecondaryPane(true)
    let secondary = try #require(workspace.tab(for: .secondary)?.browser)
    let primaryLocation = fixture.browser.currentLocation
    try #require(secondary.currentLocation.representsSameDirectory(as: primaryLocation))
    secondary.load()
    await waitUntil { !secondary.isLoading }
    let folder = try #require(secondary.items.first { $0.url == sub })
    secondary.toggleExpansion(of: folder)
    await waitUntil { secondary.selectableItems.contains { $0.url == file } }
    let child = try #require(secondary.selectableItems.first { $0.url == file })
    try #require(workspace.transferDroppedItems([child.url], to: .primary, copyForced: false))
    await waitUntil {
      let jobs = await fixture.browser.transferQueue.allJobs()
      return !jobs.isEmpty && jobs.allSatisfy { $0.state.isTerminal }
    }
    let moved = fixture.displayed.appending(path: file.lastPathComponent)
    #expect(try Data(contentsOf: moved) == fixture.content)
    #expect(!FileManager.default.fileExists(atPath: file.path))
  }

  struct DropOperationCase: Sendable {
    let mask: NSDragOperation
    let expected: NSDragOperation
  }

  @Test(
    "許可された操作からgeneric、move、copyの順に選ぶ",
    arguments: [
      DropOperationCase(mask: [.generic, .move, .copy], expected: .generic),
      DropOperationCase(mask: .generic, expected: .generic),
      DropOperationCase(mask: [.generic, .copy], expected: .generic),
      DropOperationCase(mask: [.move, .copy], expected: .move),
      DropOperationCase(mask: .move, expected: .move),
      DropOperationCase(mask: .copy, expected: .copy),
      DropOperationCase(mask: .link, expected: []),
      DropOperationCase(mask: [], expected: []),
    ])
  func selectsDropOperation(_ testCase: DropOperationCase) {
    let operation = FileListView<Text, EmptyView>.Coordinator.dropOperation(
      allowedBy: testCase.mask)
    #expect(operation == testCase.expected)
  }

  @MainActor
  private struct Fixture {
    let root: URL
    let displayed: URL
    let folder: URL
    let visible: URL
    let external: URL
    let other: URL
    let content = Data("転送内容".utf8)
    let browser: FileBrowserSession
    let workspace: FileWorkspaceModel

    init(mounted: Bool = false) async throws {
      root = FileManager.default.temporaryDirectory.appending(
        path: UUID().uuidString, directoryHint: .isDirectory)
      displayed = root.appending(path: "displayed", directoryHint: .isDirectory)
      folder = displayed.appending(path: "folder", directoryHint: .isDirectory)
      visible = displayed.appending(path: "visible.txt")
      external = root.appending(path: "source/external.txt")
      other = root.appending(path: "other/second.txt")
      let directories = [
        folder, external.deletingLastPathComponent(), other.deletingLastPathComponent(),
      ]
      for directory in directories {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      }
      for file in [visible, external, other] {
        try content.write(to: file)
      }
      let provider: any FileBrowserProvider =
        mounted ? MountedVolumeProvider(volumeURL: root) : LocalFileProvider()
      browser = FileBrowserSession(
        provider: provider,
        initialLocation: FileLocation(localURL: displayed, providerID: provider.id),
        transferQueue: .isolatedForTesting())
      workspace = FileWorkspaceModel(initialBrowser: browser, fileClipboard: MemoryFileClipboard())
      browser.load()
      await waitUntil { !browser.isLoading }
      try #require(browser.items.contains { $0.url == visible })
    }

    func checkTransfer(_ files: [URL], to destination: URL, copied: Bool) async throws {
      await waitUntil {
        let jobs = await browser.transferQueue.allJobs()
        return jobs.flatMap(\.items).count >= files.count && jobs.allSatisfy { $0.state.isTerminal }
      }
      let names = try FileManager.default.contentsOfDirectory(atPath: destination.path)
      let originalNames =
        destination == displayed ? [folder.lastPathComponent, visible.lastPathComponent] : []
      #expect(Set(names) == Set(originalNames + files.map(\.lastPathComponent)))
      for file in files {
        let result = destination.appending(path: file.lastPathComponent)
        #expect(try Data(contentsOf: result) == content)
        if copied {
          #expect(try Data(contentsOf: file) == content)
        } else {
          #expect(!FileManager.default.fileExists(atPath: file.path))
        }
      }
    }

    func cleanup() {
      for tab in workspace.tabs {
        tab.browser.invalidate()
      }
      try? FileManager.default.removeItem(at: root)
    }
  }
}
