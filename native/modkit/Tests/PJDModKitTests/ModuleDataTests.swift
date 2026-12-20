import Foundation
import Testing
@testable import PJDModKit

private func archive(_ entries: [(String, Data)], compressed: Bool = true) throws -> Data {
    let offset = 12 + entries.reduce(0) { $0 + $1.0.utf8.count + (compressed ? 13 : 9) }
    var header = Data((compressed ? "FArC" : "FArc").utf8), content = Data()
    func field(_ value: Int) {
        withUnsafeBytes(of: UInt32(value).bigEndian) { header.append(contentsOf: $0) }
    }
    field(offset - 8)
    field(1)
    for (name,raw) in entries {
        let packed = compressed ? try farcGzip(raw) : raw
        header.append(contentsOf: name.utf8)
        header.append(0)
        field(offset + content.count)
        field(packed.count)
        if compressed { field(raw.count) }
        content.append(packed)
    }
    return header + content
}

struct ModuleDataTests {
    @Test func readRequestedArchiveMembers() throws {
        let entries = [("a.txt",Data("a=1".utf8)),("b.txt",Data("b=2".utf8))]
        for compressed in [false, true] {
            let blob = try archive(entries,compressed:compressed)
            let all = try Dictionary(uniqueKeysWithValues: readFarc(blob))
            #expect(all == ["a.txt": entries[0].1, "b.txt": entries[1].1])
            let one = try Dictionary(uniqueKeysWithValues: readFarc(blob,members:["b.txt"]))
            #expect(one == ["a.txt": nil, "b.txt": entries[1].1])
        }
    }

    @Test func rejectUnsupportedAndTruncatedArchives() throws {
        let blob = try archive([("a.txt", Data("a=1".utf8))])
        for (data, message) in [(Data("FARC".utf8)+blob.dropFirst(4),"plain classic"),(blob.dropLast(),"member bounds")] {
            do {
                _ = try readFarc(data)
                Issue.record("accepted bad archive")
            } catch let error as ModKitError { #expect(error.message.contains(message)) }
        }
    }

    @Test func lookupFollowsItemNumber() throws {
        let fields = try properties(Data("cos.6.id=10\ncos.6.item.length=1\ncos.6.item.0=52\nitem.1.no=52\nitem.1.objset.0=face_alias\n".utf8))
        #expect(try costumeData(fields,11).isEmpty)
        let row = try costumeData(fields,10)[0]["items"].items[0]
        let expected: JSON = ["index": .int(1), "number": .int(52), "fields": ["no": .string("52"), "objset.0": .string("face_alias")]]
        #expect(try row.canonical() == expected.canonical())
        do {
            _ = try costumeData(fields + [("item.7.no","52")],10)
            Issue.record("accepted ambiguous item")
        } catch let error as ModKitError { #expect(error.message.contains("ambiguous item")) }
    }

    @Test func byteSortedTablesAndArchives() throws {
        let raw = "# prefix\n" + (0..<10).map { "item.\($0).no=\($0)\n" }.joined() + "item.length=10\n"
        func fixture(_ value: String) throws -> Data {
            try require(!value.utf8.contains { [0,10,13].contains($0) }, "invalid property field")
            var items = try properties(Data(raw.utf8)).dropLast().map { "\($0.0)=\($0.1)\n" }
            items.append("item.10.no=\(value)\n")
            items.sort { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            return Data(("# prefix\n" + items.joined() + "item.length=\(items.count)\n").utf8)
        }
        let merged = try fixture("87")
        #expect(merged.range(of: Data("item.10.".utf8))!.lowerBound < merged.range(of: Data("item.2.".utf8))!.lowerBound)
        let fields = try Dictionary(uniqueKeysWithValues: properties(merged))
        #expect(fields["item.length"] == "11")
        let payload = [("a.txt",merged),("b.txt",Data("untouched".utf8))]
        let actual = try Dictionary(uniqueKeysWithValues: readFarc(archive(payload)))
        #expect(actual == ["a.txt":merged,"b.txt":payload[1].1])
        #expect(throws: ModKitError.self) { try fixture("90\nnew=key") }
    }
}
