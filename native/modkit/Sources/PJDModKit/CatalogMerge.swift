import Foundation

package func extendPV(_ base: Data, _ additions: [Data]) throws -> Data {
    var pending = [(key: Data, data: Data)]()
    for part in additions {
        var comments = Data()
        for line in part.withoutBOM.lines(keepingEnds: true) {
            comments.append(line)
            if line.isCommentOrBlank { continue }
            pending.append((line.prefix { $0 != 61 }, comments))
            comments = Data()
        }
        if !comments.isEmpty {
            guard !pending.isEmpty else { throw ModKitError("missing PV row before trailing comments") }
            pending[pending.count - 1].data.append(comments)
        }
    }
    pending.sort { $0.key.lexicographicallyPrecedes($1.key) }
    var result = Data(), index = 0
    let eol = base.newLine
    func emit(_ line: Data) {
        if let last = result.last, last != 10, last != 13 { result.append(eol) }
        result.append(line)
    }
    for line in base.lines(keepingEnds: true) {
        if index < pending.count, line.starts(with: "pv_".utf8) {
            let key = line.prefix { $0 != 61 }
            while index < pending.count, pending[index].key.lexicographicallyPrecedes(key) {
                emit(pending[index].data)
                index += 1
            }
        }
        emit(line)
    }
    for item in pending.dropFirst(index) { emit(item.data) }
    return result
}
