import Foundation

// Offsets count from the start of the slice, so members and textures are parsed in place, without a copy.
extension Data {
    func part(_ offset: Int, _ length: Int) throws -> Data {
        try require(length >= 0 && offset + length <= count, "out-of-bounds data")
        return self[(startIndex + offset)..<(startIndex + offset + length)]
    }

    func text(_ offset: Int) throws -> String {
        let tail = try part(offset, count - offset)
        guard let end = tail.firstIndex(of: 0), let text = String(data: tail[..<end], encoding: .utf8) else {
            throw ModKitError("invalid string at \(offset)")
        }
        return text
    }
}
