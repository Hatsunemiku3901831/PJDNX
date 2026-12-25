import Foundation

private let brokenMovie = ModKitError("文件不完整")
private let unusualMovie = ModKitError("画面的写法不认识")
private typealias Remuxed = (parts: [Data], info: JSON)

// The SDK takes the whole game down with a movie it does not know. Every limit is checked before anything is written.
package func deviceMovie(_ source: URL, to out: URL) throws -> JSON {
    let bytes = try Data(contentsOf: source, options: .alwaysMapped), limit = allowedFiles["movie"]!.limit
    try require(bytes.count <= limit, "文件超过 \(limit >> 20) MB")
    if !bytes.starts(with: "CRID".utf8) {
        try require(bytes.dropFirst(4).starts(with: "ftyp".utf8), "不是 USM 或 MP4")
        let info = try checkMP4(bytes)
        try FileManager.default.copyItem(at: source, to: out)
        return info
    }
    let (rate, units) = try videoChunks(bytes)
    let movie: Remuxed
    if units[0].starts(with: "DKIF".utf8) {
        movie = try webm(units)
    } else {
        try require(units[0].starts(with: [0, 0, 1]) || units[0].starts(with: [0, 0, 0, 1]), "加密了，或者编码不认识")
        movie = try mp4(units, rate: rate)
    }
    try Data().writeFile(out)
    let file = try FileHandle(forWritingTo: out)
    for part in movie.parts { try autoreleasepool { try file.write(contentsOf: part) } }
    try file.close()
    return movie.info
}

private func videoChunks(_ bytes: Data) throws -> (Int, [Data]) {
    var at = 0, rate = 0, units = [Data]()
    while at + 32 <= bytes.count {
        let size = try bytes.big(at + 4, 4)
        if try bytes.part(at, 4).elementsEqual("@SFV".utf8) && bytes.big(at + 15, 1) & 3 == 0 {
            if units.isEmpty { rate = try bytes.big(at + 20, 4) }
            let skip = try bytes.big(at + 9, 1)
            units.append(try bytes.cut(at + 8 + skip, size - skip - bytes.big(at + 10, 2)))
        }
        at += 8 + size
    }
    try require(!units.isEmpty, "里面没有画面")
    return (rate, units)
}

private func movieInfo(_ codec: String, _ width: Int, _ height: Int, _ frames: Int, _ milliseconds: Int) -> JSON {
    ["codec": .string(codec), "width": .int(width), "height": .int(height), "frames": .int(frames),
     "milliseconds": .int(milliseconds)]
}

