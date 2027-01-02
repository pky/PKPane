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
    let urls = [fixture.external]
    let destination = try fixture.drop(urls, to: target, copyForced: copyForced)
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

  @Test("ホームの .ssh 配下のURLは大文字小文字が違っても読まずに全件を拒否する", arguments: [".ssh", ".SSH"])
  func rejectsSSHDirectoryURLs(directory: String) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let key = UserHomeDirectory.current.appending(path: "\(directory)/pkpane-test-drop")
    let urls = [fixture.external, key]
    #expect(!fixture.workspace.transferDroppedItems(urls, to: .primary, copyForced: false))
    #expect(fixture.browser.errorMessage != nil)
    let destination = fixture.displayed.appending(path: fixture.external.lastPathComponent)
    #expect(!FileManager.default.fileExists(atPath: destination.path))
  }

  @Test("読み取り例外のフォルダは別の表記のURLでも見分け、書き込み許可のあるクラウドの項目だけ受け付ける")
  func checksExternalFileAccess() async throws {
    let manager = FileManager.default
    let home = manager.temporaryDirectory.appending(
      path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? manager.removeItem(at: home) }
    let ssh = home.appending(path: ".ssh", directoryHint: .isDirectory)
    let cloud = home.appending(path: "Library/CloudStorage/Drive", directoryHint: .isDirectory)
    let documents = home.appending(path: "Documents", directoryHint: .isDirectory)
    for directory in [ssh, cloud, documents] {
      try manager.createDirectory(at: directory, withIntermediateDirectories: true)
      try Data("内容".utf8).write(to: directory.appending(path: "item.txt"))
    }
    let link = documents.appending(path: "link")
    try manager.createSymbolicLink(at: link, withDestinationURL: ssh)
    var info = stat()
    try #require(stat(ssh.appending(path: "item.txt").path, &info) == 0)
    let realHome = try #require(realpath(home.path, nil))
    defer { free(realHome) }
    let realPath = String(cString: realHome)
    let firmlink = "/System/Volumes/Data\(realPath)"
    try #require(manager.fileExists(atPath: "\(firmlink)/.ssh/item.txt"))

    let readOnly = ExternalFileAccessPolicy(homeDirectory: home, isWritable: { _ in false })
    let granted = ExternalFileAccessPolicy(homeDirectory: home, isWritable: { _ in true })
    let rejected = [
      "\(home.path)/.ssh/item.txt", "\(home.path)/.ssh", "\(home.path)/.ssh/missing.txt",
      "\(firmlink)/.ssh/item.txt", "\(link.path)/item.txt", link.path,
      "\(home.path)/Documents/../.ssh/item.txt", "/.vol/\(info.st_dev)/\(info.st_ino)",
      "/.nofollow\(realPath)/.ssh/item.txt", home.path, firmlink,
      home.appending(path: "Library").path,
    ]
    for path in rejected {
      #expect(!granted.allows(URL(filePath: path)), "\(path)")
    }
    for path in ["\(cloud.path)/item.txt", "\(firmlink)/Library/CloudStorage/Drive/item.txt"] {
      #expect(!readOnly.allows(URL(filePath: path)), "\(path)")
      #expect(granted.allows(URL(filePath: path)), "\(path)")
    }
    #expect(readOnly.allows(documents.appending(path: "item.txt")))
    let folderGrant = ExternalFileAccessPolicy(
      homeDirectory: home, isWritable: { $0.hasSuffix("/CloudStorage/Drive") })
    #expect(folderGrant.allows(cloud.appending(path: "item.txt")))

    // 落としたフォルダの中にあるリンクから .ssh の中身を読まない。
    let fileLink = documents.appending(path: "key-link")
    try manager.createSymbolicLink(
      at: fileLink, withDestinationURL: ssh.appending(path: "item.txt"))
    let provider = LocalFileProvider(externalAccessPolicy: granted)
    for (name, readable) in [("item.txt", true), ("key-link", false)] {
      let item = FileItem(url: documents.appending(path: name), isDirectory: false)
      var received = Data()
      var failed = false
      do {
        for try await chunk in provider.fileChunks(for: item, chunkSize: 1024) {
          received.append(chunk)
        }
      } catch { failed = true }
      #expect(failed != readable)
      #expect(received.isEmpty != readable)
      let handle = try FileHandle(forReadingFrom: item.url)
      defer { try? handle.close() }
      #expect(granted.linkLeadsToSSH(openedFile: handle.fileDescriptor) != readable)
    }
  }

  @Test("ほかのアプリが示した実在する .ssh の項目は、タブで表示中でも転送しない", arguments: [false, true])
  func rejectsExistingSSHItem(displayed: Bool) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let ssh = fixture.root.appending(path: ".ssh", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: ssh, withIntermediateDirectories: false)
    let file = ssh.appending(path: "item.txt")
    try fixture.content.write(to: file)
    let workspace = fixture.workspace
    workspace.externalAccessPolicy = ExternalFileAccessPolicy(homeDirectory: fixture.root)
    if displayed {
      let secondary = try #require(workspace.tab(for: .secondary)?.browser)
      secondary.open(location: FileLocation(localURL: ssh))
      try #require(await waitUntil { secondary.items.contains { $0.url == file } })
    }
    let accepted = ExternalDropPolicy.$isFromAnotherApp.withValue(true) {
      workspace.transferDroppedItems([file], to: .primary, copyForced: true)
    }
    #expect(!accepted)
    #expect(fixture.browser.errorMessage != nil)
    await fixture.checkNoTransfer()
  }

  @Test("受け付けたあとに途中のフォルダが .ssh へのリンクに差し替わった項目は移動しない")
  func rejectsMoveAfterParentBecomesSSHLink() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let manager = FileManager.default
    let ssh = fixture.root.appending(path: ".ssh", directoryHint: .isDirectory)
    let parent = fixture.root.appending(path: "parent", directoryHint: .isDirectory)
    for directory in [ssh, parent] {
      try manager.createDirectory(at: directory, withIntermediateDirectories: false)
      try fixture.content.write(to: directory.appending(path: "item.txt"))
    }
    let provider = LocalFileProvider(
      externalAccessPolicy: ExternalFileAccessPolicy(homeDirectory: fixture.root))
    let item = try provider.item(at: parent.appending(path: "item.txt"))
    try manager.removeItem(at: parent)
    try manager.createSymbolicLink(at: parent, withDestinationURL: ssh)
    let destination = FileLocation(localURL: fixture.folder)
    try #require(LocalSameVolumeTransfer.canMove(item, toDirectory: destination))

    let transfer = FileBrowserSession.makeTransferExecution(
      items: [item], itemSizes: [item.size], totalBytes: item.size,
      sourceProvider: provider, destinationProvider: LocalFileProvider(),
      destinationLocation: destination, removesSourceAfterCopy: true, replacingExisting: false)
    await #expect(throws: TransferJobPartialFailure.self) {
      try await transfer({ _ in }, { _ in })
    }
    #expect(try Data(contentsOf: ssh.appending(path: "item.txt")) == fixture.content)
    #expect(try manager.contentsOfDirectory(atPath: fixture.folder.path).isEmpty)
    await #expect(throws: CocoaError.self) {
      try await provider.removeAfterCrossProviderMove(item)
    }
    #expect(try Data(contentsOf: ssh.appending(path: "item.txt")) == fixture.content)
  }

  @Test("ほかのアプリが示した項目の転送は、再起動後に許可を確かめない転送元から再試行も再開もしない")
  func rejectsUncheckedRetryAfterRelaunch() async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let queue = fixture.browser.transferQueue
    try #require(
      fixture.workspace.transferDroppedItems([fixture.external], to: .primary, copyForced: true))
    await waitUntil { await queue.allJobs().contains { $0.state == .completed } }
    let finished = try #require(await queue.allJobs().first)
    var job = try JSONDecoder().decode(
      TransferJob.self, from: JSONEncoder().encode(finished))
    #expect(job.isFromAnotherApp)
    let parent = FileLocation(localURL: fixture.external.deletingLastPathComponent())
    for checked in [false, true] {
      let source = FileBrowserSession(
        provider: LocalFileProvider(
          externalAccessPolicy: checked ? ExternalFileAccessPolicy() : nil),
        initialLocation: parent, transferQueue: queue)
      job.state = .failed
      #expect(source.prepareTransferRetry(job, to: fixture.browser) == checked)
      job.state = .paused
      #expect(source.prepareTransferResume(job, to: fixture.browser) == checked)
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

  enum VisibleDrop: CaseIterable {
    case expanded, searchResult
    case localParent, localSelf, localDescendant
    case mountedParent, mountedSelf, mountedDescendant
  }

  @Test("表示中の項目を同じペインや重なる転送先へ落とすと拒否する", arguments: VisibleDrop.allCases)
  func rejectsVisibleDrop(_ target: VisibleDrop) async throws {
    let mounted = target == .mountedParent || target == .mountedSelf || target == .mountedDescendant
    let fixture = try await Fixture(mounted: mounted)
    defer { fixture.cleanup() }
    let browser = fixture.browser
    let workspace = fixture.workspace
    let sub = fixture.displayed.appending(path: "sub", directoryHint: .isDirectory)
    let child = sub.appending(path: "child", directoryHint: .isDirectory)
    let file = sub.appending(path: "x.txt")
    let manager = FileManager.default
    try manager.createDirectory(at: child, withIntermediateDirectories: true)
    try fixture.content.write(to: file)
    browser.refresh()
    await waitUntil { browser.items.contains { $0.url == sub } }

    let source: URL
    switch target {
    case .expanded, .searchResult:
      if target == .expanded {
        let row = try #require(browser.items.first { $0.url == sub })
        browser.toggleExpansion(of: row)
      } else {
        browser.setSearchText(file.lastPathComponent)
      }
      await waitUntil { browser.selectableItems.contains { $0.url == file } }
      let item = try #require(browser.selectableItems.first { $0.url == file })
      try #require(browser.isSearchResult(item) == (target == .searchResult))
      source = item.url
    case .localParent, .localSelf, .localDescendant, .mountedParent, .mountedSelf,
      .mountedDescendant:
      let provider: any FileBrowserProvider =
        mounted ? LocalFileProvider() : MountedVolumeProvider(volumeURL: fixture.root)
      let secondary = FileBrowserSession(
        provider: provider,
        initialLocation: FileLocation(localURL: fixture.displayed, providerID: provider.id),
        transferQueue: browser.transferQueue)
      workspace.activatePane(.secondary)
      workspace.replaceActiveBrowser(with: secondary)
      secondary.load()
      workspace.activatePane(.primary)
      try #require(secondary.providerID != browser.providerID)
      let parent = target == .localParent || target == .mountedParent
      source = parent ? fixture.visible : sub
      await waitUntil { secondary.items.contains { $0.url == source } }
      try #require(secondary.items.contains { $0.url == source })
      if !parent {
        let descendant = target == .localDescendant || target == .mountedDescendant
        let location = FileLocation(
          localURL: descendant ? child : sub, providerID: browser.providerID)
        browser.open(location: location)
        await waitUntil { !browser.isLoading }
        try #require(browser.currentLocation.representsSameDirectory(as: location))
      }
    }
    #expect(!workspace.transferDroppedItems([source], to: .primary, copyForced: false))
    await fixture.checkNoTransfer()
    #expect(try Data(contentsOf: file) == fixture.content)
    #expect(try Data(contentsOf: fixture.visible) == fixture.content)
    #expect(try manager.contentsOfDirectory(atPath: child.path).isEmpty)
    let names = try manager.contentsOfDirectory(atPath: sub.path)
    #expect(Set(names) == ["child", "x.txt"])
    #expect(!manager.fileExists(atPath: fixture.displayed.appending(path: "x.txt").path))
  }

  @Test(
    "移動許可がないときは外部項目だけをコピーする",
    arguments: Target.allCases, [false, true])
  func copiesExternalItemsWithoutMovePermission(to target: Target, mixed: Bool) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    var urls = [fixture.external]
    if mixed {
      let secondary = try #require(fixture.workspace.tab(for: .secondary)?.browser)
      let location = FileLocation(localURL: fixture.other.deletingLastPathComponent())
      secondary.open(location: location)
      await waitUntil { secondary.items.contains { $0.url == fixture.other } }
      try #require(secondary.items.contains { $0.url == fixture.other })
      urls.append(fixture.other)
    }
    let destination = try fixture.drop(
      urls, to: target, copyForced: false, allowsExternalMove: false)
    try await fixture.checkTransfer(
      urls, to: destination, copied: true, moved: mixed ? fixture.other : nil)
  }

  struct MovePermission: Sendable {
    let mask: NSDragOperation
    let allowed: Bool
  }

  @Test(
    "ドロップのコールバック内だけgenericまたはmoveによる外部移動を許可する",
    arguments: [
      MovePermission(mask: .generic, allowed: true),
      MovePermission(mask: .move, allowed: true),
      MovePermission(mask: [.copy, .move], allowed: true),
      MovePermission(mask: [.copy, .generic], allowed: true),
      MovePermission(mask: .copy, allowed: false),
      MovePermission(mask: .link, allowed: false),
      MovePermission(mask: [], allowed: false),
    ], [false, true])
  func scopesExternalMovePermission(_ permission: MovePermission, intoFolder: Bool) {
    let url = URL(filePath: "/tmp/document.txt")
    let folder = FileItem(url: URL(filePath: "/tmp/target"), isDirectory: true)
    var observed: [Bool] = []
    let view = FileListView(
      items: [FileTreeRow](),
      selectedItemURLs: .constant([]),
      displayOptions: FileBrowserDisplayOptions(),
      gitStatuses: nil,
      nameCell: { Text($0.name) },
      contextMenu: { _ in EmptyView() },
      open: { _ in },
      onDropURLs: { _ in
        observed.append(ExternalDropPolicy.allowsMove)
        return true
      },
      onDropURLsIntoFolder: { _, _ in
        observed.append(ExternalDropPolicy.allowsMove)
        return true
      })
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    pasteboard.writeObjects([url as NSURL])
    let coordinator = view.makeCoordinator()
    #expect(!ExternalDropPolicy.allowsMove)
    let accepted = coordinator.acceptDrop(
      from: pasteboard, into: intoFolder ? folder : nil, allowedBy: permission.mask)
    #expect(accepted)
    #expect(observed == [permission.allowed])
    #expect(!ExternalDropPolicy.allowsMove)
  }

  @Test("異なる親の同名ファイルを一度に落とすと全件を拒否する", arguments: [false, true])
  func rejectsDuplicateNames(copyForced: Bool) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let first = fixture.external.deletingLastPathComponent().appending(path: "x.txt")
    let second = fixture.other.deletingLastPathComponent().appending(path: "x.txt")
    let otherContent = Data("別の内容".utf8)
    try fixture.content.write(to: first)
    try otherContent.write(to: second)
    #expect(
      !fixture.workspace.transferDroppedItems(
        [first, second], to: .primary, copyForced: copyForced))
    #expect(
      fixture.browser.errorMessage
        == FileBrowserSessionError.transferUnavailable.localizedDescription)
    await fixture.checkNoTransfer()
    #expect(try Data(contentsOf: first) == fixture.content)
    #expect(try Data(contentsOf: second) == otherContent)
    #expect(
      !FileManager.default.fileExists(atPath: fixture.displayed.appending(path: "x.txt").path))
  }

  @Test("外部ドロップの一時停止後は再開し、失敗後は再試行できる", arguments: [false, true])
  func recoversExternalTransfer(fails: Bool) async throws {
    let queue = TransferQueue.isolatedForTesting(maximumConcurrentTransfers: 1)
    let fixture = try await Fixture(queue: queue)
    defer { fixture.cleanup() }
    let workspace = fixture.workspace
    let blocker = TransferJob(
      kind: .copy, items: [FileItem(url: fixture.visible, isDirectory: false)],
      sourceProviderID: .local, destinationProviderID: .local,
      destination: FileLocation(localURL: fixture.folder))
    let gate = AsyncStream<Void>.makeStream()
    defer { gate.continuation.finish() }
    _ = await queue.enqueue(blocker) { _, _ in
      for await _ in gate.stream {}
    }
    try #require(workspace.transferDroppedItems([fixture.external], to: .primary, copyForced: true))
    await waitUntil { await queue.allJobs().contains { $0.state == .queued } }
    let queued = try #require(await queue.allJobs().first { $0.state == .queued })
    let saved = fixture.root.appending(path: "saved.txt")
    if fails {
      try FileManager.default.moveItem(at: fixture.external, to: saved)
    } else {
      await queue.pause(queued.id)
      try #require(await queue.allJobs().first { $0.id == queued.id }?.state == .paused)
      await waitUntil { !fixture.browser.isTransferring }
      try #require(workspace.transferDroppedItems([fixture.other], to: .primary, copyForced: true))
    }
    gate.continuation.finish()
    if fails {
      await waitUntil {
        await queue.allJobs().contains { $0.id == queued.id && $0.state == .failed }
          && !fixture.browser.isTransferring
      }
      let failed = try #require(
        await queue.allJobs().first { $0.id == queued.id && $0.state == .failed })
      try FileManager.default.moveItem(at: saved, to: fixture.external)
      try #require(workspace.retryTransferJob(failed))
    } else {
      await waitUntil { workspace.canUndoLastTransfer }
      let other = fixture.displayed.appending(path: fixture.other.lastPathComponent)
      #expect(try Data(contentsOf: other) == fixture.content)
      let paused = try #require(await queue.allJobs().first { $0.id == queued.id })
      try #require(paused.state == .paused)
      try #require(workspace.resumeTransferJob(paused))
    }
    await waitUntil {
      await queue.allJobs().contains { $0.id == queued.id && $0.state == .completed }
    }
    let result = fixture.displayed.appending(path: fixture.external.lastPathComponent)
    #expect(try Data(contentsOf: result) == fixture.content)
    #expect(try Data(contentsOf: fixture.external) == fixture.content)
  }

  @Test(
    "親フォルダの大文字小文字が異なっても同じ実体へのドロップを拒否する",
    .enabled(
      if: (try? FileManager.default.temporaryDirectory.resourceValues(
        forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) == false),
    arguments: [false, true])
  func rejectsSameDirectoryWithDifferentCase(copyForced: Bool) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let alias = fixture.root.appending(path: "DISPLAYED", directoryHint: .isDirectory)
    let file = alias.appending(path: fixture.visible.lastPathComponent)
    try #require(file.path != fixture.visible.path)
    try #require(try Data(contentsOf: file) == fixture.content)
    #expect(!fixture.workspace.transferDroppedItems([file], to: .primary, copyForced: copyForced))
    await fixture.checkNoTransfer()
    #expect(try Data(contentsOf: fixture.visible) == fixture.content)
  }

  enum PausedDrop: CaseIterable {
    case resume, failAfterResume, cancel
  }

  @Test(
    "外部ドロップの再開後は取り消し対象を更新し、キャンセル後は一時停止を解除する",
    arguments: PausedDrop.allCases)
  func finishesPausedDrop(_ action: PausedDrop) async throws {
    let queue = TransferQueue.isolatedForTesting(maximumConcurrentTransfers: 1)
    let fixture = try await Fixture(queue: queue)
    defer { fixture.cleanup() }
    let workspace = fixture.workspace
    let gate = await fixture.blockQueue()
    defer { gate.finish() }
    let source = try await fixture.dropKeepingBoth(fixture.external)
    let queued = try await fixture.job(for: fixture.external, state: .queued)
    await queue.pause(queued.id)
    await waitUntil { source.hasPausedTransfer && !fixture.browser.isTransferring }
    try #require(source.hasPausedTransfer)
    let paused = try await fixture.job(for: fixture.external, state: .paused)
    if action == .cancel {
      await queue.cancel(paused.id)
      _ = try await fixture.job(for: fixture.external, state: .cancelled)
      await waitUntil { !source.hasPausedTransfer }
      #expect(!workspace.canUndoLastTransfer)
      #expect(source.lastCompletedTransfer == nil)
      return
    }

    try #require(workspace.transferDroppedItems([fixture.other], to: .primary, copyForced: true))
    gate.finish()
    await waitUntil { workspace.canUndoLastTransfer }
    let previous = fixture.displayed.appending(path: fixture.other.lastPathComponent)
    try #require(try Data(contentsOf: previous) == fixture.content)

    let resumeGate = await fixture.blockQueue()
    defer { resumeGate.finish() }
    try #require(workspace.resumeTransferJob(paused))
    let resumed = try await fixture.job(for: fixture.external, state: .queued)
    #expect(resumed.id == paused.id)
    let saved = fixture.root.appending(path: "saved.txt")
    if action == .failAfterResume {
      try FileManager.default.moveItem(at: fixture.external, to: saved)
    }
    resumeGate.finish()
    if action == .failAfterResume {
      let failed = try await fixture.job(for: fixture.external, state: .failed)
      await waitUntil { source.canRetryLastTransfer }
      try FileManager.default.moveItem(at: saved, to: fixture.external)
      try #require(workspace.retryTransferJob(failed))
    }
    let completed = try await fixture.job(for: fixture.external, state: .completed)
    #expect(completed.id == paused.id)
    let name = try #require(completed.items.first?.transferOptions.destinationName)
    let result = fixture.displayed.appending(path: name)
    await waitUntil {
      source.lastCompletedTransfer != nil && fixture.browser.items.contains { $0.url == result }
    }
    #expect(!source.hasPausedTransfer)
    #expect(try Data(contentsOf: result) == fixture.content)
    workspace.undoLastTransfer()
    await waitUntil { !fixture.browser.isLoading }
    #expect(!FileManager.default.fileExists(atPath: result.path))
    #expect(try Data(contentsOf: previous) == fixture.content)
    #expect(!workspace.canUndoLastTransfer)
  }

  @Test(
    "同じ親からの転送をジョブごとに再試行し、別の転送元の失敗情報を維持する",
    arguments: [false, true])
  func retriesOnlyMatchingSource(reverseOrder: Bool) async throws {
    let queue = TransferQueue.isolatedForTesting(maximumConcurrentTransfers: 1)
    let fixture = try await Fixture(queue: queue)
    defer { fixture.cleanup() }
    let workspace = fixture.workspace
    let parent = fixture.external.deletingLastPathComponent()
    let second = parent.appending(path: "second.txt")
    try fixture.content.write(to: second)
    let files = [fixture.external, second]
    let gate = await fixture.blockQueue()
    defer { gate.finish() }
    let sources = [
      try await fixture.dropKeepingBoth(files[0]),
      try await fixture.dropKeepingBoth(files[1]),
    ]
    try #require(sources[0] !== sources[1])
    for file in files {
      _ = try await fixture.job(for: file, state: .queued)
      try FileManager.default.moveItem(
        at: file, to: fixture.root.appending(path: file.lastPathComponent))
    }
    gate.finish()
    try #require(await waitUntil { sources.allSatisfy(\.canRetryLastTransfer) })
    for file in files {
      try FileManager.default.moveItem(
        at: fixture.root.appending(path: file.lastPathComponent), to: file)
    }

    let secondary = try #require(workspace.tab(for: .secondary)?.browser)
    let displayed = parent.appending(path: "displayed.txt")
    try fixture.content.write(to: displayed)
    secondary.open(location: FileLocation(localURL: parent))
    try #require(await waitUntil { secondary.items.contains { $0.url == displayed } })
    let displayedGate = await fixture.blockQueue()
    defer { displayedGate.finish() }
    try #require(workspace.transferDroppedItems([displayed], to: .primary, copyForced: true))
    _ = try await fixture.job(for: displayed, state: .queued)
    let saved = fixture.root.appending(path: "saved.txt")
    try FileManager.default.moveItem(at: displayed, to: saved)
    displayedGate.finish()
    let failed = try await fixture.job(for: displayed, state: .failed)
    try #require(await waitUntil { secondary.canRetryLastTransfer })
    try FileManager.default.moveItem(at: saved, to: displayed)
    let reopened = secondary.makePeerSession()
    workspace.activatePane(.secondary)
    workspace.replaceActiveBrowser(with: reopened)
    reopened.load()
    workspace.activatePane(.primary)
    try #require(await waitUntil { reopened.items.contains { $0.url == displayed } })
    try #require(workspace.retryTransferJob(failed))
    _ = try await fixture.job(for: displayed, state: .completed)
    try #require(await waitUntil { reopened.lastCompletedTransfer != nil })
    #expect(sources.allSatisfy { $0.canRetryLastTransfer })

    for index in reverseOrder ? [1, 0] : [0, 1] {
      let file = files[index]
      let job = try await fixture.job(for: file, state: .failed)
      try #require(workspace.retryTransferJob(job))
      let completed = try await fixture.job(for: file, state: .completed)
      #expect(completed.id == job.id)
      try #require(await waitUntil { sources[index].lastCompletedTransfer != nil })
      #expect(sources[index].lastCompletedTransfer?.items.map(\.url) == [file])
      if sources[1 - index].lastCompletedTransfer == nil {
        #expect(sources[1 - index].canRetryLastTransfer)
      }
      let name = try #require(completed.items.first?.transferOptions.destinationName)
      let result = fixture.displayed.appending(path: name)
      #expect(try Data(contentsOf: result) == fixture.content)
      try #require(workspace.canUndoLastTransfer)
      workspace.undoLastTransfer()
      await waitUntil { !fixture.browser.isLoading }
      #expect(!FileManager.default.fileExists(atPath: result.path))
      #expect(
        try Data(contentsOf: fixture.displayed.appending(path: file.lastPathComponent))
          == fixture.content)
    }
  }

  @Test(
    "再試行の準備中に別の転送が一時停止しても両ペインの転送状態を維持する",
    arguments: [false, true])
  func keepsBothSessionsTransferringDuringRetry(failsAgain: Bool) async throws {
    let queue = TransferQueue.isolatedForTesting()
    let retryGate = AsyncStream<Void>.makeStream()
    let otherGate = AsyncStream<Void>.makeStream()
    let provider = RetryProvider(
      failsAgain: failsAgain, retryGate: retryGate.stream, otherGate: otherGate.stream)
    let source = FileBrowserSession(
      provider: provider,
      initialLocation: FileLocation(remotePath: "./source", providerID: provider.id),
      transferQueue: queue)
    let destination = FileBrowserSession(
      provider: provider,
      initialLocation: FileLocation(remotePath: "./destination", providerID: provider.id),
      transferQueue: queue)
    defer {
      retryGate.continuation.finish()
      otherGate.continuation.finish()
      source.invalidate()
      destination.invalidate()
    }
    let folder = FileItem(
      remotePath: "./source/folder", url: URL(filePath: "/folder"), providerID: provider.id,
      isDirectory: true)
    let other = FileItem(
      remotePath: "./source/other.txt", url: URL(filePath: "/other.txt"), providerID: provider.id,
      isDirectory: false)
    source.copy([folder], to: destination)
    try #require(await waitUntil { await queue.allJobs().first?.state == .failed })
    let failed = try #require(await queue.allJobs().first)
    try #require(
      await waitUntil { source.canRetryTransfer(failed.id) && !destination.isTransferring })

    source.retryLastTransfer()
    try #require(await waitUntil { await provider.waitingForRetry })
    try #require(!source.hasPausedTransfer && !destination.hasPausedTransfer)
    source.copy([other], to: destination)
    try #require(await waitUntil { await queue.allJobs().contains { $0.state == .running } })
    let running = try #require(await queue.allJobs().first { $0.state == .running })
    try #require(running.id != failed.id)
    await queue.pause(running.id)
    otherGate.continuation.finish()
    // 一時停止したジョブの更新を両セッションが処理した後に再試行の状態を確認する。
    try #require(await waitUntil { source.hasPausedTransfer && destination.hasPausedTransfer })
    let jobs = await queue.allJobs()
    try #require(jobs.first { $0.id == running.id }?.state == .paused)
    try #require(jobs.first { $0.id == failed.id }?.state == .failed)
    #expect(source.isTransferring)
    #expect(destination.isTransferring)

    retryGate.continuation.finish()
    let expected: TransferJob.State = failsAgain ? .failed : .completed
    try #require(
      await waitUntil {
        let job = await queue.allJobs().first { $0.id == failed.id }
        return job?.state == expected && job?.updatedAt != failed.updatedAt
      })
    await waitUntil { !source.isTransferring && !destination.isTransferring }
    if failsAgain {
      #expect(source.canRetryTransfer(failed.id))
    } else {
      await waitUntil { source.lastCompletedTransfer != nil }
      #expect(source.lastCompletedTransfer?.items.map(\.location) == [folder.location])
    }
  }

  @Test("転送先のペインが別のフォルダへ移ったあとは元の転送先への再試行を受け付けない")
  func rejectsRetryAfterDestinationNavigated() async throws {
    let queue = TransferQueue.isolatedForTesting()
    let retryGate = AsyncStream<Void>.makeStream()
    let otherGate = AsyncStream<Void>.makeStream()
    let provider = RetryProvider(
      failsAgain: false, retryGate: retryGate.stream, otherGate: otherGate.stream)
    let source = FileBrowserSession(
      provider: provider,
      initialLocation: FileLocation(remotePath: "./source", providerID: provider.id),
      transferQueue: queue)
    let destination = FileBrowserSession(
      provider: provider,
      initialLocation: FileLocation(remotePath: "./destination", providerID: provider.id),
      transferQueue: queue)
    defer {
      retryGate.continuation.finish()
      otherGate.continuation.finish()
      source.invalidate()
      destination.invalidate()
    }
    let folder = FileItem(
      remotePath: "./source/folder", url: URL(filePath: "/folder"), providerID: provider.id,
      isDirectory: true)
    source.copy([folder], to: destination)
    try #require(await waitUntil { await queue.allJobs().first?.state == .failed })
    let failed = try #require(await queue.allJobs().first)
    try #require(
      await waitUntil { source.canRetryTransfer(failed.id) && !destination.isTransferring })
    #expect(source.canRetryTransfer(failed))

    destination.open(location: FileLocation(remotePath: "./elsewhere", providerID: provider.id))
    try #require(
      await waitUntil { destination.currentLocation.remotePath == "./elsewhere" })
    #expect(!source.canRetryTransfer(failed))
  }

  private actor RetryProvider: FileBrowserTransferProvider {
    nonisolated let id = FileProviderID(rawValue: "retry")
    nonisolated let connectionID: FileProviderConnectionID? = nil
    nonisolated let capabilities: FileProviderCapabilities = [.read, .write, .copyWithinProvider]
    private let failsAgain: Bool
    private let retryGate: AsyncStream<Void>
    private let otherGate: AsyncStream<Void>
    private var failedOnce = false
    private(set) var waitingForRetry = false

    init(failsAgain: Bool, retryGate: AsyncStream<Void>, otherGate: AsyncStream<Void>) {
      self.failsAgain = failsAgain
      self.retryGate = retryGate
      self.otherGate = otherGate
    }

    func contents(of location: FileLocation) async throws -> [FileItem] {
      if location.remotePath == "./source/folder" && failedOnce {
        waitingForRetry = true
        for await _ in retryGate {}
      }
      return []
    }

    func copy(_ item: FileItem, to directory: FileLocation, replacingExisting: Bool) async throws {
      if !item.isDirectory {
        for await _ in otherGate {}
        try Task.checkCancellation()
        return
      }
      guard failedOnce && !failsAgain else {
        failedOnce = true
        throw CocoaError(.fileWriteUnknown)
      }
    }

    nonisolated func parent(of location: FileLocation) -> FileLocation? { nil }

    nonisolated func breadcrumbs(
      for location: FileLocation, constrainedTo root: FileLocation?
    ) -> [FileBrowserBreadcrumb] { [] }

    func createDirectory(named name: String, in location: FileLocation) async throws {
      throw CocoaError(.fileWriteUnknown)
    }

    func rename(_ item: FileItem, to name: String) async throws {
      throw CocoaError(.fileWriteUnknown)
    }

    func delete(_ item: FileItem) async throws {
      throw CocoaError(.fileWriteUnknown)
    }

    func move(_ item: FileItem, to directory: FileLocation, replacingExisting: Bool) async throws {
      throw CocoaError(.fileWriteUnknown)
    }

    func removeAfterCrossProviderMove(_ item: FileItem) async throws {
      throw CocoaError(.fileWriteUnknown)
    }
  }

  private struct DeniedProvider: FileBrowserOperationProvider {
    let id = FileProviderID.local
    let connectionID: FileProviderConnectionID? = nil
    let capabilities: FileProviderCapabilities = [.read, .write]
    let listingError: CocoaError.Code

    func contents(of location: FileLocation) async throws -> [FileItem] {
      throw CocoaError(listingError)
    }

    func parent(of location: FileLocation) -> FileLocation? { nil }
    func breadcrumbs(for location: FileLocation, constrainedTo root: FileLocation?)
      -> [FileBrowserBreadcrumb]
    {
      []
    }
    func createDirectory(named name: String, in location: FileLocation) async throws {
      throw CocoaError(.fileWriteNoPermission)
    }
    func rename(_ item: FileItem, to name: String) async throws {
      throw CocoaError(.fileWriteNoPermission)
    }
    func delete(_ item: FileItem) async throws {
      throw CocoaError(.fileWriteNoPermission)
    }
  }

  @Test(
    "ゴミ箱の一覧取得で権限エラーが出たときだけ案内を表示する",
    arguments: [false, true], [false, true])
  func limitsTrashGuidanceToListing(trash: Bool, denied: Bool) async throws {
    let url =
      trash
      ? UserHomeDirectory.current.appending(path: ".Trash", directoryHint: .isDirectory)
      : FileManager.default.temporaryDirectory
    let provider = DeniedProvider(
      listingError: denied ? .fileReadNoPermission : .fileReadNoSuchFile)
    let browser = FileBrowserSession(
      provider: provider, initialLocation: FileLocation(localURL: url),
      transferQueue: .isolatedForTesting())
    let workspace = FileWorkspaceModel(
      initialBrowser: browser, fileClipboard: MemoryFileClipboard())
    defer {
      for tab in workspace.tabs {
        tab.browser.invalidate()
      }
    }
    browser.load()
    await waitUntil { !browser.isLoading }
    let message = try #require(browser.errorMessage)
    #expect(browser.needsFullDiskAccessForTrash == (trash && denied))
    #expect(workspace.fileOperationErrorMessage == (trash && denied ? nil : message))
    browser.delete(FileItem(url: url.appending(path: "document.txt"), isDirectory: false))
    await waitUntil { !browser.isLoading }
    #expect(!browser.needsFullDiskAccessForTrash)
    #expect(workspace.fileOperationErrorMessage != nil)
    browser.presentError(CocoaError(.fileReadNoPermission))
    #expect(!browser.needsFullDiskAccessForTrash)
    #expect(workspace.fileOperationErrorMessage == browser.errorMessage)
  }

  @Test(
    "表示中の項目と外部項目が同名なら順序にかかわらず全件を拒否する",
    arguments: [false, true])
  func rejectsMixedDuplicateNames(externalFirst: Bool) async throws {
    let fixture = try await Fixture()
    defer { fixture.cleanup() }
    let external = fixture.external.deletingLastPathComponent().appending(
      path: fixture.visible.lastPathComponent)
    let content = Data("外部".utf8)
    try content.write(to: external)
    let urls = externalFirst ? [external, fixture.visible] : [fixture.visible, external]
    let row = try #require(fixture.browser.items.first { $0.url == fixture.folder })
    #expect(
      !fixture.workspace.transferDroppedItems(urls, into: row, in: .primary, copyForced: false))
    #expect(
      fixture.browser.errorMessage
        == FileBrowserSessionError.transferUnavailable.localizedDescription)
    await fixture.checkNoTransfer()
    #expect(try Data(contentsOf: external) == content)
    #expect(try Data(contentsOf: fixture.visible) == fixture.content)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path).isEmpty)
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

    init(mounted: Bool = false, queue: TransferQueue = .isolatedForTesting()) async throws {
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
        transferQueue: queue)
      workspace = FileWorkspaceModel(initialBrowser: browser, fileClipboard: MemoryFileClipboard())
      browser.load()
      await waitUntil { !browser.isLoading }
      try #require(browser.items.contains { $0.url == visible })
    }

    func drop(
      _ urls: [URL], to target: Target, copyForced: Bool, allowsExternalMove: Bool = true
    ) throws -> URL {
      let destination = target == .pane ? displayed : folder
      let accepted: Bool
      switch target {
      case .pane:
        accepted = workspace.transferDroppedItems(
          urls, to: .primary, copyForced: copyForced, allowsExternalMove: allowsExternalMove)
      case .folderRow:
        let row = try #require(browser.items.first { $0.url == destination })
        accepted = workspace.transferDroppedItems(
          urls, into: row, in: .primary, copyForced: copyForced,
          allowsExternalMove: allowsExternalMove)
      case .column:
        accepted = workspace.transferDroppedItems(
          urls, to: FileLocation(localURL: destination, providerID: .local),
          in: .primary, copyForced: copyForced, allowsExternalMove: allowsExternalMove)
      case .sidebar:
        let session = FileBrowserSession(
          provider: LocalFileProvider(),
          initialLocation: FileLocation(localURL: destination, providerID: .local),
          transferQueue: browser.transferQueue)
        accepted = workspace.transferDroppedItems(
          urls, to: session, copyForced: copyForced, allowsExternalMove: allowsExternalMove)
      }
      try #require(accepted)
      return destination
    }

    func blockQueue() async -> AsyncStream<Void>.Continuation {
      let gate = AsyncStream<Void>.makeStream()
      let blocker = TransferJob(
        kind: .copy, items: [FileItem(url: visible, isDirectory: false)],
        sourceProviderID: .local, destinationProviderID: .local,
        destination: FileLocation(localURL: folder))
      _ = await browser.transferQueue.enqueue(blocker) { _, _ in
        for await _ in gate.stream {}
      }
      return gate.continuation
    }

    func dropKeepingBoth(_ file: URL) async throws -> FileBrowserSession {
      let original = displayed.appending(path: file.lastPathComponent)
      try content.write(to: original)
      browser.refresh()
      try #require(await waitUntil { browser.items.contains { $0.url == original } })
      try #require(workspace.transferDroppedItems([file], to: .primary, copyForced: true))
      let source = try #require(workspace.pendingTransferConflictBrowser)
      source.resolvePendingTransferConflict(.keepBoth)
      return source
    }

    func job(for file: URL, state: TransferJob.State) async throws -> TransferJob {
      let queue = browser.transferQueue
      await waitUntil {
        await queue.allJobs().contains {
          $0.items.first?.location.localURL == file && $0.state == state
        }
      }
      return try #require(
        await queue.allJobs().first {
          $0.items.first?.location.localURL == file && $0.state == state
        })
    }

    func checkNoTransfer() async {
      #expect(workspace.pendingTransferConflictBrowser == nil)
      let jobs = await browser.transferQueue.allJobs()
      #expect(jobs.isEmpty)
    }

    func checkTransfer(
      _ files: [URL], to destination: URL, copied: Bool, moved: URL? = nil
    ) async throws {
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
        if copied && file != moved {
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
