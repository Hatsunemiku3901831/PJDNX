import Foundation
import PJDModKit
import zlib

@_cdecl("pjd_modkit_version")
public func pjdModKitVersion() -> NSString {
    "\(tablesDigest) zlib \(String(cString: zlibVersion()))" as NSString
}