private func webm(_ units: [Data]) throws -> Remuxed {
    let head = try units[0].cut(0, 32)
    let codec = try String(decoding: head.part(8, 4), as: UTF8.self)
    let width = try head.little(12, 2), height = try head.little(14, 2)
    let den = try head.little(16, 4), num = try head.little(20, 4)
    try require(codec == "VP90", "画面编码是 \(codec)，只能放 VP9 和 H.264")
    try require((180...4096).contains(width) && (180...2304).contains(height), "画面是 \(width)×\(height)，大小放不了")
    var times = [Int](), clusters = [(time: Int, size: Int, parts: [Data])]()
    for (i, unit) in units.enumerated() {
        let start = i == 0 ? 32 : 0
        let size = try unit.little(start, 4)
        // Python rounds half to even as well. The times are written in whole milliseconds.
        let seconds = try Double(unit.little(start + 4, 8)) * Double(num) / Double(den)
        guard (0..<86400).contains(seconds), start + 12 + size == unit.count else { throw unusualMovie }
        let data = try unit.part(start + 12, size), first = try data.big(0, 1)
        let time = Int((seconds * 1000).rounded(.toNearestOrEven)), key = first & 0xcc == 0x80
        guard time > times.last ?? -1, key || i > 0 else { throw unusualMovie }
        if i == 0 { try require(first & 0x30 == 0, "VP9 只能放 profile 0") }
        if key || time - clusters[clusters.count - 1].time > 30000 {
            clusters.append((time, 0, [element(0xe7, time)]))
        }
        let last = clusters.count - 1
        clusters[last].parts.append(elementHead(0xa3, data.count + 4)
            + Data([0x81]) + bigBytes(time - clusters[last].time, 2) + Data([key ? 0x80 : 0]))
        clusters[last].parts.append(data)
        times.append(time)
    }
    guard times.count > 1 else { throw unusualMovie }
    let end = times[times.count - 1], rate = Double(times.count - 1) / Double(end - times[0]) * 1000
    let duration = Double(end) + 1000 / rate
    let video = element(0xe0, element(0xb0, width) + element(0xba, height))
    let track = element(0xd7, 1) + element(0x73c5, 1) + element(0x83, 1) + element(0x9c, 0) + element(0x86, "V_VP9")
        + element(0x23e383, Int((1e9 / rate).rounded(.toNearestOrEven))) + video
    let info = element(0x2ad7b1, 1_000_000) + element(0x4489, bigBytes(Int(duration.bitPattern), 8))
        + element(0x4d80, "PJDIOS") + element(0x5741, "PJDIOS")
    let middle = element(0x1549a966, info) + element(0x1654ae6b, element(0xae, track))
    // The SDK starts by seeking to 0. Without both SeekHead and Cues it drops the first key frame.
    func seekHead(_ at: Int) -> Data {
        let target = element(0x53ab, bigBytes(0x1c53bb6b, 4)) + element(0x53ac, bigBytes(at, 8))
        return element(0x114d9b74, element(0x4dbb, target))
    }
    for i in clusters.indices { clusters[i].size = clusters[i].parts.reduce(0) { $0 + $1.count } }
    func cues(_ start: Int) -> Data {
        var at = start, points = Data()
        for cluster in clusters {
            let position = element(0xf7, 1) + element(0xf1, bigBytes(at, 8))
            points += element(0xbb, element(0xb3, cluster.time) + element(0xb7, position))
            at += 12 + cluster.size
        }
        return element(0x1c53bb6b, points)
    }
    let before = seekHead(0).count + middle.count
    let front = seekHead(before) + middle + cues(before + cues(0).count)
    let size = clusters.reduce(front.count) { $0 + 12 + $1.size }
    let ebml = element(0x4286, 1) + element(0x42f7, 1) + element(0x42f2, 4) + element(0x42f3, 8)
        + element(0x4282, "webm") + element(0x4287, 2) + element(0x4285, 2)
    var parts = [element(0x1a45dfa3, ebml) + elementHead(0x18538067, size) + front]
    for cluster in clusters { parts += [elementHead(0x1f43b675, cluster.size)] + cluster.parts }
    return (parts, movieInfo("vp9", width, height, times.count, Int(duration.rounded(.toNearestOrEven))))
}

private func elementHead(_ id: Int, _ size: Int) -> Data { shortest(id) + bigBytes(1 << 56 | size, 8) }
private func element(_ id: Int, _ body: Data) -> Data { elementHead(id, body.count) + body }
private func element(_ id: Int, _ value: Int) -> Data { element(id, shortest(value)) }
private func element(_ id: Int, _ text: String) -> Data { element(id, Data(text.utf8)) }

private func shortest(_ value: Int) -> Data { bigBytes(value, max(1, (71 - value.leadingZeroBitCount) / 8)) }

