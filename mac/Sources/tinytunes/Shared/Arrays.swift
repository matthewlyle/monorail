extension Array {
    /// The first index where `before` stops being true, for a list that's in order.
    func partitioned(_ before: (Element) -> Bool) -> Int {
        var a = 0, b = count
        while a < b { let m = (a + b) / 2; if before(self[m]) { a = m + 1 } else { b = m } }
        return a
    }
}

extension Array where Element: Equatable {
    /// The longest run both have, in order, so nothing in it crosses. From a place in `new` to one here.
    func shared(with new: [Element]) -> [Int: Int] {
        var d = Array<[Int]>(repeating: .init(repeating: 0, count: new.count + 1), count: count + 1), out: [Int: Int] = [:], i = 0, j = 0
        for i in indices.reversed() { for j in new.indices.reversed() { d[i][j] = self[i] == new[j] ? d[i + 1][j + 1] + 1 : Swift.max(d[i + 1][j], d[i][j + 1]) } }
        while i < count, j < new.count {
            if self[i] == new[j] { out[j] = i; i += 1; j += 1 } else if d[i + 1][j] >= d[i][j + 1] { i += 1 } else { j += 1 }
        }
        return out
    }
}
