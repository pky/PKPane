import Testing

@testable import PKPane

@MainActor
struct PKPaneLaunchFixturesTests {
  private let folderPath = "/tmp/PKPane Fixture/書類"

  private var allArguments: [String] {
    [
      "PKPane",
      "-ui-test-folder-path", folderPath,
      "-ui-test-sftp-profile",
      "-ui-test-favorite-location",
      "-ui-test-recent-nas-connection",
      "-reset-folder-bookmark",
    ]
  }

  @Test("UIテストモードの環境変数がなければ起動時フィクスチャ処理を呼ばない")
  func skipsAllActionsWhenUITestingIsMissing() {
    let actions = RecordingLaunchFixtureActions()

    PKPaneLaunchFixtures.apply(arguments: allArguments, environment: [:], actions: actions)

    #expect(actions.calls.isEmpty)
  }

  @Test("UIテストモードが0なら起動時フィクスチャ処理を呼ばない")
  func skipsAllActionsWhenUITestingIsZero() {
    let actions = RecordingLaunchFixtureActions()

    PKPaneLaunchFixtures.apply(
      arguments: allArguments, environment: ["PKPANE_UI_TESTING": "0"], actions: actions)

    #expect(actions.calls.isEmpty)
  }

  @Test("UIテストモードではリセットを最初に実行し各処理を一度だけ呼ぶ")
  func appliesEachRequestedActionOnceWithResetFirst() {
    let actions = RecordingLaunchFixtureActions()

    PKPaneLaunchFixtures.apply(
      arguments: allArguments, environment: ["PKPANE_UI_TESTING": "1"], actions: actions)

    #expect(actions.calls.first == .resetStoredState)
    #expect(actions.calls.count == 5)
    #expect(
      Set(actions.calls) == [
        .resetStoredState,
        .prepareFolder(folderPath),
        .saveSFTPProfile,
        .addFavoriteLocation,
        .recordRecentNASConnection,
      ])
  }

  @Test("末尾のフォルダ引数に値がなければ指定されたSFTPプロファイルだけを保存する")
  func skipsFolderPreparationWhenPathIsMissing() {
    let actions = RecordingLaunchFixtureActions()

    PKPaneLaunchFixtures.apply(
      arguments: ["PKPane", "-ui-test-sftp-profile", "-ui-test-folder-path"],
      environment: ["PKPANE_UI_TESTING": "1"], actions: actions)

    #expect(actions.calls == [.saveSFTPProfile])
  }

  @Test("UIテストモードでもフィクスチャ用の引数がなければ処理を呼ばない")
  func skipsAllActionsWhenFixtureArgumentsAreMissing() {
    let actions = RecordingLaunchFixtureActions()

    PKPaneLaunchFixtures.apply(
      arguments: ["PKPane"], environment: ["PKPANE_UI_TESTING": "1"], actions: actions)

    #expect(actions.calls.isEmpty)
  }
}

@MainActor
private final class RecordingLaunchFixtureActions: PKPaneLaunchFixtureActions {
  enum Call: Hashable {
    case resetStoredState
    case prepareFolder(String)
    case saveSFTPProfile
    case addFavoriteLocation
    case recordRecentNASConnection
  }

  private(set) var calls: [Call] = []

  func resetStoredState() {
    calls.append(.resetStoredState)
  }

  func prepareFolder(path: String) {
    calls.append(.prepareFolder(path))
  }

  func saveSFTPProfile() {
    calls.append(.saveSFTPProfile)
  }

  func addFavoriteLocation() {
    calls.append(.addFavoriteLocation)
  }

  func recordRecentNASConnection() {
    calls.append(.recordRecentNASConnection)
  }
}
