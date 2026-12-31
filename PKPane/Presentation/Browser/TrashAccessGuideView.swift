import SwiftUI

/// macOSの保護でゴミ箱を読めないときに、許可を与える設定画面へ案内する。
struct TrashAccessGuideView: View {
  static let settingsURL = URL(
    string:
      "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")

  let retry: () -> Void
  @Environment(\.openURL) private var openURL

  var body: some View {
    ContentUnavailableView {
      Label(String(localized: "ゴミ箱を開くには許可が必要です"), systemImage: "trash")
    } description: {
      Text(
        String(
          localized:
            "「フルディスクアクセス」でPKPaneをオンにして、PKPaneを開き直してください。すでにオンのときは、一覧から削除して追加し直してください。"
        ))
    } actions: {
      Button(String(localized: "システム設定を開く")) {
        if let url = Self.settingsURL { openURL(url) }
      }
      .buttonStyle(.borderedProminent)
      Button("再試行", action: retry)
    }
    .accessibilityIdentifier("provider-browser-trash-access-guide")
  }
}
