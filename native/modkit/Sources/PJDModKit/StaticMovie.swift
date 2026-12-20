import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import VideoToolbox

private let movieWidth = 1280
private let movieHeight = 720
private let clipFrames = 300
private let frameDuration = CMTime(value: 1, timescale: 30)

package struct Jacket {
    package let width: Int, height: Int, pixels: Data, name: String

    package init(_ archive: Data) throws {
        let art = try Artwork(archive)
        let names = art.sprites.map(\.name).filter { $0.hasPrefix("SONG_JK") }
        try require(names.count == 1, "expected one jacket sprite")
        name = names[0]
        (width, height, pixels) = try art.decode(name)
        try require(stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] != 0 }, "transparent cover")
    }

    func render(preview: URL) throws -> (pixels: CVPixelBuffer, maxQP: Int) {
        let rgb = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * width,
                                  space: rgb, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw ModKitError("cannot create jacket image")
        }
        var pixel: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        let status = CVPixelBufferCreate(nil, movieWidth, movieHeight, kCVPixelFormatType_32BGRA, attributes, &pixel)
        guard status == kCVReturnSuccess, let pixel else { throw ModKitError("cannot create movie frame: \(status)") }
        CVPixelBufferLockBaseAddress(pixel, [])
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        let layout = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let canvas = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: movieWidth, height: movieHeight,
                                     bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
                                     space: rgb, bitmapInfo: layout) else { throw ModKitError("cannot create jacket canvas") }
        let scale = min(1, Double(movieWidth) / Double(width), Double(movieHeight) / Double(height))
        let w = max(1, Int((Double(width) * scale).rounded())), h = max(1, Int((Double(height) * scale).rounded()))
        canvas.setFillColor(gray: 0, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: movieWidth, height: movieHeight))
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: (movieWidth-w)/2, y: (movieHeight-h+1)/2, width: w, height: h))
        guard let png = CGImageDestinationCreateWithURL(preview as CFURL, "public.png" as CFString, 1, nil),
              let result = canvas.makeImage() else { throw ModKitError("cannot create preview.png") }
        CGImageDestinationAddImage(png, result, nil)
        try require(CGImageDestinationFinalize(png), "cannot write preview.png")
        return try movieFrame(pixel)
    }
}

package func prepareMovie(_ cover: URL, ogg: URL, endTicks: Int, out: URL, repeatStill: Bool) throws -> JSON {
    let archive = try Data(contentsOf: cover), jacket = try Jacket(archive)
    let count = try frameCount(audioDuration(Data(contentsOf: ogg)), endTicks)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let preview = out.appendingPathComponent("preview.png"), movie = out.appendingPathComponent("movie.mp4")
    let frame = try jacket.render(preview: preview)
    if repeatStill && count > clipFrames {
        let clip = out.appendingPathComponent("clip.mp4")
        try encodeStill(clip, count: clipFrames, frame: frame)
        try repeatClip(clip, movie: movie, count: count)
        try FileManager.default.removeItem(at: clip)
    } else {
        try encodeStill(movie, count: count, frame: frame)
    }
    let report = try verifyMedia(movie, ogg, endTicks).merging([
        "cover_sha256": .string(sha256(archive)), "sprite": .string(jacket.name),
        "preview_sha256": .string(digest(preview.path)), "purpose": tables["moviePurpose"],
    ])
    try report.save(out.appendingPathComponent("report.json").path)
    return report
}

private func writeMovie(_ url: URL, count: Int, input: AVAssetWriterInput, append: @escaping (Int) -> Bool) throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    input.mediaTimeScale = 30000
    writer.add(input)
    guard writer.startWriting() else { throw ModKitError(writer.error?.localizedDescription ?? "cannot start movie") }
    writer.startSession(atSourceTime: .zero)
    let finished = DispatchSemaphore(value: 0)
    var index = 0
    // AVAssetWriter signals back pressure on its serial input queue.
    input.requestMediaDataWhenReady(on: DispatchQueue(label: "PJDModKit.movie")) {
        while input.isReadyForMoreMediaData && index < count {
            guard autoreleasepool(invoking: { append(index) }) else {
                writer.cancelWriting()
                finished.signal()
                return
            }
            index += 1
        }
        if index == count {
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: Int64(count), timescale: 30))
            writer.finishWriting { finished.signal() }
        }
    }
    finished.wait()
    guard writer.status == .completed else { throw ModKitError(writer.error?.localizedDescription ?? "movie encoding failed") }
}

private func encodeStill(_ movie: URL, count: Int, frame: (pixels: CVPixelBuffer, maxQP: Int)) throws {
    var settings: [String:Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: movieWidth, AVVideoHeightKey: movieHeight,
        AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
        AVVideoCompressionPropertiesKey: [
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoAverageBitRateKey: 8000000,
            kVTCompressionPropertyKey_MaxAllowedFrameQP as String: frame.maxQP,
            AVVideoAllowFrameReorderingKey: false, AVVideoExpectedSourceFrameRateKey: 30, AVVideoMaxKeyFrameIntervalKey: clipFrames,
        ],
    ]
    #if os(macOS)
    settings[AVVideoEncoderSpecificationKey] = [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: true]
    #endif
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    try writeMovie(movie, count: count, input: input) { i in
        adaptor.append(frame.pixels, withPresentationTime: CMTime(value: Int64(i), timescale: 30))
    }
}

private func repeatClip(_ clip: URL, movie: URL, count: Int) throws {
    let asset = AVURLAsset(url: clip)
    guard let track = asset.tracks.first, let format = track.formatDescriptions.first else {
        throw ModKitError("missing still video track")
    }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)
    try require(reader.startReading(), "cannot read still clip")
    var samples = [CMSampleBuffer]()
    while let buffer = output.copyNextSampleBuffer() {
        if CMSampleBufferGetNumSamples(buffer) > 0 { samples.append(buffer) }
    }
    try require(reader.status == .completed && !samples.isEmpty, "incomplete still clip")
    // Passthrough needs the track's format description, not the first sample's.
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: (format as! CMFormatDescription))
    try writeMovie(movie, count: count, input: input) { i in
        let pts = CMTime(value: Int64(i), timescale: 30)
        var timing = CMSampleTimingInfo(duration: frameDuration, presentationTimeStamp: pts, decodeTimeStamp: pts)
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: samples[i % samples.count],
                                                            sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                            sampleBufferOut: &sample)
        guard status == noErr, let sample else { return false }
        return input.append(sample)
    }
}
