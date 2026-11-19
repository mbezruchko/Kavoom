import Foundation

/// The page's targets that WebKit started paused and nobody has resumed yet. The translator turns pause-on-start on, so
/// a new target's domains are on before it runs, and resumes each target itself; this is Mn's own fail-safe for when
/// it doesn't (it threw, its page crashed or reloaded, the window closed): a paused target must never hang a tab.
/// It reads the messages going each way between the backend and the translator, and nothing else.
struct PausedTargets {
    /// How long a new target may stay paused before Mn resumes it itself. The translator resumes in well under this.
    static let timeout: TimeInterval = 1.5

    private(set) var paused: [String: Date] = [:]
    /// Targets Mn resumed itself, by when they were created: the translator's own resume, if it comes, comes late.
    private var resumedByMn: [String: Date] = [:]
    private var nextID = 1_000_000_000

    /// A resume the translator sent: how long after the target was created, and whether Mn had already resumed it.
    struct Resume: Equatable {
        let target: String
        let after: TimeInterval
        let late: Bool
    }

    /// Messages from the backend: a target created paused is noted; one that committed or went away is done with.
    /// Answers whether one was newly noted.
    @discardableResult
    mutating func fromBackend(_ messages: [String], at now: Date = Date()) -> Bool {
        var noted = false
        for text in messages where text.hasPrefix(#"{"method":"Target."#) {
            guard let message = Self.object(text), let method = message["method"] as? String,
                  let params = message["params"] as? [String: Any] else { continue }
            switch method {
            case "Target.targetCreated":
                if let info = params["targetInfo"] as? [String: Any], info["isPaused"] as? Bool == true, let id = info["targetId"] as? String {
                    paused[id] = now
                    noted = true
                }
            case "Target.didCommitProvisionalTarget":
                if let id = params["newTargetId"] as? String { paused[id] = nil }
            case "Target.targetDestroyed":
                if let id = params["targetId"] as? String {
                    paused[id] = nil
                    resumedByMn[id] = nil
                }
            default: break
            }
        }
        return noted
    }

    /// Messages to the backend: a target the translator resumed is done with. Answers the resumes it saw.
    @discardableResult
    mutating func toBackend(_ messages: [String], at now: Date = Date()) -> [Resume] {
        var resumes: [Resume] = []
        for text in messages where text.contains(#""Target.resume""#) {
            guard let message = Self.object(text), message["method"] as? String == "Target.resume",
                  let id = (message["params"] as? [String: Any])?["targetId"] as? String else { continue }
            if let created = paused.removeValue(forKey: id) {
                resumes.append(Resume(target: id, after: now.timeIntervalSince(created), late: false))
            } else if let created = resumedByMn.removeValue(forKey: id) {
                resumes.append(Resume(target: id, after: now.timeIntervalSince(created), late: true))
            }
        }
        return resumes
    }

    /// Targets paused for longer than `timeout`.
    func overdue(at now: Date = Date()) -> [String] {
        paused.filter { now.timeIntervalSince($0.value) >= Self.timeout }.map(\.key).sorted()
    }

    /// The commands that resume these targets, which are then no longer noted. Their ids are far above the
    /// translator's, so their answers are ones it doesn't know and leaves alone.
    mutating func resume(_ targets: [String]) -> [String] {
        targets.compactMap { target in
            if let created = paused.removeValue(forKey: target) { resumedByMn[target] = created }
            return command("Target.resume", ["targetId": target])
        }
    }

    /// Every paused target resumed, and no more pausing until the translator turns it on again.
    mutating func resumeAll() -> [String] {
        resume(paused.keys.sorted()) + [command("Target.setPauseOnStart", ["pauseOnStart": false])].compactMap { $0 }
    }

    private mutating func command(_ method: String, _ params: [String: Any]) -> String? {
        nextID += 1
        let message: [String: Any] = ["id": nextID, "method": method, "params": params]
        return (try? JSONSerialization.data(withJSONObject: message, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }
}
