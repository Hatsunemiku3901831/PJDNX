import Foundation
private let numberPattern = #/-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?/#

package enum JSON: ExpressibleByDictionaryLiteral {
    case object([(String, JSON)])
    case array([JSON])
    case string(String)
    case int(Int)
    case float(Double)
    case bool(Bool)
    case null

    package init(dictionaryLiteral elements: (String, JSON)...) {
        self = .object(elements)
    }

    package subscript(key: String) -> JSON {
        get throws {
            guard case .object(let entries) = self,
                  let pair = entries.first(where: { $0.0.utf8.elementsEqual(key.utf8) })
            else { throw ModKitError("missing key \(key)") }
            return pair.1
        }
    }

    package var text: String {
        get throws {
            guard case .string(let s) = self else { throw ModKitError("expected string") }
            return s
        }
    }

    package func canonical() throws -> Data {
        var bytes = Data()
        try write(to: &bytes)
        return bytes
    }

    package func save(_ path: String) throws {
        var bytes = try canonical()
        bytes.append(10)
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url, options: .atomic)
    }

    private func write(to bytes: inout Data) throws {
        switch self {
        case .object(let pairs):
            bytes.append(123)
            let sorted = pairs.sorted { $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }
            for (index, pair) in sorted.enumerated() {
                if index != 0 { bytes.append(44) }
                Self.quote(pair.0, to: &bytes)
                bytes.append(58)
                try pair.1.write(to: &bytes)
            }
            bytes.append(125)
        case .array(let values):
            bytes.append(91)
            for (i, value) in values.enumerated() {
                if i != 0 { bytes.append(44) }
                try value.write(to: &bytes)
            }
            bytes.append(93)
        case .string(let s): Self.quote(s, to: &bytes)
        case .int(let n): bytes.append(contentsOf: String(n).utf8)
        case .float(let n):
            guard n.isFinite else { throw ModKitError("Out of range float values are not JSON compliant") }
            bytes.append(contentsOf: pythonString.utf8)
        case .bool(let b): bytes.append(contentsOf: String(b).utf8)
        case .null: bytes.append(contentsOf: "null".utf8)
        }
    }

    private static func quote(_ string: String, to bytes: inout Data) {
        bytes.append(34)
        for c in string.utf8 {
            switch c {
            case 34, 92: bytes.append(92); bytes.append(c)
            case 8: bytes.append(contentsOf: "\\b".utf8)
            case 9: bytes.append(contentsOf: "\\t".utf8)
            case 10: bytes.append(contentsOf: "\\n".utf8)
            case 12: bytes.append(contentsOf: "\\f".utf8)
            case 13: bytes.append(contentsOf: "\\r".utf8)
            case 0..<32: bytes.append(contentsOf: String(format: "\\u%04x", c).utf8)
            default: bytes.append(c)
            }
        }
        bytes.append(34)
    }

    package static func read(_ path: String) throws -> JSON {
        let url = URL(fileURLWithPath: path)
        return try parse(Data(contentsOf: url), name: url.lastPathComponent)
    }

    package static func parse(_ data: Data, name: String) throws -> JSON {
        var parser = JSONReader(bytes: Array(data), name: name)
        let result = try parser.value()
        parser.space()
        guard parser.index == data.count else { throw parser.invalid }
        return result
    }
}

private struct JSONReader {
    let bytes: [UInt8]
    let name: String
    var index = 0
    var invalid: ModKitError { ModKitError("\(name): invalid JSON at byte \(index)") }
    var current: UInt8? { index < bytes.count ? bytes[index] : nil }

    mutating func space() {
        while let c = current, c == 32 || c == 9 || c == 10 || c == 13 { index += 1 }
    }

    mutating func take(_ c: UInt8) -> Bool {
        guard current == c else { return false }
        index += 1
        return true
    }

