import AppKit
import SwiftUI
import Testing

@testable import PKPane

@MainActor
struct PaneClickActivationTests {
  @Test("非アクティブなペインへマウスを移動しても操作対象とフォーカスを保つ")
  func applicationMouseMovementDoesNotActivate() throws {
    let fixture = Fixture()
    fixture.window.acceptsMouseMovedEvents = true
    try #require(fixture.monitor.isMonitoringEvents)

    NSApp.sendEvent(
      try mouseEvent(.mouseMoved, in: fixture.window, at: fixture.tablePoint))

    fixture.expectUnchanged()
  }

  @Test("監視を開始・終了しても既存のマウス移動イベント受付設定を保つ", arguments: [false, true])
  func preservesWindowMouseMoveAcceptance(initialValue: Bool) {
    let window = ClickTestWindow()
    window.acceptsMouseMovedEvents = initialValue
    let monitor = PaneClickActivationMonitorView(
      usesNativeList: false, isEnabled: { true }, activate: {})
    window.contentView?.addSubview(monitor)

    #expect(monitor.isMonitoringEvents)
    #expect(window.acceptsMouseMovedEvents == initialValue)
    monitor.removeFromSuperview()
    #expect(!monitor.isMonitoringEvents)
    #expect(window.acceptsMouseMovedEvents == initialValue)
  }

