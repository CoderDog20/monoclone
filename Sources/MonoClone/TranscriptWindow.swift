/// Split only the requested page. A restored transcript may have no user row.
struct TranscriptWindow {
    let history: Range<Int>
    let turn: Range<Int>

    init(count: Int, limit: Int, isUser: (Int) -> Bool) {
        let start = max(0, count - limit)
        let cut = (start..<count).last(where: isUser) ?? start
        history = start..<cut
        turn = cut..<count
    }
}
