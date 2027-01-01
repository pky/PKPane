import Foundation

/// 他のアプリがドラッグやペーストで示したURLを、転送元として受け付けるかを決める。
/// アプリ固有の読み取り例外（~/.ssh と ~/Library/CloudStorage）の中は、URLを示されただけでも
/// 読めてしまうため、利用者の許可を伴うかを別に確かめる。
struct ExternalFileAccessPolicy {
  var homeDirectory = UserHomeDirectory.current
  /// Sandbox の許可も反映する書き込み判定。読み取り例外だけの場所では false になる。
  var isWritable: (String) -> Bool = { FileManager.default.isWritableFile(atPath: $0) }

  func allows(_ url: URL) -> Bool {
    guard url.isFileURL, !url.pathComponents.contains("..") else { return false }
    let ancestors = Self.ancestors(of: url)
    // /.vol や /.nofollow のような、実際の場所を隠す特殊なパスは受け付けない。
    guard let path = ancestors.first, ancestors.last(where: { $0 != "/" })?.hasPrefix("/.") != true
    else { return false }
    if contains(ancestors, directory: ".ssh") { return false }
    if contains(ancestors, directory: "Library/CloudStorage") { return isWritable(path) }
    return true
  }

  private func contains(_ ancestors: [String], directory: String) -> Bool {
    let root = homeDirectory.appending(path: directory).path
    let resolvedRoot = Self.resolvedPath(root)
    let identity = FileIdentity(path: root)
    return ancestors.contains { path in
      path.caseInsensitiveCompare(root) == .orderedSame
        || path.caseInsensitiveCompare(resolvedRoot) == .orderedSame
        || (identity != nil && FileIdentity(path: path) == identity)
    }
  }

  /// シンボリックリンクを解決したパスと、その親を "/" まで並べる。
  private static func ancestors(of url: URL) -> [String] {
    let canonical =
      (try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? url.path
    var path = resolvedPath(canonical)
    var result = [path]
    while path != "/", !path.isEmpty {
      path = (path as NSString).deletingLastPathComponent
      result.append(path)
    }
    return result
  }

  private static func resolvedPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else {
      // 存在しない項目やリンク切れは、親までを解決する。
      return URL(filePath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  /// firmlink（/System/Volumes/Data）や大文字小文字の違いなど、表記が違っても同じ実体なら一致する。
  private struct FileIdentity: Equatable {
    let device: dev_t
    let inode: ino_t

    init?(path: String) {
      var info = stat()
      guard stat(path, &info) == 0 else { return nil }
      device = info.st_dev
      inode = info.st_ino
    }
  }
}