  @Test(
    "アプリに届く左右のクリックでパンくず側の一覧にフォーカスし、イベントを渡す",
    arguments: [NSEvent.EventType.leftMouseDown, .rightMouseDown])
  func applicationMouseDownActivatesBreadcrumbPane(type: NSEvent.EventType) throws {
    let fixture = Fixture()
    fixture.monitor.activate = { [weak fixture] in
      #expect(fixture?.window.firstResponder === fixture?.target)
      fixture?.activations += 1
    }
    #expect(!fixture.window.isVisible)
    try #require(fixture.hitView(at: fixture.breadcrumbPoint) === fixture.breadcrumb)
    let event = try mouseEvent(type, in: fixture.window, at: fixture.breadcrumbPoint)

    NSApp.sendEvent(event)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === fixture.target)
    #expect(fixture.window.deliveredMouseDown === event)
  }

  @Test("SwiftUIの背景にある監視ビューへアプリ経由のクリックが届く")
  func applicationEventReachesSwiftUIBackground() throws {
    let fixture = Fixture()
    fixture.monitor.removeFromSuperview()
    fixture.sourceScroll.removeFromSuperview()
    fixture.targetScroll.removeFromSuperview()
    fixture.breadcrumb.removeFromSuperview()
    let hosting = NSHostingView(
      rootView: HStack(spacing: 0) {
        HostedView(view: fixture.sourceScroll).frame(width: 200, height: 200)
        VStack(spacing: 0) {
          HostedView(view: fixture.breadcrumb).frame(width: 200, height: 50)
          HostedView(view: fixture.targetScroll).frame(width: 200, height: 150)
        }
        .background {
          PaneClickActivationMonitor(
            usesNativeList: true, isEnabled: { true },
            activate: { [weak fixture] in fixture?.activations += 1 }
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }.frame(width: 400, height: 200))
    fixture.window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    defer { fixture.window.contentView = nil }
    let monitor = try #require(descendantMonitor(in: hosting))
    try #require(monitor.isMonitoringEvents)
    try #require(fixture.window.makeFirstResponder(fixture.source))
    #expect(!fixture.window.isVisible)
    let location = fixture.breadcrumb.convert(
      NSPoint(x: fixture.breadcrumb.bounds.midX, y: fixture.breadcrumb.bounds.midY), to: nil)
    try #require(monitor.visibleRect.contains(monitor.convert(location, from: nil)))
    try #require(fixture.hitView(at: location) === fixture.breadcrumb)

    NSApp.sendEvent(try mouseEvent(.leftMouseDown, in: fixture.window, at: location))

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === fixture.target)
  }

  @Test(
    "自分でペインを切り替えるテーブルとその子ビューでは監視が先に切り替えない",
    arguments: [false, true])
  func leavesActivationToActivatingTable(hitsDescendant: Bool) throws {
    let target = ActivatingTableView(frame: Fixture.targetTableFrame)
    let fixture = Fixture(target: target)
    let selection = IndexSet(integer: 1)
    target.selectRowIndexes(selection, byExtendingSelection: false)
    let location: NSPoint
    if hitsDescendant {
      let cellBackground = NSView(frame: NSRect(x: 20, y: 90, width: 80, height: 24))
      target.addSubview(cellBackground)
      location = cellBackground.convert(NSPoint(x: 40, y: 12), to: nil)
      try #require(fixture.hitView(at: location) === cellBackground)
    } else {
      location = target.convert(NSPoint(x: 50, y: 100), to: nil)
      try #require(fixture.hitView(at: location) === target)
    }

    fixture.click(at: location)

    fixture.expectUnchanged()
    #expect(target.selectedRowIndexes == selection)
  }

  @Test("一覧内の開閉ボタンを左クリックすると一覧にフォーカスしてペインを切り替える")
  func leftClickOnTableButtonActivatesAndFocusesTable() throws {
    let target = ActivatingTableView(frame: Fixture.targetTableFrame)
    let fixture = Fixture(target: target)
    let button = NSButton(frame: NSRect(x: 20, y: 90, width: 80, height: 24))
    target.addSubview(button)
    let location = button.convert(NSPoint(x: 40, y: 12), to: nil)
    try #require(fixture.hitView(at: location) === button)

    fixture.click(at: location)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === target)
  }

  @Test(
    "一覧本体や子ビューを右クリックすると一覧にフォーカスしてペインを切り替える",
    arguments: [false, true])
  func rightClickOnActivatingTableActivatesAndFocusesTable(hitsDescendant: Bool) throws {
    let target = ActivatingTableView(frame: Fixture.targetTableFrame)
    let fixture = Fixture(target: target)
    let location = target.convert(NSPoint(x: 50, y: 100), to: nil)
    let expectedHit: NSView
    if hitsDescendant {
      let cellBackground = NSView(frame: NSRect(x: 20, y: 90, width: 80, height: 24))
      target.addSubview(cellBackground)
      expectedHit = cellBackground
    } else {
      expectedHit = target
    }
    try #require(fixture.hitView(at: location) === expectedHit)

    fixture.click(at: location, isRightClick: true)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === target)
  }

  @Test("通常の一覧では選択を変えず、クリック位置のテーブルに先にフォーカスする")
  func focusesPlainTableBeforeActivationWithoutChangingSelection() throws {
    let fixture = Fixture()
    let sourceSelection = IndexSet(integer: 0)
    let targetSelection = IndexSet(integer: 1)
    fixture.source.selectRowIndexes(sourceSelection, byExtendingSelection: false)
    fixture.target.selectRowIndexes(targetSelection, byExtendingSelection: false)
    fixture.monitor.activate = { [weak fixture] in
      #expect(fixture?.window.firstResponder === fixture?.target)
      fixture?.activations += 1
    }
    let hit = try #require(fixture.hitView(at: fixture.tablePoint))
    try #require(hit === fixture.target || hit.isDescendant(of: fixture.target))

    fixture.click(at: fixture.tablePoint)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === fixture.target)
    #expect(fixture.source.selectedRowIndexes == sourceSelection)
    #expect(fixture.target.selectedRowIndexes == targetSelection)
  }

  @Test("カラム上のクリックは別のカラムに選択があってもポインタ下を優先する")
  func focusesPointedColumn() {
    let fixture = Fixture()
    let second = fixture.addSecondColumn()
    let selection = IndexSet(integer: 1)
    fixture.target.selectRowIndexes(selection, byExtendingSelection: false)

    fixture.click(at: NSPoint(x: 350, y: 100))

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === second)
    #expect(fixture.target.selectedRowIndexes == selection)
    #expect(second.selectedRowIndexes.isEmpty)
  }

  @Test("パンくずでは選択のある可視カラムを手前の未選択カラムより優先する")
  func breadcrumbFocusPrefersSelectedColumn() {
    let fixture = Fixture()
    let second = fixture.addSecondColumn()
    let selection = IndexSet(integer: 1)
    second.selectRowIndexes(selection, byExtendingSelection: false)

    fixture.click(at: fixture.breadcrumbPoint)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === second)
    #expect(fixture.target.selectedRowIndexes.isEmpty)
    #expect(second.selectedRowIndexes == selection)
  }

  @Test(
    "パンくずをクリックするとビューの追加順にかかわらず右端の選択済みカラムにフォーカスする",
    arguments: [false, true])
  func breadcrumbFocusPrefersRightmostSelectedColumn(addRightmostFirst: Bool) throws {
    let fixture = Fixture()
    let columns = fixture.addThreeColumns(addRightmostFirst: addRightmostFirst)
    let selection = IndexSet(integer: 1)
    for column in columns {
      try #require(!column.visibleRect.isEmpty)
      column.selectRowIndexes(selection, byExtendingSelection: false)
      try #require(column.selectedRowIndexes == selection)
    }
    try #require(fixture.hitView(at: fixture.breadcrumbPoint) === fixture.breadcrumb)

    fixture.click(at: fixture.breadcrumbPoint)

    #expect(fixture.activations == 1)
    let focusedColumnIndex = columns.firstIndex { $0 === fixture.window.firstResponder }
    #expect(focusedColumnIndex == 2, "firstResponder の位置は左端が0、中央が1、右端が2")
    for column in columns {
      #expect(column.selectedRowIndexes == selection)
    }
  }

  @Test(
    "パンくずをクリックすると未選択の右端カラムを飛ばして選択済みの中央にフォーカスする",
    arguments: [false, true])
  func breadcrumbFocusSkipsUnselectedRightmostColumn(addRightmostFirst: Bool) throws {
    let fixture = Fixture()
    let columns = fixture.addThreeColumns(addRightmostFirst: addRightmostFirst)
    let left = columns[0]
    let middle = columns[1]
    let right = columns[2]
    let selection = IndexSet(integer: 1)
    for column in columns {
      try #require(!column.visibleRect.isEmpty)
    }
    for column in [left, middle] {
      column.selectRowIndexes(selection, byExtendingSelection: false)
      try #require(column.selectedRowIndexes == selection)
    }
    try #require(right.selectedRowIndexes.isEmpty)
    try #require(fixture.hitView(at: fixture.breadcrumbPoint) === fixture.breadcrumb)

    fixture.click(at: fixture.breadcrumbPoint)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === middle)
    #expect(left.selectedRowIndexes == selection)
    #expect(middle.selectedRowIndexes == selection)
    #expect(right.selectedRowIndexes.isEmpty)
  }

  @Test("パンくずでは選択のある可視カラムがなければ最初の可視カラムにフォーカスする")
  func breadcrumbFocusFallsBackToFirstVisibleColumn() {
    let fixture = Fixture()
    let second = fixture.addSecondColumn()
    second.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
    second.enclosingScrollView?.isHidden = true

    fixture.click(at: fixture.breadcrumbPoint)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === fixture.target)
  }

  @Test("アイコン表示では監視ビューにフォーカスし共通キー操作を使える")
  func iconFocusKeepsListCommandsAvailable() {
    let fixture = Fixture(usesNativeList: false)

    fixture.click(at: fixture.breadcrumbPoint)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === fixture.monitor)
    #expect(KeyboardCommandRouter.handlesListCommands(for: fixture.window.firstResponder))
  }

  @Test("非アクティブなペインへのクリックはテキスト編集中でも切り替える")
  func clickActivatesWhileEditingTextInOtherPane() throws {
    let fixture = Fixture()
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    fixture.window.contentView?.addSubview(editor)
    try #require(fixture.window.makeFirstResponder(editor))
    try #require(fixture.window.firstResponder === editor)

    fixture.click(at: fixture.breadcrumbPoint)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === fixture.target)
  }

  @Test("キーウインドウでない窓のペインもクリックで切り替える")
  func clickActivatesInNonKeyWindow() {
    let fixture = Fixture()
    fixture.window.isKeyForTesting = false

    fixture.click(at: fixture.breadcrumbPoint)

    #expect(fixture.activations == 1)
    #expect(fixture.window.firstResponder === fixture.target)
  }

  @Test("単一ペインや既に操作対象のペインはクリックで再処理しない")
  func disabledPanePreservesActivationAndFocus() {
    let fixture = Fixture()
    fixture.monitor.isEnabled = { false }

    fixture.click(at: fixture.breadcrumbPoint)

    fixture.expectUnchanged()
  }

  @Test("同じ窓でもペインの外をクリックした場合は切り替えない")
  func clickOutsidePanePreservesActivationAndFocus() {
    let fixture = Fixture()

    fixture.click(at: NSPoint(x: 50, y: 100))

    fixture.expectUnchanged()
  }

  @Test("別の窓や所属窓のないイベントではペインを切り替えない")
  func clicksFromOtherWindowsPreserveActivationAndFocus() {
    let fixture = Fixture()
    let other = ClickTestWindow()

    fixture.monitor.processMouseDown(
      at: fixture.breadcrumbPoint, eventWindow: other, isRightClick: false, isMenuTracking: false)
    fixture.expectUnchanged()
    fixture.monitor.processMouseDown(
      at: fixture.breadcrumbPoint, eventWindow: nil, isRightClick: false, isMenuTracking: false)
    fixture.expectUnchanged()
  }

  @Test("非表示のペインは範囲内のクリックでも切り替えない")
  func hiddenPanePreservesActivationAndFocus() {
    let fixture = Fixture()
    fixture.monitor.isHidden = true

    fixture.click(at: fixture.breadcrumbPoint)

    fixture.expectUnchanged()
  }

  @Test("所属窓にシートが付いている間はペインを切り替えない")
  func attachedSheetPreservesActivationAndFocus() {
    let fixture = Fixture()
    fixture.window.sheetForTesting = ClickTestWindow()

    fixture.click(at: fixture.breadcrumbPoint)

    fixture.expectUnchanged()
  }

  @Test("別の窓がアプリのモーダルセッション中ならペインを切り替えない")
  func modalWindowPreservesActivationAndFocus() throws {
    let fixture = Fixture()
    let modal = ClickTestWindow()
    let session = NSApp.beginModalSession(for: modal)
    defer { NSApp.endModalSession(session) }
    try #require(NSApp.modalWindow === modal)

    fixture.click(at: fixture.breadcrumbPoint)

    fixture.expectUnchanged()
  }

  @Test("メニュー追跡中はペインを切り替えない")
  func menuTrackingPreservesActivationAndFocus() {
    let fixture = Fixture()

    fixture.click(at: fixture.breadcrumbPoint, isMenuTracking: true)

    fixture.expectUnchanged()
  }

  @Test("フォーカス移動が拒否された場合はペインを切り替えない")
  func rejectedFocusPreservesActivationAndFocus() {
    let fixture = Fixture()
    fixture.window.rejectFocusForTesting = true

    fixture.click(at: fixture.breadcrumbPoint)

    fixture.expectUnchanged()
  }

  @Test("切替条件は既定で許可し、無効・シート・メニューが個別に阻止する")
  func activationStateRequiresAllConditions() {
    for isEnabled in [false, true] {
      for hasAttachedSheet in [false, true] {
        for isMenuTracking in [false, true] {
          var state = PaneClickActivationState()
          state.isEnabled = isEnabled
          state.hasAttachedSheet = hasAttachedSheet
          state.isMenuTracking = isMenuTracking
          #expect(state.permitsActivation == (isEnabled && !hasAttachedSheet && !isMenuTracking))
        }
      }
    }
    #expect(PaneClickActivationState().permitsActivation)
  }

  @Test("窓から外れた監視ビューは監視を終了し、元の窓のクリックに反応しない")
  func removesMonitorWhenDetached() throws {
    let fixture = Fixture()
    try #require(fixture.monitor.isMonitoringEvents)
    fixture.monitor.removeFromSuperview()
    #expect(!fixture.monitor.isMonitoringEvents)
    try #require(fixture.hitView(at: fixture.breadcrumbPoint) === fixture.breadcrumb)

    NSApp.sendEvent(
      try mouseEvent(.leftMouseDown, in: fixture.window, at: fixture.breadcrumbPoint))

    fixture.expectUnchanged()
  }

  @Test("監視ビューはヒットせず、明示的にフォーカスでき、Tabの巡回先には入らない")
  func monitorIsTransparentToHitTestingAndTabTraversal() {
    let fixture = Fixture()
    #expect(fixture.monitor.frame.contains(fixture.breadcrumbPoint))
    #expect(fixture.monitor.hitTest(fixture.breadcrumbPoint) == nil)
    #expect(fixture.monitor.acceptsFirstResponder)
    #expect(!fixture.monitor.canBecomeKeyView)
  }

  @Test("監視の開始や条件の変更だけではペインの切替もフォーカス移動も起こらない")
  func changingConfigurationDoesNotActivate() {
    let fixture = Fixture()
    fixture.monitor.stopEventMonitor()
    #expect(!fixture.monitor.isMonitoringEvents)
    fixture.monitor.isEnabled = { false }
    fixture.monitor.isEnabled = { true }
    fixture.monitor.startEventMonitorIfNeeded()
    #expect(fixture.monitor.isMonitoringEvents)
    fixture.monitor.startEventMonitorIfNeeded()

    fixture.expectUnchanged()
  }
}

