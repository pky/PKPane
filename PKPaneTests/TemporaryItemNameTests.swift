import Foundation
import Testing

@testable import PKPane

struct TemporaryItemNameTests {
  private let prefix = "."
  private let suffix = ".pkpane-copy-12345678-1234-1234-1234-123456789abc"

  @Test("短い一時名は元の文字列をバイト単位で保持する")
  func keepsShortNameUnchanged() {
    let originalName = "が.txt".decomposedStringWithCanonicalMapping
    let expected = prefix + originalName + suffix

    #expect(makeName(originalName).utf8.elementsEqual(expected.utf8))
  }

  @Test("250バイトのASCII名は接頭辞と接尾辞を保持して切り詰める")
  func truncatesLongASCIIName() throws {
    let originalName = String(repeating: "0123456789", count: 25)
    let result = makeName(originalName)
    let name = try retainedName(in: result)

    #expect(result.utf8.count == 255)
    #expect(originalName.utf8.starts(with: name.utf8))
  }

  @Test("80文字の日本語名は3バイト文字の境界で切り詰める")
  func truncatesAtJapaneseCharacterBoundary() throws {
    let originalName = String(repeating: "あ", count: 80)
    let result = makeName(originalName)
    let name = try retainedName(in: result)

    #expect(result.utf8.count <= 255)
    #expect(name == String(repeating: "あ", count: 68))
  }

  @Test("NFCとNFDのどちらでも255バイト以内になる", arguments: [false, true])
  func fitsInBothCanonicalForms(decomposed: Bool) throws {
    let composedName = String(repeating: "が", count: 60)
    let originalName = decomposed ? composedName.decomposedStringWithCanonicalMapping : composedName
    let result = makeName(originalName)
    let name = try retainedName(in: result)

    #expect(result.precomposedStringWithCanonicalMapping.utf8.count <= 255)
    #expect(result.decomposedStringWithCanonicalMapping.utf8.count <= 255)
    #expect(name.utf8.elementsEqual(String(originalName.prefix(34)).utf8))
  }

  @Test("結合絵文字の内部で名前を切り詰めない")
  func keepsJoinedEmojiIntact() throws {
    let originalName = String(repeating: "👨‍👩‍👧", count: 14)
    let result = makeName(originalName)
    let name = try retainedName(in: result)

    #expect(result.utf8.count <= 255)
    #expect(Array(name) == Array(originalName.prefix(11)))
  }

  @Test("ちょうど255バイトなら保持し1バイト超える場合は末尾の1文字を削る")
  func truncatesOnlyWhenExceedingTheByteLimit() {
    let fittingName = String(repeating: "a", count: 255 - prefix.utf8.count - suffix.utf8.count)
    let expected = prefix + fittingName + suffix

    #expect(makeName(fittingName) == expected)
    #expect(makeName(fittingName + "b") == expected)
  }

  private func makeName(_ originalName: String) -> String {
    TemporaryItemName.make(prefix: prefix, originalName: originalName, suffix: suffix)
  }

  private func retainedName(in result: String) throws -> Substring {
    try #require(result.hasPrefix(prefix))
    try #require(result.hasSuffix(suffix))
    return result.dropFirst(prefix.count).dropLast(suffix.count)
  }
}
