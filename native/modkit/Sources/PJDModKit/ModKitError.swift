import CryptoKit
import Foundation
import zlib

package struct ModKitError: Error {
    package let message: String

    package init(_ message: String) {
        self.message = message
    }
}

package func version() -> [String: String] {
    let hash = SHA256.hash(data: Data(tablesJSON.utf8)).map { String(format: "%02x", $0) }.joined()
    return ["tables": hash, "zlib": String(cString: zlibVersion())]
}