@MainActor
private func mouseEvent(_ type: NSEvent.EventType, in window: NSWindow, at location: NSPoint)
  throws -> NSEvent
{
  let event = try #require(
    NSEvent.mouseEvent(
      with: type, location: location, modifierFlags: [], timestamp: 0,
      windowNumber: window.windowNumber, context: nil, eventNumber: 0,
      clickCount: type == .mouseMoved ? 0 : 1, pressure: type == .mouseMoved ? 0 : 1))
  try #require(event.window === window)
  return event
}

@MainActor
private func descendantMonitor(in view: NSView) -> PaneClickActivationMonitorView? {
  if let monitor = view as? PaneClickActivationMonitorView { return monitor }
  for subview in view.subviews {
    if let monitor = descendantMonitor(in: subview) { return monitor }
  }
  return nil
}

private struct HostedView: NSViewRepresentable {
  let view: NSView

  func makeNSView(context: Context) -> NSView { view }
  func updateNSView(_ view: NSView, context: Context) {}
}

@MainActor
private final class ClickTestWindow: NSWindow {
  var isKeyForTesting = true
  var rejectFocusForTesting = false
  var sheetForTesting: NSWindow?
  private(set) var deliveredMouseDown: NSEvent?
  override var isKeyWindow: Bool { isKeyForTesting }
  override var attachedSheet: NSWindow? { sheetForTesting }

