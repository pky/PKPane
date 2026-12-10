import Foundation

@MainActor
final class FileListColumnWidthsStore {
  static let shared = FileListColumnWidthsStore()

  private let defaults: UserDefaults
  private let storage = "file-list-column-widths"

  init(defaults: UserDefaults? = nil) {
    self.defaults = defaults ?? PKPaneUserDefaults.resolve()
  }

  func load() -> [FileListColumn: CGFloat] {
    var widths: [FileListColumn: CGFloat] = [:]
    for (rawColumn, width) in storedWidths {
      guard let column = FileListColumn(rawValue: rawColumn), width.isFinite else { continue }
      widths[column] = max(column.minWidth, CGFloat(width))
    }
    return widths
  }

  func save(_ width: CGFloat, for column: FileListColumn) {
    guard width.isFinite else { return }
    var widths = storedWidths
    let value = Double(max(column.minWidth, width))
    guard widths[column.rawValue] != value else { return }
    widths[column.rawValue] = value
    defaults.set(widths, forKey: storage)
  }

  private var storedWidths: [String: Double] {
    defaults.dictionary(forKey: storage) as? [String: Double] ?? [:]
  }
}
