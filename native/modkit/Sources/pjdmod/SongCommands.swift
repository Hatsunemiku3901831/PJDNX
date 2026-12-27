import Foundation
import PJDModKit

extension JSON {
    var bindings: [String:Int] {
        get throws {
            try Dictionary(uniqueKeysWithValues: self["bindings"].pairs.map { ($0.0, try $0.1["costume"].integer) })
        }
    }

    func urls(_ key: String) throws -> [String:URL] {
        try self[key].fields.mapValues { URL(fileURLWithPath: $0) }
    }
}
