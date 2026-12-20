import Foundation
import TOMLDecoder

package func toml(_ data: Data) throws -> JSON {
    let bytes = data.starts(with: [0xef, 0xbb, 0xbf]) ? data.dropFirst(3) : data
    do {
        let table = try TOMLTable(source: bytes)
        return try tomlObject(table, Dictionary(table))
    } catch let error as TOMLError {
        throw ModKitError(String(describing: error))
    }
}

// Keep TOML's key order for the string representation of table-valued identities.
private func tomlObject(_ table: TOMLTable, _ values: [String: Any]) throws -> JSON {
    try .object(table.keys.map { key in
        (key, try tomlValue(values[key]!, table: table.table(forKey: key), array: table.array(forKey: key)))
    })
}

private func tomlValue(_ value: Any, table: @autoclosure () throws -> TOMLTable,
                       array: @autoclosure () throws -> TOMLArray) throws -> JSON {
    switch value {
    case let s as String: return .string(s)
    case let b as Bool: return .bool(b)
    case let i as Int64: return .int(Int(i))
    case let f as Double: return .float(f)
    case let items as [Any]:
        let list = try array()
        return try .array(items.enumerated().map { i, item in
            try tomlValue(item, table: list.table(atIndex: i), array: list.array(atIndex: i))
        })
    case let values as [String: Any]: return try tomlObject(table(), values)
    default: throw ModKitError("unsupported TOML value: \(value)")
    }
}