private func bigBytes(_ value: Int, _ width: Int) -> Data {
    Data((0..<width).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
}

private func mp4(_ chunks: [Data], rate: Int) throws -> Remuxed {
    let units = try chunks.map(nals)
    guard let sps = units[0].first(where: { $0.kind == 7 })?.data,
          let pps = units[0].first(where: { $0.kind == 8 })?.data,
          sps.count <= Int(UInt16.max), pps.count <= Int(UInt16.max),
          units.joined().allSatisfy({ ![7, 8].contains($0.kind) || $0.data == sps || $0.data == pps })
    else { throw unusualMovie }
    let picture = try pictureSize(sps)
    guard rate > 0, let orderBits = picture.orderBits else { throw unusualMovie }
    let (shown, keys) = try displayOrder(units, picture.numberBits, orderBits)
    let (scale, delta) = [2397: (24000, 1001), 2997: (30000, 1001), 5994: (60000, 1001)][rate] ?? (rate * 10, 1000)
    guard scale <= Int(UInt32.max) else { throw unusualMovie }
    let count = units.count, total = count * delta, delay = shown.enumerated().map { $0.offset - $0.element }.max()!
    let samples = units.map { unit in
        unit.filter { [1, 5, 6].contains($0.kind) }.flatMap { [bigBytes($0.data.count, 4), $0.data] }
    }
    let sizes = samples.map { $0.reduce(0) { $0 + $1.count } }
    let matrix = [65536, 0, 0, 0, 65536, 0, 0, 0, 1 << 30], length = total * 1000 / scale
    let high = picture.profile == 100 ? Data([253, 248, 248, 0]) : Data()
    let avcC = box("avcC", Data([1]) + sps.dropFirst().prefix(3) + Data([255, 225]), bigBytes(sps.count, 2), sps,
                   Data([1]), bigBytes(pps.count, 2), pps, high)
    let entry = box("avc1", Data(count: 6), bigBytes(1, 2), Data(count: 16), bigBytes(picture.width, 2),
                    bigBytes(picture.height, 2), words([0x480000, 0x480000, 0]), bigBytes(1, 2), Data(count: 32),
                    bigBytes(24, 2), Data([255, 255]), avcC)
    func moov(_ start: Int) -> Data {
        var at = start
        let offsets = sizes.map { size in defer { at += size }; return at }
        let ctts = shown.enumerated().flatMap { [1, ($0.element + delay - $0.offset) * delta] }
        let stbl = box("stbl", box("stsd", words([0, 1]), entry), box("stts", words([0, 1, count, delta])),
                       box("stss", words([0, keys.count] + keys.map { $0 + 1 })), box("ctts", words([0, count] + ctts)),
                       box("stsc", words([0, 1, 1, 1, 1])), box("stsz", words([0, 0, count] + sizes)),
                       box("stco", words([0, count] + offsets)))
        let dinf = box("dinf", box("dref", words([0, 1]), box("url ", words([1]))))
        let minf = box("minf", box("vmhd", words([1, 0, 0])), dinf, stbl)
        let hdlr = box("hdlr", words([0, 0]), Data("vide".utf8), Data(count: 12), Data("VideoHandler\0".utf8))
        let mdhd = box("mdhd", words([0, 0, 0, scale, total, 0x55c4_0000]))
        let elst = box("elst", words([0, 1, length, delay * delta, 65536]))
        let dimensions = [picture.width << 16, picture.height << 16]
        let tkhd = box("tkhd", words([3, 0, 0, 1, 0, length, 0, 0, 0, 0] + matrix + dimensions))
        let mvhd = box("mvhd", words([0, 0, 0, 1000, length, 65536, 0x0100_0000, 0, 0] + matrix),
                       Data(count: 24), words([2]))
        return box("moov", mvhd, box("trak", tkhd, box("edts", elst), box("mdia", mdhd, hdlr, minf)))
    }
    let ftyp = box("ftyp", Data("isom\0\0\u{2}\0isomiso2avc1mp41".utf8))
    let front = ftyp + moov(ftyp.count + moov(0).count + 8)
    let parts = [front + bigBytes(sizes.reduce(8, +), 4) + Data("mdat".utf8)] + samples.joined()
    return (parts, movieInfo("h264", picture.width, picture.height, count, length))
}

private func words(_ values: [Int]) -> Data { Data(values.flatMap { bigBytes($0, 4) }) }

private func box(_ name: String, _ parts: Data...) -> Data {
    let body = Data(parts.joined())
    return bigBytes(body.count + 8, 4) + Data(name.utf8) + body
}

private typealias NAL = (kind: Int, reference: Bool, data: Data)

private func nals(_ unit: Data) throws -> [NAL] {
    let code = Data([0, 0, 1])
    var found = unit.range(of: code), result = [NAL]()
    while let start = found?.upperBound {
        found = unit.range(of: code, in: start..<unit.endIndex)
        var nal = try unit.part(start - unit.startIndex, (found?.lowerBound ?? unit.endIndex) - start)
        if found != nil { while nal.last == 0 { nal.removeLast() } }
        let header = try nal.big(0, 1)
        result.append((header & 31, header & 0x60 != 0, nal))
    }
    return result
}

private func displayOrder(_ units: [[NAL]], _ numberBits: Int, _ orderBits: Int) throws -> ([Int], [Int]) {
    let top = 1 << orderBits
    var shown = [Int](), keys = [Int](), period = [Int](), msb = 0, last = 0
    func close() throws {
        let sorted = period.enumerated().sorted { ($0.element, $0.offset) < ($1.element, $1.offset) }
        let steps = Set(zip(sorted, sorted.dropFirst()).map { $1.element - $0.element })
        guard steps.count <= 1 else { throw unusualMovie }
        var ranks = [Int](repeating: 0, count: period.count)
        for (rank, frame) in sorted.enumerated() { ranks[frame.offset] = shown.count + rank }
        shown += ranks
        period = []
    }
    for (i, unit) in units.enumerated() {
        let slices = unit.filter { [1, 5].contains($0.kind) }
        guard slices.count == 1 else { throw unusualMovie }
        let slice = slices[0]
        var bits = Bits(slice.data.dropFirst().prefix(39))
        for _ in 0..<3 { _ = try bits.code() }
        _ = try bits.read(numberBits)
        if slice.kind == 5 {
            _ = try bits.code()
            try close()
            (msb, last) = (0, 0)
            keys.append(i)
        }
        let low = try bits.read(orderBits)
        let high = low < last && last - low >= top / 2 ? msb + top
            : low > last && low - last > top / 2 ? msb - top : msb
        period.append(high + low)
        if slice.reference { (msb, last) = (high, low) }
    }
    try close()
    guard keys.first == 0 else { throw unusualMovie }
    return (shown, keys)
}

private typealias Picture = (width: Int, height: Int, numberBits: Int, orderBits: Int?, profile: Int)

private func pictureSize(_ sps: Data) throws -> Picture {
    var bits = Bits(sps.dropFirst())
    let profile = try bits.read(8)
    _ = try bits.read(8)
    let level = try bits.read(8)
    try require([66, 77, 100].contains(profile), "H.264 的档次不对，只能放 Baseline、Main、High")
    try require(level <= 51, "H.264 的级别是 \(level / 10).\(level % 10)，最高 5.1")
    _ = try bits.code()
    if profile == 100 {
        try require(bits.code() == 1 && bits.code() == 0 && bits.code() == 0, "画面不是 8 位 4:2:0")
        guard try bits.read(2) & 1 == 0 else { throw unusualMovie }     // scaling lists
    }
    let numberBits = try bits.code() + 4, order = try bits.code()
    guard numberBits <= 16, order == 0 || order == 2 else { throw unusualMovie }
    let orderBits = order == 0 ? try bits.code() + 4 : nil
    if let orderBits, orderBits > 16 { throw unusualMovie }
    _ = try bits.code()
    _ = try bits.read(1)
    let width = try (bits.code() + 1) * 16, height = try (bits.code() + 1) * 16
    try require(bits.read(1) == 1, "画面是隔行的")
    _ = try bits.read(1)
    let crop = try bits.read(1) == 1 ? (0..<4).map { _ in try bits.code() } : [0, 0, 0, 0]
    let size = (width - 2 * (crop[0] + crop[1]), height - 2 * (crop[2] + crop[3]))
    try require((48...4096).contains(size.0) && (1...4096).contains(size.1), "画面是 \(size.0)×\(size.1)，大小放不了")
    return (size.0, size.1, numberBits, orderBits, profile)
}

private struct Bits {
    private var bytes = [UInt8](), at = 0

    init(_ nal: Data) {
        var zeros = 0
        for byte in nal {
            if zeros > 1 && byte == 3 { zeros = 0; continue }           // emulation prevention
            zeros = byte == 0 ? zeros + 1 : 0
            bytes.append(byte)
        }
    }

    mutating func read(_ n: Int) throws -> Int {
        var value = 0
        for _ in 0..<n {
            guard at / 8 < bytes.count else { throw brokenMovie }
            value = value << 1 | Int(bytes[at / 8] >> (7 - at % 8) & 1)
            at += 1
        }
        return value
    }

    mutating func code() throws -> Int {
        var zeros = 0
        while try read(1) == 0 {
            zeros += 1
            guard zeros < 32 else { throw brokenMovie }
        }
        return try 1 << zeros - 1 + read(zeros)
    }
}

private func checkMP4(_ bytes: Data) throws -> JSON {
    let moov = try bytes.boxes().first("moov").boxes()
    try require(!moov.contains { $0.name == "mvex" }, "MP4 是分段的")
    var videos = [[Box]](), sounds = [Box]()
    for trak in moov where trak.name == "trak" {
        let media = try trak.body.boxes().first("mdia").boxes()
        switch try String(decoding: media.first("hdlr").cut(8, 4), as: UTF8.self) {
        case "vide": videos.append(media)
        case "soun": sounds.append(try media.sampleTable().entry())
        default: throw ModKitError("带着字幕或别的轨")
        }
    }
    try require(videos.count == 1, "有 \(videos.count) 条视频轨")
    try require(sounds.count < 2 && sounds.allSatisfy(isAAC), "音轨只能有一条 AAC")
    let table = try videos[0].sampleTable(), entry = try table.entry()
    try require(entry.name == "avc1", "画面编码是 \(entry.name)，MP4 里只能放 H.264")
    // The SDK reads only version 0 of this table.
    if let offsets = table.first(where: { $0.name == "ctts" })?.body {
        guard try offsets.big(0, 4) == 0 else { throw unusualMovie }
    }
    let avcC = try entry.body.cut(78, entry.body.count - 78).boxes().first("avcC")
    let picture = try pictureSize(avcC.cut(8, avcC.big(6, 2)))
    let header = try videos[0].first("mdhd"), scale = try header.big(header.big(0, 1) == 1 ? 20 : 12, 4)
    let times = try table.first("stts")
    var frames = 0, ticks = 0
    for i in 0..<(try times.big(4, 4)) {
        let count = try times.big(8 + 8 * i, 4)
        frames &+= count
        ticks &+= try count &* times.big(12 + 8 * i, 4)
    }
    guard frames > 0, scale > 0 else { throw brokenMovie }
    return movieInfo("h264", picture.width, picture.height, frames, ticks &* 1000 / scale)
}

// "mp4a" can also hold MP3, and QuickTime writes a longer entry. The SDK gives up on the whole file for either.
private func isAAC(_ sound: Box) throws -> Bool {
    guard sound.name == "mp4a" else { return false }
    try require(sound.body.big(8, 2) == 0, "音轨的写法不认识")
    let esds = try sound.body.cut(28, sound.body.count - 28).boxes().first("esds")
    var at = 4
    for (tag, fields) in [(3, 3), (4, 0)] {
        guard try esds.big(at, 1) == tag else { return false }
        repeat { at += 1 } while try esds.big(at, 1) & 0x80 != 0
        at += 1 + fields
    }
    return try [0x40, 0x66, 0x67, 0x68].contains(esds.big(at, 1))
}

private typealias Box = (name: String, body: Data)

private extension [Box] {
    func first(_ name: String) throws -> Data {
        guard let box = first(where: { $0.name == name }) else { throw brokenMovie }
        return box.body
    }

    func sampleTable() throws -> [Box] {
        try first("minf").boxes().first("stbl").boxes()
    }

    func entry() throws -> Box {
        let table = try first("stsd")
        guard let entry = try table.cut(8, table.count - 8).boxes().first else { throw brokenMovie }
        return entry
    }
}

private extension Data {
    func cut(_ offset: Int, _ length: Int) throws -> Data {
        guard length >= 0, length <= count - offset else { throw brokenMovie }
        return try part(offset, length)
    }

    func big(_ offset: Int, _ size: Int) throws -> Int { try cut(offset, size).reduce(0) { $0 << 8 | Int($1) } }
    func little(_ offset: Int, _ size: Int) throws -> Int {
        try cut(offset, size).reversed().reduce(0) { $0 << 8 | Int($1) }
    }

    func boxes() throws -> [Box] {
        var at = 0, result = [Box]()
        while at + 8 <= count {
            var size = try big(at, 4), head = 8
            if size == 1 { (size, head) = (try big(at + 8, 8), 16) }
            else if size == 0 { size = count - at }
            guard head <= size, size <= count - at else { throw brokenMovie }
            result.append((String(decoding: try cut(at + 4, 4), as: UTF8.self), try cut(at + head, size - head)))
            at += size
        }
        return result
    }

}
