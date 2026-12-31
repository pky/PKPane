import AppKit
import SwiftUI

struct PKPaneApp: App {
  @NSApplicationDelegateAdaptor(PKPaneAppDelegate.self) private var appDelegate
  @State private var appMenuModel = AppMenuModel()
  @State private var themeModel = AppThemeModel.shared
  @State private var settingsModel = PKPaneSettingsModel()

  init() {
    let processInfo = ProcessInfo.processInfo
    let arguments = processInfo.arguments
    PKPaneLaunchFixtures.apply(
      arguments: arguments,
      environment: processInfo.environment,
      actions: PKPaneStoredLaunchFixtureActions(arguments: arguments, settingsModel: settingsModel)
    )
    let transferPreferences = TransferPreferencesStore.shared.load()
    Task {
      await TransferRateLimiter.shared.setBytesPerSecond(
        transferPreferences.bandwidthLimitBytesPerSecond)
    }
  }

  private var isUnitTestHost: Bool {
    let environment = ProcessInfo.processInfo.environment
    return environment["PKPANE_UI_TESTING"] != "1"
      && TestEnvironmentDetector.isRunningTests(environment: environment)
  }

  var body: some Scene {
    WindowGroup {
      // 単体テストのホストでは画面を作らず、実ユーザーのフォルダやNASへのアクセスと
      // それに伴うmacOSの許可ダイアログを起こさない。
      if isUnitTestHost {
        EmptyView()
      } else {
        LaunchView(
          appMenuModel: appMenuModel,
          applicationOpenRequestStore: appDelegate.applicationOpenRequestStore
        )
        .environment(\.themePalette, themeModel.palette)
      }
    }
    // 初回起動時のウィンドウサイズ。最小サイズは LaunchView 側の frame(minWidth:minHeight:)
    // が別に定める(800x520)。この2つは意味が異なるため値を揃えないこと。
    .defaultSize(width: 1200, height: 760)
    .windowToolbarLabelStyle(fixed: .titleAndIcon)
    .commands {
      AppMenuCommands(model: appMenuModel)
    }

    WindowGroup("PKPane", id: FolderWindowRequest.sceneID, for: FolderWindowRequest.self) {
      request in
      if isUnitTestHost {
        EmptyView()
      } else {
        LaunchView(
          initialFolderRequest: request.wrappedValue,
          appMenuModel: appMenuModel
        )
        .environment(\.themePalette, themeModel.palette)
      }
    }
    .defaultSize(width: 1200, height: 760)
    .windowToolbarLabelStyle(fixed: .titleAndIcon)
    .commands {
      AppMenuCommands(model: appMenuModel)
    }

    Settings {
      PKPaneSettingsView(model: settingsModel)
        .environment(\.themePalette, themeModel.palette)
    }
  }
}

@MainActor
final class PKPaneAppDelegate: NSObject, NSApplicationDelegate {
  let applicationOpenRequestStore: ApplicationOpenRequestStore

  override init() {
    applicationOpenRequestStore = ApplicationOpenRequestStore()
    super.init()
  }

  init(applicationOpenRequestStore: ApplicationOpenRequestStore) {
    self.applicationOpenRequestStore = applicationOpenRequestStore
    super.init()
  }

  func applicationDidFinishLaunching(_: Notification) {
    let environment = ProcessInfo.processInfo.environment
    let preference =
      environment["PKPANE_UI_TESTING"] == "1"
        && environment["PKPANE_UI_TEST_APPEARANCE"] == "dark"
      ? AppAppearancePreference.dark
      : AppearancePreferencesStore().load()
    AppThemeApplier.apply(preference)
    Task {
      await RemotePreviewCache.shared.prepare()
    }
  }

  func application(_: NSApplication, open urls: [URL]) {
    applicationOpenRequestStore.receive(urls)
  }

  func applicationWillTerminate(_: Notification) {
    ArchiveExtractionCache.removeDefaultCacheDirectory()
  }

  func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
    guard RemoteEditController.shared.hasUnsyncedChanges else { return .terminateNow }
    let alert = NSAlert()
    alert.messageText = "未同期の外部編集があります"
    alert.informativeText = "作業コピーは保持され、次回起動後に同期を再開できます。"
    alert.addButton(withTitle: "作業コピーを保持して終了")
    alert.addButton(withTitle: "キャンセル")
    return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
  }
}
