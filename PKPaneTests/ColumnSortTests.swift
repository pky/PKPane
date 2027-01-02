import AppKit
import SwiftUI
import Testing

@testable import PKPane

@MainActor
struct ColumnSortTests {
  @Test("並べ替えの変更は表示中の全カラムとあとから開いたカラムの行順に反映する")
  func sortChangeReordersDisplayedAndLaterOpenedColumns() async throws {
    let rootURL = FileManager.default.temporaryDirectory
      .appending(path: "pkpane-column-sort-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: rootURL) }
    for folder in ["a-folder", "b-folder"] {
      try FileManager.default.createDirectory(
        at: rootURL.appending(path: folder), withIntermediateDirectories: true)
    }
    for (path, size) in [
      ("c.txt", 3), ("d.txt", 1),
      ("a-folder/e.txt", 3), ("a-folder/f.txt", 1),
      ("b-folder/g.txt", 3), ("b-folder/h.txt", 1),
    ] {
      try Data(repeating: 0, count: size).write(to: rootURL.appending(path: path))
    }

    let provider = LocalFileProvider()
    let rootLocation = FileLocation(directoryURL: rootURL, providerID: provider.id)
    let session = FileBrowserSession(
      provider: provider, initialLocation: rootLocation, transferQueue: .isolatedForTesting())
    defer { session.invalidate() }
    let workspace = FileWorkspaceModel(initialBrowser: session)
    session.load()
    await waitUntil("一覧の読み込みが期限内に完了しなかった") {
      !session.isLoading && session.items.count == 4
    }
    session.beginColumnBrowsing()
    let firstFolder = try #require(session.items.first { $0.name == "a-folder" })
    let secondFolder = try #require(session.items.first { $0.name == "b-folder" })
    session.selectColumnItem(firstFolder, inColumnAt: rootLocation)

    let hosting = NSHostingView(rootView: ColumnSortHarness(workspace: workspace))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 720, height: 400),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentView = hosting

    await expectRows(
      [["a-folder", "b-folder", "c.txt", "d.txt"], ["e.txt", "f.txt"]], in: hosting)

    workspace.setSortAscending(false)
    await expectRows(
      [["d.txt", "c.txt", "b-folder", "a-folder"], ["f.txt", "e.txt"]], in: hosting)
    #expect(
      session.columnState.columns.map(\.location) == [rootLocation, firstFolder.location])
    #expect(session.columnState.columns.first?.selectedItemURLs == [firstFolder.url])
    let rootTable = try #require(tables(in: hosting).first { $0.numberOfRows == 4 })
    #expect(rootTable.selectedRowIndexes == IndexSet(integer: 3))

    workspace.setSortOrder(.size)
    await expectRows(
      [["c.txt", "d.txt", "b-folder", "a-folder"], ["e.txt", "f.txt"]], in: hosting)

    workspace.setSortAscending(true)
    session.selectColumnItem(secondFolder, inColumnAt: rootLocation)
    await expectRows(
      [["a-folder", "b-folder", "d.txt", "c.txt"], ["h.txt", "g.txt"]], in: hosting)
  }

  private func expectRows(
    _ expected: Set<[String]>, in hosting: NSView,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    await waitUntil(
      "カラムの行順が期待と一致しなかった: \(tables(in: hosting).map(rowNames))",
      sourceLocation: sourceLocation
    ) {
      hosting.layoutSubtreeIfNeeded()
      return Set(tables(in: hosting).map(rowNames)) == expected
    }
  }

  private func rowNames(in table: NSTableView) -> [String] {
    (0..<table.numberOfRows).compactMap { row in
      let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView
      return cell?.textField?.stringValue
    }
  }

  private func tables(in view: NSView) -> [NSTableView] {
    if let table = view as? NSTableView { return [table] }
    return view.subviews.flatMap { tables(in: $0) }
  }
}

private struct ColumnSortHarness: View {
  let workspace: FileWorkspaceModel

  var body: some View {
    let tab = workspace.activeTab
    FileBrowserContent(
      items: [],
      selectedItemURLs: .constant([]),
      browserViewMode: .column,
      displayOptions: FileBrowserDisplayOptions(viewMode: .column),
      gitStatuses: nil,
      nameCell: { item in Text(item.name) },
      contextMenu: { _ in EmptyView() },
      select: { _ in },
      open: { _ in },
      supportsDragging: false,
      columns: tab.browser.displayColumns(
        matching: "", sortOrder: tab.sortOrder, ascending: tab.sortAscending,
        includesHiddenItems: true),
      onSelectColumnItems: { _, _ in }
    )
    .frame(width: 720, height: 400)
  }
}
