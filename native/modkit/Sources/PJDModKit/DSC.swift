import Foundation

private let dsc = try! tables["dsc"]
let argumentCounts = try! dsc["_ARGC"].items.map { try $0.integer }
private let headers = Set(try! dsc["_HEADERS"].items.map { try $0.integer })
private let buttons = Set(try! dsc["_BUTTONS"].items.map { try $0.integer })
private let movieCommands = Set(try! dsc["_MOVIE_COMMANDS"].items.map { try $0.integer })
let geometryNotice = try! dsc["NOTICE"].text
let timePins = Set(try! dsc["PINS"].fields.values)
private let flightNotice = "TARGET_FLYING_TIME outside observed range"
private let movieNotice = "missing or ambiguous movie playback"

package struct DSCReport {
    package let header: Int
    package let declaredFormat: Int?
    package let targets: Int
    package let end: Int
    package let music: Int
    package let movies: [Int]
    package let lyrics: [Int]
    package var counts: [Int: Int]
    package let review: [String]
    package var approved: [String] = []
}

package func inspectDSC(_ data: Data, _ declared: Int? = nil, source: String = "<dsc>",
                        movieOnly: Bool = false, reviewedTime: Set<String> = []) throws -> DSCReport {
    if data.count > 180000 { throw ModKitError("\(source) +0x2bf20: exceeds the JP reader's 180000-byte window") }
    guard data.count >= 8, data.count % 4 == 0 else {
        throw ModKitError("\(source) +0x\(String(data.count, radix: 16)): incomplete DSC word or stream")
    }
    let words = data.withUnsafeBytes { buffer in
        stride(from: 0, to: buffer.count, by: 4).map { i in
            Int(Int32(littleEndian: buffer.loadUnaligned(fromByteOffset: i, as: Int32.self)))
        }
    }
    let header = Int(UInt32(truncatingIfNeeded: words[0]))
    var review = [String](), flagged = Set<String>(), counts = [Int: Int]()
    var lyrics = Set<Int>(), movies = [Int]()
    var tick = 0, music: Int?, end: Int?, i = 0

    func location(_ index: Int) -> String { "\(source) +0x\(String(index * 4, radix: 16))" }
    func flag(_ reason: String) {
        if flagged.insert(reason).inserted { review.append("\(location(i)): \(reason)") }
    }
    func hex(_ n: Int) -> String {
        let digits = String(n.magnitude, radix: 16), prefix = n < 0 ? "-0x" : "0x"
        return prefix + String(repeating: "0", count: max(0, 10 - prefix.count - digits.count)) + digits
    }

    if !headers.contains(header) { flag("unobserved header \(hex(header))") }
    if let declared, declared != header { flag("script_format \(hex(declared)) differs from header \(hex(header))") }
    i = 1
    while i < words.count {
        let op = words[i]
        guard argumentCounts.indices.contains(op) else { throw ModKitError("\(location(i)): unknown opcode \(op)") }
        let after = i + 1 + argumentCounts[op]
        guard after <= words.count else { throw ModKitError("\(location(i)): truncated opcode \(op)") }
        if movieOnly && !movieCommands.contains(op) { flag("opcode \(op) outside supported movie subset") }
        counts[op, default: 0] += 1
        if op == 0 {
            guard after == words.count else { throw ModKitError("\(location(after)): data after END") }
            break
        }
        switch op {
        case 1:
            let next = words[i + 1]
            if next < tick {
                guard !reviewedTime.isEmpty, next >= 0, after < words.count, words[after] == 1,
                      reviewedTime.contains(sha256(data)) else {
                    throw ModKitError("\(location(i)): negative or decreasing TIME")
                }
            }
            tick = next
        case 6:
            let button = words[i+1], x = words[i+2], y = words[i+3], angle = words[i+4]
            let distance = words[i+5], speed = words[i+6], curve = words[i+7]
            if !buttons.contains(button) { flag("unobserved TARGET type \(button)") }
            if !(24000...456000 ~= x && 36000...224000 ~= y && -1090000...1257000 ~= angle
                 && 150000...720000 ~= distance && (0...2500 ~= speed || speed == 220000) && -4...4 ~= curve) {
                flag(geometryNotice)
            }
            if movieOnly && (counts[58] == nil || end != nil) {
                flag("TARGET without initial flying time or after PV_END")
            }
        case 24:
            let lyric = words[i+1], color = words[i+2]
            if lyric > 0 { lyrics.insert(lyric) }
            if lyric < -1 || color & 0xff000000 != 0xff000000 { flag("unobserved LYRIC index or color") }
        case 25: music = tick
        case 32: end = tick
        case 58 where !(330...4000).contains(words[i+1]): flag(flightNotice)
        case 67 where words[i+1] == 1: movies.append(tick)
        default: break
        }
        if movieOnly {
            if op == 4 && (words[i+1] != 0 || words[i+2] != 0) { flag("unexpected MIKU_DISP") }
            if [14,67,68].contains(op) && words[i+1] != 1 { flag("unsupported movie parameter for opcode \(op)") }
            if op == 65 && words[i+1] != 0 { flag("non-default PV_BRANCH_MODE") }
        }
        i = after
    }
    guard i < words.count else { throw ModKitError("\(location(i)): missing END") }
    guard counts[25] == 1, counts[32] == 1, counts[1] != nil, let music, let end, music < end else {
        throw ModKitError("\(location(i)): invalid TIME/MUSIC_PLAY/PV_END sequence")
    }
    if counts[6] == nil { flag("no TARGET instructions") }
    if movieOnly && (movies.count != 1 || counts[68] == nil || movies[0] >= end) { flag(movieNotice) }
    return DSCReport(header: header, declaredFormat: declared, targets: counts[6] ?? 0, end: end, music: music,
                     movies: movies, lyrics: lyrics.sorted(), counts: counts, review: review)
}

