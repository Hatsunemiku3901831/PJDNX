import Foundation
import Testing
@testable import PJDModKit

struct DeviceBytesTests {
    let slice = Data("--MIKU\0LEN\0".utf8).dropFirst(2)

    @Test func readsInsideSlices() throws {
        #expect(try slice.part(0, 4) == Data("MIKU".utf8))
        #expect(try slice.part(5, 3) == Data("LEN".utf8))
        #expect(try slice.text(0) == "MIKU")
        #expect(try slice.text(5) == "LEN")
    }

    @Test func rejectsBadRangesAndText() throws {
        #expect(throws: ModKitError.self) { try slice.part(7, 3) }
        #expect(throws: ModKitError.self) { try Data("MIKU".utf8).text(0) }
        #expect(throws: ModKitError.self) { try Data([0xff, 0x00]).text(0) }
    }
}
