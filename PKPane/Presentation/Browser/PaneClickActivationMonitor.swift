import AppKit
import SwiftUI

struct PaneClickActivationState {
  var isEnabled = true
  var hasAttachedSheet = false
  var isMenuTracking = false

  var permitsActivation: Bool {
    isEnabled && !hasAttachedSheet && !isMenuTracking
  }
}

struct PaneClickActivationMonitor: NSViewRepresentable {
  let usesNativeList: Bool
  let isEnabled: () -> Bool
  let activate: () -> Void

  func makeNSView(context: Context) -> PaneClickActivationMonitorView {
    PaneClickActivationMonitorView(
      usesNativeList: usesNativeList, isEnabled: isEnabled, activate: activate)
  }

  func updateNSView(_ view: PaneClickActivationMonitorView, context: Context) {
    view.usesNativeList = usesNativeList
    view.isEnabled = isEnabled
    view.activate = activate
    view.startEventMonitorIfNeeded()
  }

  static func dismantleNSView(_ view: PaneClickActivationMonitorView, coordinator: ()) {
    view.stopEventMonitor()
  }
}

@MainActor
final class PaneClickActivationMonitorView: NSView {
  var usesNativeList: Bool
  var isEnabled: () -> Bool
  var activate: () -> Void
  private var eventMonitor: Any?

  var isMonitoringEvents: Bool { eventMonitor != nil }
  override var acceptsFirstResponder: Bool { true }
  override var canBecomeKeyView: Bool { false }

  init(
    usesNativeList: Bool, isEnabled: @escaping () -> Bool, activate: @escaping () -> Void
  ) {
    self.usesNativeList = usesNativeList
    self.isEnabled = isEnabled
    self.activate = activate
    super.init(frame: .zero)
    // macOS 14以降は既定でbounds外もvisibleRectに含まれるため、監視範囲を制限する。
    clipsToBounds = true
  }

  required init?(coder: NSCoder) { nil }

  isolated deinit {
    stopEventMonitor()
  }

  // 背景の監視ビューはクリックやドロップを受け取らない。
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    startEventMonitorIfNeeded()
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    stopEventMonitor()
    super.viewWillMove(toWindow: newWindow)
  }

  func startEventMonitorIfNeeded() {
    guard eventMonitor == nil, window != nil else { return }
    eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [weak self] event in
      self?.processMouseDown(
        at: event.locationInWindow, eventWindow: event.window,
        isRightClick: event.type == .rightMouseDown,
        isMenuTracking: RunLoop.current.currentMode == .eventTracking)
      return event
    }
  }

  func stopEventMonitor() {
    if let eventMonitor {
      NSEvent.removeMonitor(eventMonitor)
      self.eventMonitor = nil
    }
  }

  func processMouseDown(
    at location: NSPoint, eventWindow: NSWindow?, isRightClick: Bool, isMenuTracking: Bool
  ) {
    guard let window,
      WindowEventRouting.belongsToWindow(eventWindow, owner: window),
      !isHiddenOrHasHiddenAncestor,
      bounds.intersection(visibleRect).contains(convert(location, from: nil))
    else { return }
    let state = PaneClickActivationState(
      isEnabled: isEnabled(), hasAttachedSheet: window.attachedSheet != nil,
      isMenuTracking: isMenuTracking)
    guard state.permitsActivation, NSApp.modalWindow == nil,
      let contentView = window.contentView
    else { return }

    if !isRightClick {
      // 一覧の通常の左クリックは、切替前のペイン状態でインラインリネームを判定する。
      let hitPoint = contentView.superview?.convert(location, from: nil) ?? location
      var hitView = contentView.hitTest(hitPoint)
      while let view = hitView {
        // 開閉ボタンなどは自分で左クリックを処理するため、先にペインを切り替える。
        if view is NSButton { break }
        if view is ActivatingTableView { return }
        hitView = view.superview
      }
    }

    // モデルの操作対象だけを変えると、矢印キーは旧ペインのNSTableViewへ届く。
    // 先にフォーカスを移し、拒否された場合は操作対象もそのままにする。
    let responder: NSResponder
    if usesNativeList {
      guard let table = focusTable(at: location, in: contentView) else { return }
      responder = table
    } else {
      // アイコンのControl-N/P等は既存の共通キーボードルーターが処理する。
      responder = self
    }
    guard window.makeFirstResponder(responder), window.firstResponder === responder else { return }
    activate()
  }

  private func focusTable(at location: NSPoint, in contentView: NSView) -> NSTableView? {
    let paneRect = convert(bounds.intersection(visibleRect), to: nil)
    let tables = visibleTables(in: contentView, intersecting: paneRect)
    return tables.first { $0.visibleRect.contains($0.convert(location, from: nil)) }
      ?? tables.lazy.filter { !$0.selectedRowIndexes.isEmpty }
      .map { (table: $0, minX: $0.convert($0.bounds, to: nil).minX) }
      .max { $0.minX < $1.minX }?.table
      ?? tables.first
  }

  private func visibleTables(in view: NSView, intersecting paneRect: NSRect) -> [NSTableView] {
    guard !view.isHiddenOrHasHiddenAncestor,
      paneRect.intersects(view.convert(view.visibleRect, to: nil))
    else { return [] }
    // テーブルの子（行・セル）は走査しない。ファイル件数に依存しない探索にする。
    if let table = view as? NSTableView { return [table] }
    return view.subviews.flatMap { visibleTables(in: $0, intersecting: paneRect) }
  }
}