private let revisions = try! dsc["_REVISED"].fields
private let geometry = Set(try! dsc["_GEOMETRY"].items.map { try $0.text })
private let flight = Set(try! dsc["_FLIGHT"].items.map { try $0.text })
private let doubleEnd = Set(try! dsc["_DOUBLE_END"].items.map { try $0.text })

package func inspectImport(_ data: Data, _ declared: Int, source: String) throws -> DSCReport {
    let revision = sha256(data)
    let doubled = doubleEnd.contains(revision)
    let view = doubled ? data.dropLast(8) + data.suffix(4) : data
    var info = try inspectDSC(view, declared, source: source, movieOnly: true)
    var approved = Set<String>()
    if doubled {
        info.counts[32] = 2
        approved.insert(movieNotice)
    }
    if geometry.contains(revision) { approved.insert(geometryNotice) }
    if flight.contains(revision) { approved.insert(flightNotice) }
    info.approved = info.review.filter { approved.contains($0.components(separatedBy: ": ").last!) }
    return info
}

package func reviseCharts(_ files: inout [String: URL], folder: URL) throws -> [JSON] {
    var changes = [JSON]()
    for (ref, path) in files.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }) where ref.hasSuffix(".dsc") {
        let data = try Data(contentsOf: path)
        let original = sha256(data)
        guard let expected = revisions[original] else { continue }
        let revised = data.dropLast(324) + data.suffix(4)
        let revision = sha256(revised)
        guard revision == expected else { throw ModKitError("\(ref): chart revision differs") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(revision + ".dsc")
        try revised.write(to: target)
        files[ref] = target
        changes.append([
            "ref": .string(ref), "originalSha256": .string(original), "revisedSha256": .string(revision),
            "pv": .int(3358), "endTicks": .int(15290322), "offset": .int(data.count - 324),
            "removedBytes": .int(320), "removedTimes": .int(8), "removedTargetsAfterEnd": .int(8),
        ])
    }
    return changes
}