    mutating func value() throws -> JSON {
        space()
        switch current {
        case 123: return try object()
        case 91:
            index += 1
            space()
            var values: [JSON] = []
            if take(93) { return .array([]) }
            repeat {
                values.append(try value())
                space()
            } while take(44)
            guard take(93) else { throw invalid }
            return .array(values)
        case 34: return try .string(string())
        default:
            let start = index
            while let c = current, ![9, 10, 13, 32, 44, 93, 125].contains(c) { index += 1 }
            let token = String(decoding: bytes[start..<index], as: UTF8.self)
            switch token {
            case "null": return .null
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "NaN", "Infinity", "-Infinity": throw ModKitError("invalid JSON: \(token)")
            default:
                guard token.wholeMatch(of: numberPattern) != nil
                else { throw invalid }
                if token.contains(where: { ".eE".contains($0) }) { return .float(Double(token)!) }
                guard let n = Int(token) else { throw ModKitError("\(name): integer out of range: \(token)") }
                return .int(n)
            }
        }
    }

    mutating func object() throws -> JSON {
        index += 1
        space()
        var entries: [(String, JSON)] = []
        var keys = Set<[UInt8]>()
        if take(125) { return [:] }
        repeat {
            space()
            let key = try string()
            space()
            guard take(58) else { throw invalid }
            let item = try value()
            guard keys.insert(Array(key.utf8)).inserted else {
                throw ModKitError("\(name): duplicate JSON key \(key)")
            }
            entries.append((key, item))
            space()
        } while take(44)
        guard take(125) else { throw invalid }
        return .object(entries)
    }

    mutating func string() throws -> String {
        let start = index
        guard take(34) else { throw invalid }
        while let c = current {
            index += 1
            if c == 34 {
                guard let s = try? JSONDecoder().decode(String.self, from: Data(bytes[start..<index])) else {
                    throw invalid
                }
                return s
            }
            if c == 92 { index += 1 }
        }
        throw invalid
    }
}

let tablesJSON = ["v524288": tables524288, "v589824": tables589824]
let gamePackage = ProcessInfo.processInfo.environment["PJD_PACKAGE"] ?? "v589824"
package let tables = try! JSON.parse(Data(tablesJSON[gamePackage]!.utf8), name: "tables")

extension JSON {
    package var integer: Int {
        get throws {
            guard case .int(let n) = self else { throw ModKitError("expected integer") }
            return n
        }
    }

    package var boolean: Bool {
        get throws {
            guard case .bool(let b) = self else { throw ModKitError("expected boolean") }
            return b
        }
    }

    package var items: [JSON] {
        get throws {
            guard case .array(let a) = self else { throw ModKitError("expected array") }
            return a
        }
    }

    package var pairs: [(String, JSON)] {
        get throws {
            guard case .object(let fields) = self else { throw ModKitError("expected object") }
            return fields
        }
    }

    package var fields: [String: String] {
        get throws { try Dictionary(uniqueKeysWithValues: pairs.map { ($0.0, try $0.1.text) }) }
    }
}

extension JSON {
    package func get(_ key: String) -> JSON? {
        guard case .object(let pairs) = self else { return nil }
        return pairs.first { $0.0.utf8.elementsEqual(key.utf8) }?.1
    }

    package var strings: [String] {
        get throws { try items.map { try $0.text } }
    }

    package static func strings(_ values: [String]) -> JSON { .array(values.map(JSON.string)) }

    package static func fields(_ values: [String: String]) -> JSON {
        .object(values.map { ($0.key, .string($0.value)) })
    }

    var truth: Bool {
        switch self {
        case .bool(let value): return value
        case .null: return false
        case .int(let n): return n != 0
        case .float(let n): return n != 0
        case .string(let s): return !s.isEmpty
        case .array(let a): return !a.isEmpty
        case .object(let pairs): return !pairs.isEmpty
        }
    }

    package var pythonString: String {
        switch self {
        case .string(let s): return s
        case .int(let n): return String(n)
        case .float(let n):
            let text = String(n)
            return text.hasSuffix("e+15") ? String(format: "%.1f", n) : text
        case .bool(let b): return b ? "True" : "False"
        case .null: return "None"
        case .array(let a): return "[" + a.map(\.pythonRepr).joined(separator: ", ") + "]"
        case .object(let pairs):
            return "{" + pairs.map { repr($0.0) + ": " + $0.1.pythonRepr }.joined(separator: ", ") + "}"
        }
    }

    var pythonRepr: String {
        if case .string(let s) = self { return repr(s) }
        return pythonString
    }
}