  init() {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
      styleMask: [], backing: .buffered, defer: false)
    isReleasedWhenClosed = false
  }

  override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
    !rejectFocusForTesting && super.makeFirstResponder(responder)
  }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .leftMouseDown || event.type == .rightMouseDown {
      deliveredMouseDown = event
    }
    super.sendEvent(event)
  }
}

@MainActor
private final class ClickTableDataSource: NSObject, NSTableViewDataSource {
  func numberOfRows(in tableView: NSTableView) -> Int { 3 }
}

@MainActor
private final class Fixture {
  static let targetTableFrame = NSRect(x: 0, y: 0, width: 200, height: 150)
  let window = ClickTestWindow()
  let source = NSTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
  let target: NSTableView
  let sourceScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
  let targetScroll = NSScrollView(frame: NSRect(x: 200, y: 0, width: 200, height: 150))
  let breadcrumb = NSView(frame: NSRect(x: 200, y: 150, width: 200, height: 50))
  let monitor: PaneClickActivationMonitorView
  private let dataSource = ClickTableDataSource()
  let tablePoint = NSPoint(x: 350, y: 100)
  let breadcrumbPoint = NSPoint(x: 350, y: 175)
  var activations = 0

  init(
    target: NSTableView = NSTableView(frame: Fixture.targetTableFrame), usesNativeList: Bool = true
  ) {
    self.target = target
    monitor = PaneClickActivationMonitorView(
      usesNativeList: usesNativeList, isEnabled: { true }, activate: {})
    configure(source, in: sourceScroll)
    configure(target, in: targetScroll)
    monitor.frame = targetScroll.frame.union(breadcrumb.frame)
    window.contentView?.addSubview(monitor)
    window.contentView?.addSubview(sourceScroll)
    window.contentView?.addSubview(targetScroll)
    window.contentView?.addSubview(breadcrumb)
    monitor.activate = { [weak self] in self?.activations += 1 }
    #expect(window.makeFirstResponder(source))
    #expect(window.firstResponder === source)
  }

