import AVFoundation
import Foundation

private let unexpectedFormat = ModKitError("unexpected movie format")

package func verifyMedia(_ movie: URL, _ ogg: URL, _ ticks: @autoclosure () throws -> Int) throws -> JSON {
    // Mapped, not copied: a freed heap copy of a whole file keeps counting against the process.
    let sound = try Data(contentsOf: ogg, options: .alwaysMapped)
    let duration = try audioDuration(sound)
    let endTicks = try ticks()
    let expected = try frameCount(duration, endTicks)
    let asset = AVURLAsset(url: movie)
    guard asset.tracks.count == 1, let track = asset.tracks.first, track.mediaType == .video else {
        throw ModKitError("movie must have one video and no audio")
    }
    let bytes = try Data(contentsOf: movie, options: .alwaysMapped)
    let video = try movieFormat(track, bytes)
    guard video.count == expected else { throw ModKitError("movie frame count differs") }
    try decodeMovie(asset, track, expected)
    return [
        "status": .string("verified"), "movie_sha256": .string(sha256(bytes)),
        "ogg_sha256": .string(sha256(sound)), "end_ticks": .int(endTicks),
        "ogg_duration": .string(duration.description), "frames": .int(expected),
        "frame_rate": .string("30/1"), "duration": .string(MediaDuration(expected, 30).description),
        "duration_policy": try tables["duration_policy"], "video": video.info,
    ]
}

private func movieFormat(_ track: AVAssetTrack, _ data: Data) throws -> (count: Int, info: JSON) {
    guard let first = track.formatDescriptions.first else { throw unexpectedFormat }
    let desc = first as! CMVideoFormatDescription
    let size = CMVideoFormatDescriptionGetDimensions(desc)
    guard CMFormatDescriptionGetMediaSubType(desc) == kCMVideoCodecType_H264,
          size.width == 1280, size.height == 720,
          CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? Bool != true,
          let atoms = CMFormatDescriptionGetExtension(desc,
              extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any],
          let avc = atoms["avcC"] as? Data, avc.count > 12, avc[1] == 100 else { throw unexpectedFormat }
    try checkChroma(avc)
    let media = try data.box("moov").box("trak").box("mdia")
    let header = try media.box("mdhd")
    let rate = try header.be32(header.first == 1 ? 20 : 12)
    let timing = try media.box("minf").box("stbl").box("stts")
    let entries = try timing.be32(4)
    var count = 0, ticks = 0
    for i in 0..<entries {
        let samples = try timing.be32(8 + i * 8)
        count += samples
        ticks += try samples * timing.be32(12 + i * 8)
    }
    guard ticks > 0, count * rate == ticks * 30 else { throw unexpectedFormat }
    return (count, [
        "codec_name": .string("h264"), "profile": .string("High"), "pix_fmt": .string("yuv420p"),
        "width": .int(Int(size.width)), "height": .int(Int(size.height)), "avg_frame_rate": .string("30/1"),
        "nb_frames": .string(String(count)),
    ])
}

private func checkChroma(_ avc: Data) throws {
    // After the first SPS NAL header, profile, constraint flags and level come four Exp-Golomb fields.
    let end = 8 + Int(avc[6]) * 256 + Int(avc[7])
    guard avc[5] & 31 > 0, end <= avc.count, avc[8] & 31 == 7 else { throw unexpectedFormat }
    var pos = 12 * 8
    func bit() throws -> Int {
        guard pos / 8 < end else { throw unexpectedFormat }
        defer { pos += 1 }
        return Int((avc[pos / 8] >> (7 - pos % 8)) & 1)
    }
    func unsignedCode() throws -> Int {
        var zeros = 0, n = 1
        while try bit() == 0 { zeros += 1 }
        guard zeros <= 31 else { throw unexpectedFormat }
        for _ in 0..<zeros { n = try 2 * n + bit() }
        return n - 1
    }
    _ = try unsignedCode()
    guard try unsignedCode() == 1, try unsignedCode() == 0, try unsignedCode() == 0 else {
        throw unexpectedFormat
    }
}

private extension Data {
    func be32(_ offset: Int) throws -> Int {
        guard offset + 4 <= count else { throw unexpectedFormat }
        return withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian) }
    }

    func box(_ name: String) throws -> Data {
        var offset = 0
        while offset + 8 <= count {
            var size = try be32(offset)
            let header = size == 1 ? 16 : 8
            // AVAssetWriter uses an extended mdat size even for short movies.
            if header == 16 {
                guard offset + header <= count else { throw unexpectedFormat }
                let large = withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset+8, as: UInt64.self).bigEndian }
                guard large <= count - offset else { throw unexpectedFormat }
                size = Int(large)
            }
            guard size >= header, offset + size <= count else { throw unexpectedFormat }
            let start = startIndex + offset
            if self[(start+4)..<(start+8)].elementsEqual(name.utf8) { return self[(start+header)..<(start+size)] }
            offset += size
        }
        throw unexpectedFormat
    }
}

private func decodeMovie(_ asset: AVAsset, _ track: AVAssetTrack, _ expected: Int) throws {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    ])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw ModKitError("movie decode failed") }
    var index = 0
    while let sample = output.copyNextSampleBuffer() {
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        let scale = Int64(pts.timescale)
        guard pts.isNumeric, abs(30 * pts.value - Int64(index) * scale) <= 30 * scale / 1_000_000 else {
            throw ModKitError("movie timestamp differs")
        }
        guard CMSampleBufferGetImageBuffer(sample) != nil else { throw ModKitError("movie decode failed") }
        index += 1
    }
    guard reader.status == .completed, index == expected else { throw ModKitError("movie frame count differs") }
}
