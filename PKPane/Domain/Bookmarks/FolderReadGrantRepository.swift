import Foundation

/// 開くパネルで許可したフォルダを保存し、次回起動でも同じ範囲を読めるようにする。
/// スコープを開始するため、解決したURLは標準化せずそのまま返す。
final class FolderReadGrantRepository {
  private let defaults: UserDefaults
  private let key: String
  private let codec: any FolderBookmarkCoding

  init(
    defaults: UserDefaults,
    key: String = "folder-read-access-grants",
    codec: any FolderBookmarkCoding = SystemFolderBookmarkCodec()
  ) {
    self.defaults = defaults
    self.key = key
    self.codec = codec
  }

  /// 解決できた許可だけを返す。解決できない保存データは消さずに残す。
  func load() -> [ResolvedFolderBookmark] {
    storedBookmarks().compactMap { try? codec.resolveBookmark($0) }
  }

  /// 同じパスの許可は置き換え、それ以外は追加する。
  func save(_ url: URL) throws {
    let data = try codec.createBookmark(for: url)
    let path = url.standardizedFileURL.path
    var bookmarks = storedBookmarks().filter { bookmark in
      (try? codec.resolveBookmark(bookmark))?.url.standardizedFileURL.path != path
    }
    bookmarks.append(data)
    defaults.set(bookmarks, forKey: key)
  }

  private func storedBookmarks() -> [Data] {
    defaults.array(forKey: key) as? [Data] ?? []
  }
}
