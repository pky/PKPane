import AppKit
import Testing

@testable import PKPane

@MainActor
struct TrashAlertTests {
  private let window = NSWindow(
    contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 480),
    styleMask: [.titled], backing: .buffered, defer: false)

  init() {
    window.isReleasedWhenClosed = false
    window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
    window.orderFront(nil)
  }

  @Test("削除を確定するとtrueを返し、同じウインドウに通知を表示できる")
  func confirmThenNotify() async throws {
    defer { closeWindow() }
    try await confirm(accept: true)
    try await notify()
  }

  @Test("キャンセルを押すと確認シートが閉じてfalseを返す")
  func cancelConfirmation() async throws {
    defer { closeWindow() }
    try await confirm(accept: false)
  }

  @Test("通知は指定したウインドウに表示され、閉じると処理が戻る")
  func standaloneNotification() async throws {
    defer { closeWindow() }
    try await notify()
  }

  private func confirm(accept: Bool) async throws {
    let itemCount = 37
    var result: Bool?
    let task = Task { @MainActor in
      result = await TrashAlert.confirm(itemCount: itemCount, in: window)
    }
    defer { task.cancel() }

    let sheet = try await visibleSheet()
    let content = try #require(sheet.contentView)
    let labels = descendants(of: content, matching: NSTextField.self)
    let prompt = String(localized: "ゴミ箱を空にしますか？")
    #expect(labels.contains { $0.stringValue == prompt })
    #expect(labels.contains { $0.stringValue.contains(String(itemCount)) })

    let buttons = descendants(of: content, matching: NSButton.self)
    let emptyTitle = String(localized: "ゴミ箱を空にする")
    let empty = try #require(buttons.first { $0.title == emptyTitle })
    let cancel = try #require(buttons.first { $0.title == String(localized: "キャンセル") })
    #expect(empty.keyEquivalent != "\r")
    #expect(sheet.defaultButtonCell !== empty.cell)
    #expect(result == nil)

    let button = accept ? empty : cancel
    button.performClick(nil)
    await waitUntil("確認シートが閉じて結果が返るまでに期限を過ぎた") {
      window.attachedSheet == nil && !sheet.isVisible && result != nil
    }
    #expect(result == accept)
  }

  private func notify() async throws {
    let message = "処理が完了しました"
    var returned = false
    let task = Task { @MainActor in
      await TrashAlert.notify(message, in: window)
      returned = true
    }
    defer { task.cancel() }

    let sheet = try await visibleSheet()
    let content = try #require(sheet.contentView)
    let labels = descendants(of: content, matching: NSTextField.self)
    #expect(labels.contains { $0.stringValue == message })
    let buttons = descendants(of: content, matching: NSButton.self)
    let close = try #require(buttons.first { $0.title == String(localized: "閉じる") })
    #expect(!returned)
    close.performClick(nil)
    await waitUntil("通知シートが閉じて処理が戻るまでに期限を過ぎた") {
      window.attachedSheet == nil && !sheet.isVisible && returned
    }
  }

  private func visibleSheet() async throws -> NSWindow {
    await waitUntil("指定したウインドウにシートが表示されなかった") {
      window.attachedSheet?.isVisible == true
    }
    return try #require(window.attachedSheet)
  }

  private func descendants<View: NSView>(of view: NSView, matching type: View.Type) -> [View] {
    view.subviews.flatMap { child in
      let matches = (child as? View).map { [$0] } ?? []
      return matches + descendants(of: child, matching: type)
    }
  }

  private func closeWindow() {
    if let sheet = window.attachedSheet {
      window.endSheet(sheet, returnCode: .cancel)
      sheet.orderOut(nil)
    }
    window.close()
  }
}
