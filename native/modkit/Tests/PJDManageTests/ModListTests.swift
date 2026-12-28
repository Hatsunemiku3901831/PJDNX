import Foundation
import PJDManage
@testable import PJDModKit
import Testing

@Test func modList() throws {
    var list = ModList()
    let rows = (0..<200).map { index -> JSON in
        let songs = (0..<(index < 100 ? 4 : 3)).map { i -> JSON in
            ["title": .string("歌名\(index)-\(i)"), "original": .int(i), "status": .string("rejected"),
             "reason": .string("缺文件")]
        }
        return ["id": .string("\(index)"), "name": .string("名字\(index)"), "author": .string("作者\(index)"),
                "version": .string("1.0"), "imported": .string(""), "enabled": .bool(index != 0),
                "songs": .array(songs), "source": ["name": .string("zip")]]
    }
    let packs = try DeviceManagement(["packs": .array(rows), "pending": .bool(false), "bootError": .null,
                                      "pv": [:]]).packs
    let start = ContinuousClock.now
    let found = list.rows(packs, search: "歌名199-2")
    #expect(start.duration(to: .now) < .milliseconds(50))
    #expect(found.map(\.id) == ["199"])
    #expect(list.rows(packs, search: "名字198").map(\.id) == ["198"])
    #expect(list.rows(packs, search: "作者197").map(\.id) == ["197"])
    #expect(!list.canMove)
    list.kind = .resources
    #expect(list.canMove)
    list.order = [KeyPathComparator(\.title, order: .reverse)]
    #expect(!list.canMove)
    #expect(list.rows(Array(packs.prefix(2)), search: "").map(\.id) == ["1", "0"])
    list.status = .disabled
    #expect(list.rows(packs, search: "").map(\.id) == ["0"])
    list.status = .problems
    #expect(list.rows(packs, search: "名字198").map(\.id) == ["198"])
}
