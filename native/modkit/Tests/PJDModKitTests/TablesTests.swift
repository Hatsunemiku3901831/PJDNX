import Foundation
import Testing
@testable import PJDModKit

struct TablesTests {
    @Test func format() throws {
        let tables = try JSONSerialization.jsonObject(with: Data(tablesJSON.utf8)) as? [String: Any]
        #expect(tables?["format"] as? String == "pjdios-tables/1")
    }
}
