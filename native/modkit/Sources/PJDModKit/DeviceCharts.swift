import Foundation

let relaxedDSC = "relaxed-dsc"
let sourceMovie = "source-movie"

let gameplay: Set<Int> = [0, 1, 6, 24, 25, 26, 28, 32, 58, 65, 73, 83]
let relaxedNotices: Set<String> = Set([26, 28, 73, 83].map { "opcode \($0) outside supported movie subset" } + [
    "TARGET without initial flying time or after PV_END", "non-default PV_BRANCH_MODE", geometryNotice,
    "TARGET_FLYING_TIME outside observed range",
])

/// movie: the movie plays. Same bytes as strip in ref/intake.py.
package func backgroundChart(_ chart: Data, movie: Bool) throws -> Data {
    let commands = try chartCommands(chart)
    let time = commands.firstIndex { $0.op == 1 }, play = Data.words([67, 1])
    let own = movie ? commands.firstIndex { $0.words == play } : nil
    let start = own ?? commands.firstIndex { $0.op == 25 }
    var out = try Data(chart.part(0, 4))
    for (i, command) in commands.enumerated() {
        if gameplay.contains(command.op) { out.append(command.words) }
        if i == time { out.append(.words([14, 1, 4, 0, 0])) }
        if i == start { out.append(.words([67, 1, 68, 1])) }
    }
    return out
}

/// words is the command as stored, opcode included.
func chartCommands(_ chart: Data) throws -> [(op: Int, words: Data)] {
    var commands = [(op: Int, words: Data)](), offset = 4
    while commands.last?.op != 0 {
        let op = try chart.word(offset)
        try require(argumentCounts.indices.contains(op), "+0x\(String(offset, radix: 16)): unknown opcode \(op)")
        let size = 4 + 4 * argumentCounts[op]
        commands.append((op, try chart.part(offset, size)))
        offset += size
    }
    try require(offset == chart.count, "+0x\(String(offset, radix: 16)): data after END")
    return commands
}

func withoutRewinds(_ chart: Data) throws -> Data {
    let commands = try chartCommands(chart)
    var out = try Data(chart.part(0, 4)), previous: Int?
    for (i, command) in commands.enumerated() {
        if command.op == 1 {
            let time = try Int(Int32(truncatingIfNeeded: command.words.word(4)))
            if let previous, time < previous, commands[i + 1].op == 1 { continue }
            previous = time
        }
        out.append(command.words)
    }
    return out
}

func renumbered(_ chart: Data, _ numbers: [Int: Int], blank: Set<Int> = []) throws -> Data {
    if numbers.isEmpty && blank.isEmpty { return chart }
    var out = chart
    for command in try chartCommands(chart) where command.op == 24 {
        let number = try Int(Int32(truncatingIfNeeded: command.words.word(4)))
        if let target = blank.contains(number) ? 0xffffffff : numbers[number] {
            out.put(command.words.startIndex + 4, [target])
        }
    }
    return out
}
