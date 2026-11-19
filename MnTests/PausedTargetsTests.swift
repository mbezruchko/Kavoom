import Foundation
import Testing
@testable import Mn

/// Mn's fail-safe for targets WebKit started paused for Chrome DevTools: none may stay paused and hang a tab.
struct PausedTargetsTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func created(_ id: String, paused: Bool = true) -> String {
        #"{"method":"Target.targetCreated","params":{"targetInfo":{"targetId":"\#(id)","type":"page","isProvisional":true,"isPaused":\#(paused)}}}"#
    }

    private func methods(_ commands: [String]) -> [String] {
        commands.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }.compactMap { message in
            let params = message["params"] as? [String: Any]
            return "\(message["method"] ?? "") \(params?["targetId"] ?? params?["pauseOnStart"] ?? "")"
        }
    }

    @Test func aTargetTheTranslatorResumesIsNoLongerPaused() {
        var targets = PausedTargets()
        let noted = targets.fromBackend([created("page-2")], at: start)
        #expect(noted)
        targets.toBackend([#"{"id":12,"method":"Target.resume","params":{"targetId":"page-2"}}"#])
        #expect(targets.paused.isEmpty)
    }

    @Test func aTargetStillPausedAfterTheTimeoutIsResumedByMn() {
        var targets = PausedTargets()
        targets.fromBackend([created("page-2"), created("page-3", paused: false)], at: start)
        #expect(targets.overdue(at: start.addingTimeInterval(1)).isEmpty)
        let overdue = targets.overdue(at: start.addingTimeInterval(PausedTargets.timeout))
        #expect(overdue == ["page-2"])
        let commands = targets.resume(overdue)
        #expect(methods(commands) == ["Target.resume page-2"])
        #expect(targets.paused.isEmpty)
    }

    @Test func aCommittedOrDestroyedTargetIsDoneWith() {
        var targets = PausedTargets()
        targets.fromBackend([created("page-2"), created("worker-4")], at: start)
        targets.fromBackend([#"{"method":"Target.didCommitProvisionalTarget","params":{"oldTargetId":"page-1","newTargetId":"page-2"}}"#,
                             #"{"method":"Target.targetDestroyed","params":{"targetId":"worker-4"}}"#], at: start)
        #expect(targets.paused.isEmpty)
    }

    @Test func theTranslatorsResumesSayHowLongTheyTook() {
        var targets = PausedTargets()
        targets.fromBackend([created("page-2"), created("page-3")], at: start)
        let onTime = targets.toBackend([#"{"id":12,"method":"Target.resume","params":{"targetId":"page-2"}}"#], at: start.addingTimeInterval(0.02))
        #expect(onTime.map(\.target) == ["page-2"] && onTime.allSatisfy { !$0.late && abs($0.after - 0.02) < 0.001 })
        _ = targets.resume(["page-3"])
        let late = targets.toBackend([#"{"id":14,"method":"Target.resume","params":{"targetId":"page-3"}}"#], at: start.addingTimeInterval(4))
        #expect(late == [PausedTargets.Resume(target: "page-3", after: 4, late: true)])
    }

    @Test func resumingAllAlsoTurnsPausingOff() {
        var targets = PausedTargets()
        targets.fromBackend([created("page-2"), created("page-3")], at: start)
        let commands = targets.resumeAll()
        #expect(methods(commands) == ["Target.resume page-2", "Target.resume page-3", "Target.setPauseOnStart 0"])
        #expect(targets.paused.isEmpty)
    }

    @Test func itsCommandIdsStayClearOfTheTranslators() {
        var targets = PausedTargets()
        targets.fromBackend([created("page-2")], at: start)
        let command = targets.resume(["page-2"]).first ?? ""
        let id = ((try? JSONSerialization.jsonObject(with: Data(command.utf8))) as? [String: Any])?["id"] as? Int ?? 0
        #expect(id > 1_000_000_000)
    }

    @Test func otherMessagesAreLeftAlone() {
        var targets = PausedTargets()
        let noted = targets.fromBackend([#"{"method":"Target.dispatchMessageFromTarget","params":{"targetId":"page-1","message":"{}"}}"#, "not json"], at: start)
        #expect(!noted)
        #expect(targets.paused.isEmpty)
    }
}