  func addSecondColumn() -> NSTableView {
    targetScroll.frame.size.width = 80
    let scroll = NSScrollView(frame: NSRect(x: 280, y: 0, width: 120, height: 150))
    let table = NSTableView(frame: scroll.bounds)
    configure(table, in: scroll)
    window.contentView?.addSubview(scroll)
    return table
  }

  func addThreeColumns(addRightmostFirst: Bool) -> [NSTableView] {
    targetScroll.frame.size.width = 60
    let middleScroll = NSScrollView(frame: NSRect(x: 260, y: 0, width: 70, height: 150))
    let rightScroll = NSScrollView(frame: NSRect(x: 330, y: 0, width: 70, height: 150))
    let middle = NSTableView(frame: middleScroll.bounds)
    let right = NSTableView(frame: rightScroll.bounds)
    configure(middle, in: middleScroll)
    configure(right, in: rightScroll)

    targetScroll.removeFromSuperview()
    let insertionOrder =
      addRightmostFirst
      ? [rightScroll, targetScroll, middleScroll] : [targetScroll, middleScroll, rightScroll]
    for scroll in insertionOrder {
      window.contentView?.addSubview(scroll)
    }
    return [target, middle, right]
  }

  func hitView(at location: NSPoint) -> NSView? {
    guard let content = window.contentView else { return nil }
    let point = content.superview?.convert(location, from: nil) ?? location
    return content.hitTest(point)
  }

  func click(at location: NSPoint, isRightClick: Bool = false, isMenuTracking: Bool = false) {
    monitor.processMouseDown(
      at: location, eventWindow: window, isRightClick: isRightClick, isMenuTracking: isMenuTracking)
  }

  func expectUnchanged() {
    #expect(activations == 0)
    #expect(window.firstResponder === source)
  }

  private func configure(_ table: NSTableView, in scroll: NSScrollView) {
    table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name")))
    table.headerView = nil
    table.dataSource = dataSource
    table.reloadData()
    scroll.documentView = table
  }
}
