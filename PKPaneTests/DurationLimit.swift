import Foundation
import Testing

/// 実測時間をテスト結果へ添付し、上限を超えたら失敗させる。
/// PKPANE_RECORD_DURATIONS_ONLYが1の環境(速さが一定でない共有ランナー)では記録だけを行う。
func expectDuration(
  _ duration: Duration,
  under limit: Duration,
  _ label: String,
  sourceLocation: SourceLocation = #_sourceLocation
) {
  let recordsOnly =
    ProcessInfo.processInfo.environment["PKPANE_RECORD_DURATIONS_ONLY"] == "1"
  let measured = "実測 \(duration / .milliseconds(1))ms、上限 \(limit / .milliseconds(1))ms"
  Attachment.record(
    "\(label): \(measured)、\(recordsOnly ? "記録だけ" : "合否を判定")\n",
    named: "duration.txt",
    sourceLocation: sourceLocation)
  guard !recordsOnly else { return }
  #expect(duration < limit, "\(measured)", sourceLocation: sourceLocation)
}
