import Foundation
import Testing

@testable import PKPane

struct TransferItemOptionsAvailableNameTests {
  @Test("長いファイル名は末尾から文字単位で短縮し、接尾辞と拡張子を保持する")
  func shortensLongFileName() {
    let stem = "が" + String(repeating: "あ", count: 80)
    let suffix = "のコピー.txt"
    let name = TransferItemOptions.availableName(
      for: stem + ".txt", isDirectory: false, occupiedNames: [])

    #expect(name.utf8.count <= 255)
    #expect(name.decomposedStringWithCanonicalMapping.utf8.count <= 255)
    #expect(name.hasSuffix(suffix))
    let shortenedStem = name.dropLast(suffix.count)
    #expect(shortenedStem.count < stem.count)
    #expect(shortenedStem == stem.prefix(shortenedStem.count))
    let nameWithNextCharacter = String(stem.prefix(shortenedStem.count + 1)) + suffix
    #expect(
      nameWithNextCharacter.utf8.count > 255
        || nameWithNextCharacter.decomposedStringWithCanonicalMapping.utf8.count > 255)
  }

  @Test("長いフォルダ名はドットを含む部分も名前として扱い、複合絵文字を分割せず短縮する")
  func shortensLongDirectoryName() {
    let stem = "が" + String(repeating: "あ", count: 76) + "👩‍💻.dir"
    let suffix = "のコピー"
    let name = TransferItemOptions.availableName(
      for: stem, isDirectory: true, occupiedNames: [])

    #expect(name.utf8.count <= 255)
    #expect(name.decomposedStringWithCanonicalMapping.utf8.count <= 255)
    #expect(name.hasSuffix(suffix))
    let shortenedStem = name.dropLast(suffix.count)
    #expect(shortenedStem.count < stem.count)
    #expect(shortenedStem == stem.prefix(shortenedStem.count))
    let nameWithNextCharacter = String(stem.prefix(shortenedStem.count + 1)) + suffix
    #expect(
      nameWithNextCharacter.utf8.count > 255
        || nameWithNextCharacter.decomposedStringWithCanonicalMapping.utf8.count > 255)
  }

  @Test(
    "拡張子とコピー接尾辞が上限を超えるときは元の名前全体を末尾から短縮する",
    arguments: [
      "2024.会議録_" + String(repeating: "議", count: 80),
      "a." + String(repeating: "x", count: 250),
    ])
  func shortensWholeFileNameWhenExtensionExceedsLimit(_ originalName: String) {
    let suffix = "のコピー"
    let name = TransferItemOptions.availableName(
      for: originalName, isDirectory: false, occupiedNames: [])

    #expect(name.utf8.count <= 255)
    #expect(name.decomposedStringWithCanonicalMapping.utf8.count <= 255)
    #expect(name.hasSuffix(suffix))
    let shortenedName = name.dropLast(suffix.count)
    #expect(!shortenedName.isEmpty)
    #expect(originalName.hasPrefix(shortenedName))
  }

  @Test("短縮したコピー名が使用済みなら、連番を含めて255バイト以内に収める")
  func shortensNameAgainAfterCollision() {
    // 最初のコピー名は正準分解後に255バイトになり、連番を付けると1バイト超える。
    let firstStem = "がab" + String(repeating: "あ", count: 76)
    let originalName = firstStem + "ああ.txt"
    let occupiedNames: Set<String> = [firstStem + "のコピー.txt"]
    let name = TransferItemOptions.availableName(
      for: originalName, isDirectory: false, occupiedNames: occupiedNames)

    #expect(name.utf8.count <= 255)
    #expect(name.decomposedStringWithCanonicalMapping.utf8.count <= 255)
    #expect(!occupiedNames.contains(name))
    #expect(name == String(firstStem.dropLast()) + "のコピー2.txt")
  }

  @Test("短いファイル名とフォルダ名には従来どおりコピーの接尾辞を付ける")
  func preservesShortNames() {
    let fileCopy = TransferItemOptions.availableName(
      for: "report.txt", isDirectory: false, occupiedNames: [])
    let numberedFileCopy = TransferItemOptions.availableName(
      for: "report.txt", isDirectory: false, occupiedNames: ["reportのコピー.txt"])
    let folderCopy = TransferItemOptions.availableName(
      for: "folder", isDirectory: true, occupiedNames: [])

    #expect(fileCopy == "reportのコピー.txt")
    #expect(numberedFileCopy == "reportのコピー2.txt")
    #expect(folderCopy == "folderのコピー")
  }
}
