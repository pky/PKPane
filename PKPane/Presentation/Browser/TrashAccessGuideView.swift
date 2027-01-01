import SwiftUI

/// macOSの保護でゴミ箱を読めないときに、フォルダの選択で許可を得る。
struct TrashAccessGuideView: View {
  static let settingsURL = URL(
    string:
      "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")

  let retry: () -> Void
  @State private var failureMessage: String?
  @Environment(\.openURL) private var openURL
  @Environment(FolderSelectionModel.self) private var folderSelection: FolderSelectionModel?

  var body: some View {
    ContentUnavailableView {
      Label(String(localized: "ゴミ箱を開くには許可が必要です"), systemImage: "trash")
    } description: {
      Text(
        failureMessage
          ?? String(
            localized:
              "ゴミ箱のフォルダを選ぶと開けます。開けないときは、「フルディスクアクセス」でPKPaneをオンにしてください。"
          ))
    } actions: {
      Button(String(localized: "ゴミ箱を選択…")) {
        guard let folderSelection else { return }
        let previousError = folderSelection.errorMessage
        if folderSelection.authorizeTrash() {
          failureMessage = nil
          retry()
        } else if folderSelection.errorMessage != previousError {
          failureMessage = folderSelection.errorMessage
        }
      }
      .buttonStyle(.borderedProminent)
      Button(String(localized: "システム設定を開く")) {
        if let url = Self.settingsURL { openURL(url) }
      }
    }
    .accessibilityIdentifier("provider-browser-trash-access-guide")
  }
}
