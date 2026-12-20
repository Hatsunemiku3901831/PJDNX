import Foundation
import TOMLDecoder

package func toml(_ data: Data) throws -> JSON {
    let bytes = data.starts(with: [0xef, 0xbb, 0xbf]) ? data.dropFirst(3) : data
    do {
        let table = try TOMLTable(source: bytes)
        return try tomlValue(Dictionary(table))
    } catch let error as TOMLError {
        throw ModKitError(String(describing: error))
    }
}

private func tomlValue(_ value: Any) throws -> JSON {
    switch value {
    case let s as String: return .string(s)
    case let b as Bool: return .bool(b)
    case let i as Int64: return .int(Int(i))
    case let f as Double: return .float(f)
    case let items as [Any]: return try .array(items.map(tomlValue))
    case let table as [String: Any]: return try .object(table.map { ($0.key, try tomlValue($0.value)) })
    default: throw ModKitError("unsupported TOML value: \(value)")
    }
}
