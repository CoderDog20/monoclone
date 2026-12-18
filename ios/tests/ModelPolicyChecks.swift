import Foundation

@main struct ModelPolicyChecks {
    static func main() throws {
        var history = ChatHistory()
        for id in ["a", "deleted", "b", "b"] { history.visit(id) }
        let previousChat = history.target(-1) { $0 != "deleted" }!
        precondition(history.move(to: previousChat) == "a")
        precondition(history.target(1) { $0 != "deleted" } == 2)
        history.visit("branch")
        precondition(history.target(1) { _ in true } == nil)
        for n in 0..<120 { history.visit(String(n)) }
        precondition(history.target(-1) { $0 == "0" } == nil)
        let decoder = JSONDecoder()
        for source in [#"{"subscription":"shared"}"#, #"{"cloud":"shared"}"#] {
            let prompts = try decoder.decode(Prompts.self, from: Data(source.utf8))
            precondition(prompts.subscription == "shared" && prompts.cloud == "shared")
            precondition(prompts.local.isEmpty)
        }
        let full = try decoder.decode(Prompts.self, from: Data(#"{"subscription":"shared","cloud":"stale","local":"local"}"#.utf8))
        precondition(full.cloud == "shared" && full.local == "local")
        for (seconds, expected) in [(0.0,"0s"),(59.0,"59s"),(60.0,"1m 0s"),(301.0,"5m 1s")] { precondition(ElapsedTime.text(seconds) == expected) }
        // Projects are lead chats
        let json = #"{"id":"p1","name":"Project 1","instructions":"","folder":"/tmp/x","leadChat":"abc","created":5,"updated":6,"future":{"a":[1,true,null]}}"#
        var p = try decoder.decode(Project.self, from: Data(json.utf8))
        precondition(p.leadChat == "abc" && p.folder == "/tmp/x" && p.deleted == nil)
        let back = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as! [String: Any]
        precondition(back["future"] != nil && back["leadChat"] as? String == "abc" && back["deleted"] == nil)
        p.deleted = true
        let old = try decoder.decode(Project.self, from: Data(#"{"id":"o","name":"Old"}"#.utf8))
        precondition(old.leadChat == nil && ProjectRules.live([old, p]).isEmpty)
        var q = Project(name: "Project 2", leadChat: "lead2"); q.id = "p2"
        precondition(ProjectRules.nextName([p, q, old]) == "Project 3")
        precondition(ProjectRules.nextName([]) == "Project 1")
        precondition(ProjectRules.isLead(chatID: "LEAD2", projectId: "p2", in: [p, q]))
        precondition(!ProjectRules.isLead(chatID: "lead2", projectId: nil, in: [q]))
        precondition(!ProjectRules.isLead(chatID: "lead2", projectId: "p2", in: [p]))
        precondition(ProjectRules.leadIDs([p, q, old]) == ["lead2"])
        let session = #"{"id":"s","workers":[{"id":"w1","name":"A","worker":"codex","state":"running","started":1000,"action":"edit","brief":"b","output":""},{"id":"w2"},5]}"#
        let ws = Worker.decodeList(from: Data(session.utf8))
        precondition(ws.count == 2 && ws[0].isActive && ws[0].action == "edit" && !ws[1].state.isEmpty)
        precondition(Worker.decodeList(from: Data(#"{"id":"s"}"#.utf8)).isEmpty && Worker.decodeList(from: Data(#"{"workers":"x"}"#.utf8)).isEmpty)
        precondition(Worker.clock(started: 1000, now: 66000) == "01:05")
        print("Phone prompt decoding and elapsed-time checks passed")
    }
}
