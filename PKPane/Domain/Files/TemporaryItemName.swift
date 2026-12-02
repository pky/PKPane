import Foundation

enum TemporaryItemName {
  /// 一時名が上限を超える場合は、元の名前の末尾から文字単位で取り除く。
  /// 接頭辞と接尾辞は常に保持する。
  static func make(
    prefix: String, originalName: String, suffix: String, maximumBytes: Int = 255
  ) -> String {
    let fullName = prefix + originalName + suffix
    var utf8Bytes = fullName.utf8.count
    var decomposedBytes = fullName.decomposedStringWithCanonicalMapping.utf8.count
    guard max(utf8Bytes, decomposedBytes) > maximumBytes else { return fullName }

    // 正準分解で結合文字の順序が変わっても、合計バイト数は変わらない。
    var retainedName = originalName[...]
    while max(utf8Bytes, decomposedBytes) > maximumBytes,
      let removedCharacter = retainedName.popLast()
    {
      let removed = String(removedCharacter)
      utf8Bytes -= removed.utf8.count
      decomposedBytes -= removed.decomposedStringWithCanonicalMapping.utf8.count
    }
    return prefix + String(retainedName) + suffix
  }
}
