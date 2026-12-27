import Foundation
import PJDModKit

extension JSON {
    func url(_ key: String) throws -> URL { try URL(fileURLWithPath: self[key].text) }
    func bytes(_ key: String) throws -> Data { try Data(contentsOf: url(key + "Path")) }

    func parts(_ key: String) throws -> [Data] {
        try self[key + "Path"].items.map { try Data(contentsOf: URL(fileURLWithPath: $0.text)) }
    }
}
