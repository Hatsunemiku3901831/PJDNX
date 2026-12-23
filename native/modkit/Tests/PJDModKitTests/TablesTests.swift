import Foundation
import Testing
@testable import PJDModKit

struct TablesTests {
    @Test func format() throws {
        for text in tablesJSON.values {
            let tables = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            #expect(tables?["format"] as? String == "pjdios-tables/1")
        }
    }
}
