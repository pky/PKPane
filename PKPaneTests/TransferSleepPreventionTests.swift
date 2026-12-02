import Foundation
import Synchronization
import Testing

@testable import PKPane

struct TransferSleepPreventionTests {
  @Test(
    "最後の実行中ジョブが終了するとスリープ抑止を返す",
    arguments: [TransferJob.State.completed, .failed, .cancelled, .paused])
  func releasesWhenLastTransferStops(_ finalState: TransferJob.State) async {
    let preventer = RecordingSleepPreventer()
    let queue = TransferQueue(store: InMemoryTransferJobStore(), sleepPreventer: preventer)
    let job = makeJob()
    let gate = ExecutionGate()
    defer { gate.finish() }

    _ = await queue.enqueue(job, execution: gate.execution(failing: finalState == .failed))
    guard await gate.waitForStart() else { return }
    #expect(await state(of: job, in: queue) == .running)
    #expect(preventer.calls == [true])

    switch finalState {
    case .cancelled:
      await queue.cancel(job.id)
    case .paused:
      await queue.pause(job.id)
    default:
      gate.finish()
    }

    await waitUntil("最後のジョブが終了しなかった") {
      await state(of: job, in: queue) == finalState
    }
    #expect(preventer.calls == [true, false])
  }

  @Test("同時実行中の最後の1件が終わるまでスリープ抑止を維持する")
  func keepsPreventionUntilBothConcurrentTransfersFinish() async {
    let preventer = RecordingSleepPreventer()
    let queue = TransferQueue(
      store: InMemoryTransferJobStore(), maximumConcurrentTransfers: 2, sleepPreventer: preventer)
    let first = makeJob()
    let second = makeJob()
    let firstGate = ExecutionGate()
    let secondGate = ExecutionGate()
    defer {
      firstGate.finish()
      secondGate.finish()
    }

    _ = await queue.enqueue(first, execution: firstGate.execution())
    _ = await queue.enqueue(second, execution: secondGate.execution())
    guard await firstGate.waitForStart(), await secondGate.waitForStart() else { return }
    #expect(preventer.calls == [true])

    firstGate.finish()
    guard
      await waitUntil(
        "最初のジョブが完了しなかった",
        condition: {
          await state(of: first, in: queue) == .completed
        })
    else { return }
    #expect(await state(of: second, in: queue) == .running)
    #expect(preventer.calls == [true])

    secondGate.finish()
    await waitUntil("2件目のジョブが完了しなかった") {
      await state(of: second, in: queue) == .completed
    }
    #expect(preventer.calls == [true, false])
  }

