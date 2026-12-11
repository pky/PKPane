import Foundation
import Testing

@testable import PKPane

@Suite("名前の並べ替え方向")
struct SortDirectionTests {
  @MainActor
  @Test("名前の昇順ではaが先頭、列ヘッダを押すたびに両ペインの並びが反転する")
  func nameHeaderReversesBothPanes() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("sort-direction-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["c.txt", "a.txt", "b.txt"] {
      try Data("x".utf8).write(to: root.appendingPathComponent(name))
    }
    let provider = LocalFileProvider()
    let workspace = FileWorkspaceModel(
      initialBrowser: FileBrowserSession(
        provider: provider,
        initialLocation: FileLocation(localURL: root, providerID: provider.id),
        transferQueue: .isolatedForTesting()))
    let primary = try #require(workspace.tab(for: .primary))
    let secondary = try #require(workspace.tab(for: .secondary))
    for tab in [primary, secondary] {
      tab.browser.load()
    }
    await waitUntil("両ペインの読み込み") {
      [primary, secondary].allSatisfy { !$0.browser.isLoading && $0.browser.items.count == 3 }
    }

    func names(_ tab: FileWorkspaceTab) -> [String] {
      tab.browser.flattenedRows(
        matching: "", sortOrder: tab.sortOrder, ascending: tab.sortAscending,
        includesHiddenItems: false
      ).map { $0.item.name }
    }

    #expect(names(primary) == ["a.txt", "b.txt", "c.txt"])
    #expect(names(secondary) == ["a.txt", "b.txt", "c.txt"])

    workspace.applySortRequest(.name, in: .secondary)
    #expect(names(primary) == ["c.txt", "b.txt", "a.txt"])
    #expect(names(secondary) == ["c.txt", "b.txt", "a.txt"])

    workspace.toggleSortDirection()
    #expect(names(primary) == ["a.txt", "b.txt", "c.txt"])
    #expect(names(secondary) == ["a.txt", "b.txt", "c.txt"])
  }
}
