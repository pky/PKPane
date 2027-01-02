import Foundation

/// 他のアプリがドラッグやペーストで示したURLを、転送元として読んでよいかを決める。
/// アプリ固有の読み取り例外（~/.ssh と ~/Library/CloudStorage）の中は、URLを示されただけでも
/// 読めてしまうため、利用者の許可を伴うかを別に確かめる。
struct ExternalFileAccessPolicy: Sendable {
  var homeDirectory = UserHomeDirectory.current
  /// Sandbox の許可も反映する書き込み判定。読み取り例外だけの場所では false になる。
  var isWritable: @Sendable (String) -> Bool = {
    FileManager.default.isWritableFile(atPath: $0)
  }

  func allows(_ url: URL) -> Bool {
    guard url.isFileURL, !url.pathComponents.contains("..") else { return false }
    // 同じURLを確かめ直すとき、リンクが差し替わる前の解決結果を使わない。
    var url = url
    url.removeAllCachedResourceValues()
    let canonical =
      (try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? url.path
    let places = Self.places(from: Self.resolvedPath(canonical))
    // /.vol や /.nofollow のような、実際の場所を隠す特殊なパスは受け付けない。
    guard let item = places.first,
      places.last(where: { $0.path != "/" })?.path.hasPrefix("/.") != true
    else { return false }

    for directory in [".ssh", "Library/CloudStorage"] {
      let protected = Self.places(
        from: Self.resolvedPath(homeDirectory.appending(path: directory).path))
      // 例外の場所を含む親フォルダごと渡されると、中身まで読めてしまう。
      if protected.dropFirst().contains(where: item.isSame) { return false }
      guard let root = protected.first, let depth = places.firstIndex(where: root.isSame)
      else { continue }
      // 許可はフォルダ単位で付くため、項目自体が読み取り専用でも親への許可で判断する。
      guard directory != ".ssh", places[...depth].contains(where: { isWritable($0.path) })
      else { return false }
    }
    return true
  }

  /// 開いたファイルの実際の場所で判定する。確認後にリンクが差し替えられても、読む対象と一致する。
  func allows(openedFile descriptor: Int32) -> Bool {
    guard let url = Self.url(ofOpenedFile: descriptor) else { return false }
    return allows(url)
  }

  /// リンクを開いた先が ~/.ssh の中か。利用者はフォルダの中のリンクに気づけないため、
  /// PKPane の中から始めた転送でもリンク経由では中身を読まない。
  func linkLeadsToSSH(openedFile descriptor: Int32) -> Bool {
    guard let url = Self.url(ofOpenedFile: descriptor) else { return true }
    let ssh = Place(path: Self.resolvedPath(homeDirectory.appending(path: ".ssh").path))
    return Self.places(from: Self.resolvedPath(url.path)).contains(where: ssh.isSame)
  }

  private static func url(ofOpenedFile descriptor: Int32) -> URL? {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return nil }
    return URL(fileURLWithFileSystemRepresentation: buffer, isDirectory: false, relativeTo: nil)
  }

  private static func resolvedPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else {
      // 存在しない項目やリンク切れは、親までを解決する。
      return URL(filePath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  /// 項目自身から "/" までの各階層。
  private static func places(from path: String) -> [Place] {
    var path = path
    var result = [Place(path: path)]
    while path != "/", !path.isEmpty {
      path = (path as NSString).deletingLastPathComponent
      result.append(Place(path: path))
    }
    return result
  }

  private struct Place {
    let path: String
    private let device: dev_t?
    private let inode: ino_t

    init(path: String) {
      self.path = path
      var info = stat()
      let exists = stat(path, &info) == 0
      device = exists ? info.st_dev : nil
      inode = info.st_ino
    }

    /// firmlink（/System/Volumes/Data）や大文字小文字など、表記が違っても同じ実体なら一致する。
    func isSame(as other: Place) -> Bool {
      if path.caseInsensitiveCompare(other.path) == .orderedSame { return true }
      guard let device else { return false }
      return device == other.device && inode == other.inode
    }
  }
}
