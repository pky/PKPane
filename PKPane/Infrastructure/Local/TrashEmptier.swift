import Darwin
import Foundation
import os

struct TrashEmptier: Sendable {
  private struct FileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let birthSeconds: Int
    let birthNanoseconds: Int

    init(_ info: stat) {
      device = info.st_dev
      inode = info.st_ino
      birthSeconds = info.st_birthtimespec.tv_sec
      birthNanoseconds = info.st_birthtimespec.tv_nsec
    }
  }

  let trash: URL
  private let removeItem: @Sendable (URL) throws -> Void
  private let confirmed = OSAllocatedUnfairLock<[URL: FileIdentity]?>(initialState: nil)

  init(
    home: URL = UserHomeDirectory.current,
    removeItem: @escaping @Sendable (URL) throws -> Void = {
      try FileManager.default.removeItem(at: $0)
    }
  ) {
    trash = home.standardizedFileURL.appending(path: ".Trash", directoryHint: .isDirectory)
    self.removeItem = removeItem
  }

  func items() throws -> [URL] {
    guard try trashDirectoryMetadata() != nil else { throw CocoaError(.fileReadNoSuchFile) }
    // 返されるURLの接頭辞(/private/var と /var など)が環境で変わるため、名前だけを使い、
    // removeConfirmedItem の親フォルダ比較と同じ trash 基準のURLを組み立てる。
    let names = try FileManager.default.contentsOfDirectory(atPath: trash.path)
    var snapshot: [URL: FileIdentity] = [:]
    var items: [URL] = []
    for name in names where name != ".DS_Store" {
      let entry = trash.appending(path: name, directoryHint: .inferFromPath)
      guard let info = try metadata(at: entry) else { continue }
      snapshot[entry] = FileIdentity(info)
      items.append(entry)
    }
    confirmed.withLock { [snapshot] in $0 = snapshot }
    return items
  }

  func remove(_ items: [URL]) async -> [URL] {
    let snapshot = confirmed.withLock { $0 }
    return await Task.detached(priority: .userInitiated) {
      items.filter { item in
        do {
          try removeConfirmedItem(item, snapshot: snapshot)
          return false
        } catch {
          return true
        }
      }
    }.value
  }

  private func removeConfirmedItem(_ item: URL, snapshot: [URL: FileIdentity]?) throws {
    let components = item.pathComponents
    guard item.isFileURL, !components.contains(".."), !components.contains("."),
      item.deletingLastPathComponent().path == trash.path
    else { throw CocoaError(.fileWriteInvalidFileName) }
    guard let directory = try trashDirectoryMetadata(), let current = try metadata(at: item)
    else { return }
    guard current.st_dev == directory.st_dev else { throw POSIXError(.EXDEV) }
    // 確認後に同じ名前でゴミ箱に入った別の項目を保護する。
    if let snapshot, snapshot[item] != FileIdentity(current) {
      throw CocoaError(.fileWriteUnknown)
    }
    do {
      try removeItem(item)
    } catch {
      // フォルダ内の子だけが消えた場合は、フォルダ自体の削除失敗を通知する。
      if try metadata(at: item) != nil { throw error }
    }
  }

  private func trashDirectoryMetadata() throws -> stat? {
    guard let info = try metadata(at: trash) else { return nil }
    guard info.st_mode & S_IFMT == S_IFDIR else { throw CocoaError(.fileReadUnknown) }
    return info
  }

  private func metadata(at url: URL) throws -> stat? {
    var info = stat()
    guard lstat(url.path, &info) == 0 else {
      if errno == ENOENT { return nil }
      throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
    return info
  }
}
