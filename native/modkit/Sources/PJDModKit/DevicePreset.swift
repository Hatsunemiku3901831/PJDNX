import Foundation

extension MergeInputs {
    package func devicePreset(_ out: URL) throws -> String {
        let selection: JSON = ["preset": .string("eden144"), "parent": .string(edenManifest), "packs": .array([])]
        var product = try baseProduct(selection, bindings: [:], labels: [:])
        let mod = out.appendingPathComponent("MOD")
        let db = try SpriteDB(Data(contentsOf: product.rom.appendingPathComponent(spritePath)))
        let patch = try [spritePath: db.wideSerialized()]
        try writeContent(mod, product: product, patch: patch, media: [:])
        try finishProduct(mod, product: &product, selection: selection, patch: patch, wide: true)
        let manifest = try digest(mod.appendingPathComponent("manifest.json").path)
        _ = try validateOutput(mod, expected: manifest, profile: profile)
        let art = try checkExtension(mod.appendingPathComponent("romfs"), slots: [], wide: true, fromJP: false, previews: 0)
        try require(art["entries"].integer == tables["eden_entries"].integer, "spr_db.bin 与 EDAN 144 首衣装母版布局不符")
        return manifest
    }
}

extension SpriteDB {
    func wideSerialized() throws -> Data {
        try SpriteDB(groups, wideRows(rows)).serialized()
    }
}
