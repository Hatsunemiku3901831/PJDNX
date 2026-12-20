import CryptoKit
import Foundation

package func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

package func digest(_ path: String) throws -> String {
    let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    defer { try? file.close() }
    var hash = SHA256()
    while let chunk = try file.read(upToCount: 1024 * 1024) {
        hash.update(data: chunk)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

package func fingerprint(_ value: JSON) throws -> String {
    try sha256(value.canonical())
}

@discardableResult
package func checkPlain(_ path: String) throws -> Bool {
    var info = stat()
    guard lstat(path, &info) == 0 else { throw ModKitError("\(path): \(String(cString: strerror(errno)))") }
    let kind = info.st_mode & S_IFMT
    guard kind == S_IFREG || kind == S_IFDIR else {
        throw ModKitError("symlink, junction or special file: \(path)")
    }
    return kind == S_IFDIR
}

package func inventory(_ root: String) throws -> [String] {
    guard try checkPlain(root) else { throw ModKitError("directory expected: \(root)") }
    var files = [String]()
    func walk(_ dir: String, _ prefix: String) throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: dir) {
            let path = (dir as NSString).appendingPathComponent(name)
            if try checkPlain(path) {
                try walk(path, prefix + name + "/")
            } else {
                files.append(prefix + name)
            }
        }
    }
    try walk(root, "")
    return files.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
}

package func record(_ path: String) throws -> JSON {
    let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
    return ["bytes": .int(bytes.count), "sha256": .string(sha256(bytes))]
}

package func payloadFiles(_ root: String) throws -> JSON {
    try .object(inventory(root).filter { $0 != "manifest.json" }.map {
        ($0, try record((root as NSString).appendingPathComponent($0)))
    })
}

package func safeRelative(_ path: String) throws -> String {
    let normalized = path.replacingOccurrences(of: "\\", with: "/")
    for part in normalized.utf8.split(separator: 47, omittingEmptySubsequences: false) {
        if part.isEmpty || part.elementsEqual([46]) || part.elementsEqual([46,46]) || part.contains(58) || part.contains(0) {
            throw ModKitError("unsafe relative path \(repr(path))")
        }
    }
    return normalized
}

package func checkedFile(_ root: String, _ relative: String) throws -> String {
    var path = root
    for part in try safeRelative(relative).components(separatedBy: "/") {
        path = (path as NSString).appendingPathComponent(part)
        var info = stat()
        if lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK {
            throw ModKitError("linked input \(path)")
        }
    }
    return path
}

package var tablesDigest: String { sha256(Data(tablesJSON.utf8)) }
