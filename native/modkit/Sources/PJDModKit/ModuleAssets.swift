import Foundation

func decimalCostume(_ text: String) -> Int? {
    var digits = ""
    for scalar in text.unicodeScalars {
        guard scalar.properties.numericType == .decimal else { return nil }
        digits += String(Int(scalar.properties.numericValue!))
    }
    return Int(digits)
}

extension JSON {
    package var costumes: [String:Int] {
        get throws {
            try Dictionary(uniqueKeysWithValues: pairs.map { ($0.0, try $0.1["costume"].integer) })
        }
    }
}

extension MergeInputs {
    func costumes(_ rom: URL) throws -> [String:Set<Int>] {
        let path = switchRoot + "chritm_prop.farc"
        let sources = try [
            Data(contentsOf: rom.appendingPathComponent(path)),
            Data(contentsOf: self.rom.appendingPathComponent("rom_ps4_patch/rom/chritm_prop.farc")),
            Data(contentsOf: self.rom.appendingPathComponent("rom_ps4_dlc/rom/mdata_chritm_prop.farc")),
        ]
        var known = [String:Set<Int>]()
        for source in sources {
            for (name, blob) in try readFarc(source) where name.hasSuffix("itm_tbl.txt") {
                let role = String(name.prefix(3)).uppercased()
                for (_, value) in try propertyRows(properties(blob!), "cos", "id") {
                    guard let id = Int(value) else { throw ModKitError("\(name): invalid COS \(value)") }
                    known[role, default: []].insert(id+1)
                }
            }
        }
        return known
    }
}
