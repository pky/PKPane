import AppKit

/// ゴミ箱を空にする前の確認と、結果の通知。
@MainActor
enum TrashAlert {
  static func confirm(itemCount: Int, in window: NSWindow?) async -> Bool {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = String(localized: "ゴミ箱を空にしますか？")
    alert.informativeText = String(localized: "\(itemCount)項目を完全に削除します。この操作は取り消せません。")
    let emptyButton = alert.addButton(withTitle: String(localized: "ゴミ箱を空にする"))
    emptyButton.hasDestructiveAction = true
    // Returnキーの誤操作で完全に削除しないよう、既定のボタンにしない。
    emptyButton.keyEquivalent = ""
    alert.addButton(withTitle: String(localized: "キャンセル")).keyEquivalent = "\u{1b}"
    return await present(alert, in: window) == .alertFirstButtonReturn
  }

  static func notify(_ message: String, in window: NSWindow?) async {
    let alert = NSAlert()
    alert.messageText = message
    alert.addButton(withTitle: String(localized: "閉じる"))
    _ = await present(alert, in: window)
  }

  private static func present(
    _ alert: NSAlert, in window: NSWindow?
  ) async -> NSApplication.ModalResponse {
    // シートは、別のシートの表示中は待たされ、閉じるか最小化したウインドウでは見えない。
    guard let window, window.isVisible, !window.isMiniaturized, window.attachedSheet == nil else {
      return alert.runModal()
    }
    return await alert.beginSheetModal(for: window)
  }
}
