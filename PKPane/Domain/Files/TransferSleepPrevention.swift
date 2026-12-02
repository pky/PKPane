import Foundation
import Synchronization

/// 転送が動いている間だけシステムのアイドルスリープを止める。
/// 同じ状態を繰り返し指定しても、抑止の取得・解放は各1回だけ行う。
protocol TransferSleepPreventing: AnyObject, Sendable {
  func setActive(_ active: Bool)
}

final class ProcessInfoTransferSleepPreventer: TransferSleepPreventing {
  private let activity = Mutex<(any NSObjectProtocol)?>(nil)
  private let begin: @Sendable (String) -> any NSObjectProtocol
  private let end: @Sendable (any NSObjectProtocol) -> Void

  init(
    begin: @escaping @Sendable (_ reason: String) -> any NSObjectProtocol = { reason in
      ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: reason)
    },
    end: @escaping @Sendable (any NSObjectProtocol) -> Void = { activity in
      ProcessInfo.processInfo.endActivity(activity)
    }
  ) {
    self.begin = begin
    self.end = end
  }

  deinit {
    setActive(false)
  }

  func setActive(_ active: Bool) {
    activity.withLock { activity in
      if active {
        guard activity == nil else { return }
        activity = begin("Transferring files")
      } else if let heldActivity = activity {
        end(heldActivity)
        activity = nil
      }
    }
  }
}