  @Test("自動再試行のバックオフ中もスリープ抑止を維持し、キャンセルで返す")
  func keepsPreventionDuringAutomaticRetryBackoff() async throws {
    let preventer = RecordingSleepPreventer()
    let queue = TransferQueue(store: InMemoryTransferJobStore(), sleepPreventer: preventer)
    let job = makeJob(itemCount: 2)
    let failedItems = [try #require(job.items.last)]
    let retryStarted = Mutex(false)
    let retry: TransferQueue.Execution = { _, _ in retryStarted.withLock { $0 = true } }
    let planRetry: TransferQueue.AutoRetryPlanner = { _ in (.seconds(10), retry) }

    _ = await queue.enqueue(
      job,
      execution: { _, _ in
        throw TransferJobPartialFailure(
          failedItems: failedItems, underlyingErrorDescription: "転送失敗")
      },
      autoRetryPlanner: planRetry)

    // 失敗項目だけが残った.runningを観測し、初回実行とバックオフ待ちを区別する。
    let reachedBackoff = await waitUntil("自動再試行のバックオフに入らなかった") {
      let current = await queue.allJobs().first { $0.id == job.id }
      return current?.items == failedItems && current?.state == .running
    }
    if reachedBackoff {
      #expect(preventer.calls == [true])
    }
    await queue.cancel(job.id)
    await waitUntil("バックオフ中のジョブをキャンセルできなかった") {
      await state(of: job, in: queue) == .cancelled
    }
    #expect(!retryStarted.withLock { $0 })
    #expect(preventer.calls == [true, false])
  }

  @Test("一時停止した転送を再開すると再びスリープを抑止する")
  func reacquiresPreventionWhenPausedTransferResumes() async {
    let preventer = RecordingSleepPreventer()
    let queue = TransferQueue(store: InMemoryTransferJobStore(), sleepPreventer: preventer)
    let job = makeJob()
    let firstGate = ExecutionGate()
    let resumedGate = ExecutionGate()
    defer {
      firstGate.finish()
      resumedGate.finish()
    }

    _ = await queue.enqueue(job, execution: firstGate.execution())
    guard await firstGate.waitForStart() else { return }
    #expect(preventer.calls == [true])

    await queue.pause(job.id)
    guard
      await waitUntil(
        "ジョブを一時停止できなかった",
        condition: {
          await state(of: job, in: queue) == .paused
        })
    else { return }
    #expect(preventer.calls == [true, false])

    let resumed = await queue.resume(job.id, execution: resumedGate.execution())
    #expect(resumed)
    guard resumed, await resumedGate.waitForStart() else { return }
    #expect(await state(of: job, in: queue) == .running)
    #expect(preventer.calls == [true, false, true])

    resumedGate.finish()
    await waitUntil("再開したジョブが完了しなかった") {
      await state(of: job, in: queue) == .completed
    }
    #expect(preventer.calls == [true, false, true, false])
  }

  @Test("待機中・中断済み・一時停止中のジョブを復元してもスリープを抑止しない")
  func doesNotAcquirePreventionForRestoredInactiveJobs() async throws {
    let store = InMemoryTransferJobStore()
    let storedStates: [TransferJob.State] = [.queued, .interrupted, .paused]
    let jobs = storedStates.map { state in
      var job = makeJob()
      job.state = state
      return job
    }
    try store.save(jobs)
    let preventer = RecordingSleepPreventer()
    let queue = TransferQueue(store: store, sleepPreventer: preventer)

    let restored: [TransferJob] = await queue.allJobs()
    let restoredStates = Dictionary(uniqueKeysWithValues: restored.map { ($0.id, $0.state) })
    #expect(restoredStates == Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0.state) }))
    #expect(!preventer.calls.contains(true))
  }

  @Test("同じ抑止状態を指定してもアクティビティの取得と解放は各1回")
  func beginsAndEndsActivityOnlyOnce() {
    let activity = ActivityRecorder()
    do {
      let preventer = ProcessInfoTransferSleepPreventer(begin: activity.begin, end: activity.end)
      preventer.setActive(true)
      preventer.setActive(true)
      #expect(activity.snapshot.begun.count == 1)
      #expect(activity.snapshot.ended.isEmpty)

      preventer.setActive(false)
      preventer.setActive(false)
      let released = activity.snapshot
      #expect(released.ended.count == 1)
      #expect(released.ended == released.begun)
      withExtendedLifetime(preventer) {}
    }
    #expect(activity.snapshot.ended.count == 1)
  }

  @Test("抑止中のインスタンスを破棄するとアクティビティを1回解放する")
  func endsHeldActivityOnDeinit() {
    let activity = ActivityRecorder()
    do {
      let preventer = ProcessInfoTransferSleepPreventer(begin: activity.begin, end: activity.end)
      preventer.setActive(true)
      #expect(activity.snapshot.begun.count == 1)
      #expect(activity.snapshot.ended.isEmpty)
      withExtendedLifetime(preventer) {}
    }
    let released = activity.snapshot
    #expect(released.ended.count == 1)
    #expect(released.ended == released.begun)
  }

  private func makeJob(itemCount: Int = 1) -> TransferJob {
    let source = FileProviderID(rawValue: "source")
    let destination = FileProviderID(rawValue: "destination")
    let items = (0..<itemCount).map { index in
      let url = URL(fileURLWithPath: "/source/file-\(index).txt")
      return FileItem(url: url, providerID: source, isDirectory: false, size: 4)
    }
    return TransferJob(
      kind: .copy, items: items, sourceProviderID: source, destinationProviderID: destination,
      destination: FileLocation(remotePath: ".", providerID: destination))
  }

  private func state(of job: TransferJob, in queue: TransferQueue) async -> TransferJob.State? {
    await queue.allJobs().first { $0.id == job.id }?.state
  }

  private final class RecordingSleepPreventer: TransferSleepPreventing {
    private let recorded = Mutex<[Bool]>([])

    var calls: [Bool] { recorded.withLock { $0 } }

    func setActive(_ active: Bool) {
      recorded.withLock { $0.append(active) }
    }
  }

  private final class ExecutionGate: Sendable {
    private let gate = AsyncStream<Void>.makeStream()
    private let started = Mutex(false)

    func execution(failing: Bool = false) -> TransferQueue.Execution {
      { _, _ in
        self.started.withLock { $0 = true }
        for await _ in self.gate.stream {}
        try Task.checkCancellation()
        if failing {
          throw CocoaError(.fileWriteUnknown)
        }
      }
    }

    func waitForStart() async -> Bool {
      await waitUntil("ジョブの実行が始まらなかった") {
        started.withLock { $0 }
      }
    }

    func finish() {
      gate.continuation.finish()
    }
  }

  private final class ActivityRecorder: Sendable {
    struct Events {
      var begun: [ObjectIdentifier] = []
      var ended: [ObjectIdentifier] = []
    }

    private let events = Mutex(Events())

    var snapshot: Events { events.withLock { $0 } }

    func begin(_ reason: String) -> any NSObjectProtocol {
      let activity = NSObject()
      events.withLock { $0.begun.append(ObjectIdentifier(activity)) }
      return activity
    }

    func end(_ activity: any NSObjectProtocol) {
      events.withLock { $0.ended.append(ObjectIdentifier(activity)) }
    }
  }
}
