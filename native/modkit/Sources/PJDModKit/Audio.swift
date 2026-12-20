import Foundation
import CVorbis

package struct MediaDuration: CustomStringConvertible {
    let numerator: Int
    let denominator: Int

    package init(_ n: Int, _ d: Int) {
        var a = n, b = d
        while b != 0 { (a, b) = (b, a % b) }
        numerator = n / abs(a)
        denominator = d / abs(a)
    }

    package var description: String {
        denominator == 1 ? "\(numerator)" : "\(numerator)/\(denominator)"
    }
}

package func frameCount(_ duration: MediaDuration, _ endTicks: Int) throws -> Int {
    guard endTicks > 0 else { throw ModKitError("invalid chart end") }
    let audio = (duration.numerator * 30 + duration.denominator - 1) / duration.denominator
    return max(audio, (endTicks * 30 + 99999) / 100000)
}

package func audioDuration(_ data: Data) throws -> MediaDuration {
    try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        let bytes = raw.bindMemory(to: UInt8.self)
        let (frames, rate) = try vorbisPages(bytes)
        var error: Int32 = 0
        let decoded = pjd_vorbis_samples(bytes.baseAddress, Int32(bytes.count), &error)
        guard error == 0 else { throw ModKitError("Vorbis decode error \(error)") }
        guard decoded == frames else { throw ModKitError("Vorbis sample count \(decoded) differs from \(frames)") }
        return MediaDuration(frames, rate)
    }
}

private func vorbisPages(_ bytes: UnsafeBufferPointer<UInt8>) throws -> (Int, Int) {
    let invalid = ModKitError("expected one Vorbis stream")
    var pos = 0, rate = 0, serial: UInt32 = 0
    var granule: Int?
    func word(_ offset: Int) -> UInt32 {
        UInt32(littleEndian: UnsafeRawBufferPointer(bytes).loadUnaligned(fromByteOffset: offset, as: UInt32.self))
    }
    while pos < bytes.count {
        guard pos + 27 <= bytes.count, bytes[pos...].starts(with: "OggS".utf8), bytes[pos+4] == 0 else {
            throw invalid
        }
        let payload = pos + 27 + Int(bytes[pos+26])
        guard payload <= bytes.count else { throw ModKitError("truncated Ogg segment table at \(pos)") }
        let end = payload + bytes[(pos+27)..<payload].reduce(0) { $0 + Int($1) }
        guard end <= bytes.count else { throw ModKitError("truncated Ogg page at \(pos)") }
        guard pjd_ogg_crc(bytes.baseAddress! + pos, Int32(end - pos)) == word(pos+22) else {
            throw ModKitError("Ogg CRC mismatch at \(pos)")
        }
        let flags = bytes[pos+5]
        if pos == 0 {
            guard flags & 2 != 0, end - payload >= 16, bytes[payload] == 1,
                  bytes[(payload+1)...].starts(with: "vorbis".utf8) else { throw invalid }
            serial = word(pos+14)
            rate = Int(word(payload+12))
        } else if flags & 2 != 0 || serial != word(pos+14) || granule != nil {
            throw invalid
        }
        if flags & 4 != 0 {
            granule = Int(littleEndian: UnsafeRawBufferPointer(bytes).loadUnaligned(fromByteOffset: pos+6, as: Int.self))
        }
        pos = end
    }
    guard pos != 0 else { throw invalid }
    guard let granule else { throw ModKitError("missing precise OGG duration") }
    guard granule > 0, rate > 0 else { throw ModKitError("invalid OGG duration") }
    return (granule, rate)
}
