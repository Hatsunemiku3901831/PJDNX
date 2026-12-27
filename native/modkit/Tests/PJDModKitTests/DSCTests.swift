import Foundation
import Testing
@testable import PJDModKit

private func chart(_ words: [Int32]) -> Data {
    ([Int32(0x14050921)] + words).withUnsafeBytes { Data($0) }
}

private let stream: [Int32] = [
    1, 0, 25, 67, 1, 68, 1, 58, 1200, 6, 1, 120000, 86000, -360, 220000, 500, -2, 1, 100000, 32, 0,
]

private func rewind(_ extra: [Int32] = []) -> Data {
    chart([1, 0, 25, 1, 45000, 67, 1, 68, 1, 1, 15500] + extra +
          [1, 85000, 58, 1200, 6, 1, 180000, 140000, 1000, 220000, 500, 1, 1, 330000, 32, 0])
}

private func rejectsRewind(_ data: Data, pins: Set<String>) throws {
    do {
        _ = try inspectDSC(data, reviewedTime: pins)
        Issue.record("accepted decreasing TIME")
    } catch let error as ModKitError { #expect(error.message.contains("decreasing TIME")) }
}

struct DSCTests {
    @Test func timestampsAndMismatch() throws {
        let info = try inspectDSC(chart(stream), 0x15122517, movieOnly: true)
        #expect(info.music == 0)
        #expect(info.movies == [0])
        #expect(info.end == 100000)
        #expect(info.targets == 1)
        #expect(info.review[0].contains("script_format"))
        #expect(try inspectDSC(chart(stream), 0x14050921, movieOnly: true).review.isEmpty)
    }

    @Test func rejectBrokenScriptsAtOffset() throws {
        for data in [chart([1, 0, 111]), chart([6, 0]), chart([1, 2, 1, 1]), chart(Array(stream.dropLast())),
                     chart(stream + [0]), chart(stream).dropLast(), chart([0]), chart([-1])] {
            do {
                _ = try inspectDSC(data, source: "demo.dsc")
                Issue.record("accepted broken stream")
            } catch let error as ModKitError {
                #expect(error.message.contains(#/demo.dsc .*0x/#))
            }
        }
    }

    @Test func reviewUnobservedTargetAndLyric() throws {
        var words = stream
        words[10] = 17
        let info = try inspectDSC(chart([24, 7, 0x123] + words))
        #expect(info.lyrics == [7])
        #expect(info.review.count == 2)
    }

    @Test func opaqueColorClearAndNativeReaderLimit() throws {
        let info = try inspectDSC(chart([24, 7, -123, 24, -1, -1] + stream))
        #expect(info.lyrics == [7])
        #expect(info.review.isEmpty)
        for ms: Int32 in [330, 4000] { #expect(try inspectDSC(chart([58, ms] + stream)).review.isEmpty) }
        do {
            _ = try inspectDSC(Data(count: 180004))
            Issue.record("accepted too many bytes")
        } catch let error as ModKitError { #expect(error.message.contains("180000")) }
    }

    @Test func emptyTimeRequiresExactBytes() throws {
        let data = rewind()
        try rejectsRewind(data, pins: [sha256(rewind([24, 1, -1]))])
        let pins: Set<String> = [sha256(data)]
        try rejectsRewind(data, pins: [])
        let info = try inspectDSC(data, movieOnly: true, reviewedTime: pins)
        #expect(info.movies == [45000])
        #expect(info.targets == 1)
        try rejectsRewind(rewind([24, 1, -1]), pins: pins)
    }

    @Test func emptyTimeNeverWithGameplay() throws {
        let other = rewind([24, 1, -1])
        try rejectsRewind(other, pins: [sha256(other)])
    }
}
