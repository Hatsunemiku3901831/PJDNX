import CommonCrypto
import Foundation

final class GameKeys {
    private var values = [String: [UInt8]]()
    private(set) var missing = Set<String>(), wrong = Set<String>(), complaints = Set<String>()

    init(_ file: Data) {
        let padding = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}"))
        let numbered = #/(?:key_area_key_application|titlekek)_[0-9a-f]{2}/#
        for line in String(decoding: file, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let parts = line.lowercased().components(separatedBy: "=").map { $0.trimmingCharacters(in: padding) }
            guard parts.count == 2 else { continue }
            let name = parts[0], length = name == "header_key" ? 32 : 16
            guard name == "header_key" || name.wholeMatch(of: numbered) != nil,
                  parts[1].count == length * 2 else { continue }
            let digits = parts[1].compactMap { $0.isASCII ? $0.hexDigitValue : nil }
            guard digits.count == length * 2 else { continue }
            values[name] = (0..<length).map { UInt8(digits[2 * $0] << 4 | digits[2 * $0 + 1]) }
        }
    }

    var text: String {
        values.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }.map { name, key in
            "\(name) = \(key.map { String(format: "%02x", $0) }.joined())\n"
        }.joined()
    }

    var usable: Bool { values["header_key"] != nil }

    func key(_ name: String) throws -> [UInt8] {
        guard let key = values[name] else {
            missing.insert(name)
            throw complain(GameText.noKey(name))
        }
        return key
    }

    /// A key that opened nothing readable. Collected, so the page asks for another file once and not once per package.
    func reject(_ name: String) -> ModKitError {
        wrong.insert(name)
        return complain(GameText.wrongKey(name))
    }

    private func complain(_ message: String) -> ModKitError {
        complaints.insert(message)
        return ModKitError(message)
    }
}

func aesECB(_ operation: Int, _ key: [UInt8], _ data: [UInt8]) -> [UInt8] {
    var out = data, moved = 0
    CCCrypt(CCOperation(operation), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
            key, kCCKeySizeAES128, nil, data, data.count, &out, out.count, &moved)
    return out
}

// The SDK no longer declares an XTS mode.
func aesXTS(_ key: [UInt8], _ data: [UInt8]) -> [UInt8] {
    var out = [UInt8]()
    for sector in 0..<data.count / 0x200 {
        let number = [UInt8](repeating: 0, count: 8) + withUnsafeBytes(of: UInt64(sector).bigEndian, Array.init)
        var tweak = aesECB(kCCEncrypt, Array(key[16...]), number)
        var mask = [UInt8]()
        for _ in 0..<32 {
            mask += tweak
            var carry: UInt8 = 0
            for i in 0..<16 { (tweak[i], carry) = (tweak[i] << 1 | carry, tweak[i] >> 7) }
            if carry != 0 { tweak[0] ^= 0x87 }
        }
        let block = data[(sector * 0x200)...].prefix(0x200)
        out += zip(aesECB(kCCDecrypt, Array(key[..<16]), zip(block, mask).map(^)), mask).map(^)
    }
    return out
}

// The counter's low half addresses a block in the NCA, so an unaligned read skips its leading bytes.
func aesCTR(_ key: [UInt8], _ upper: [UInt8], at offset: Int, _ data: UnsafeMutableRawBufferPointer) {
    var cryptor: CCCryptorRef?, moved = 0, skip = [UInt8](repeating: 0, count: offset & 15)
    let counter = upper + withUnsafeBytes(of: UInt64(offset >> 4).bigEndian, Array.init)
    CCCryptorCreateWithMode(CCOperation(kCCDecrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES),
                            CCPadding(ccNoPadding), counter, key, kCCKeySizeAES128, nil, 0, 0,
                            CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
    CCCryptorUpdate(cryptor, skip, skip.count, &skip, skip.count, &moved)
    CCCryptorUpdate(cryptor, data.baseAddress, data.count, data.baseAddress, data.count, &moved)
    CCCryptorRelease(cryptor)
}
