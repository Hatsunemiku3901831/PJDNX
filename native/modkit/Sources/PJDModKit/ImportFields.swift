import Foundation

private let repairs = try! tables["import"]
private let dingzhen = try! repairs["DINGZHEN"].text
let doatz = try! repairs["DOATZ"].text

extension DMLSong {
    func imported(_ bindings: [String:Int]) throws -> (Data, Properties, [String:URL], [JSON]) {
        let (data, names, changes) = try reviewedFields()
        let (part, refs) = try extractSong(data, pv, pv, source: pid, bindings: bindings)
        let parsed = try parsePV(part, pid)
        let song = parsed.songs[pv]!
        var files = [String:URL]()
        for (source, dest) in refs.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) })
            where dest != song["movie_file_name"] {
            files[dest] = try resolve(roots, names[dest] ?? source)
        }
        if let expected = try repair("CHARTS") {
            guard let ref = song["difficulty.extreme.0.script_file_name"], let chart = files[ref],
                  try digest(chart.path) == expected.text else {
                throw ModKitError("\(pid): 歌词或场景对应的谱面版本已变更")
            }
        }
        if sourceHash == doatz, pv == 3339, let track = song["another_song.1.song_file_name"], track.hasSuffix("_shikiura.ogg") {
            try require(digest(files[track]!.path) == repairs["SHIKIURA"].text, "\(pid): 未核验的式浦。另唱文件")
        }
        let art = sourceHash == doatz ? "rom/2D" : "rom/2d"
        files["cover"] = try resolve(roots, "\(art)/spr_sel_pv\(String(format: "%03d", pv)).farc")
        files["thumbs"] = try resolve(roots, "\(art)/spr_sel_pvtmb.farc")
        return (part, uniqueKeys(parsed.rows).map { ($0,song[$0]!) }, files, changes)
    }

    private func repair(_ table: String) throws -> JSON? {
        for row in try repairs[table].items {
            let fields = try row.items
            if try fields[0].text == sourceHash, try fields[1].integer == pv { return fields[2] }
        }
        return nil
    }

    private func reviewedFields() throws -> (Data, [String:String], [JSON]) {
        var data = fragment, changes = [JSON](), names = [String:String]()
        let prefix = try pvName(pv) + "."
        func change(_ key: String, _ value: String?, _ reason: String, newKey: String? = nil) throws {
            let original = song[key], target = newKey ?? key
            let row = value.map { Data("\(prefix)\(target)=\($0)\r\n".utf8) } ?? Data()
            if let original {
                let before = Data("\(prefix)\(key)=\(original)\r\n".utf8)
                guard let range = data.range(of: before), data[range.upperBound...].range(of: before) == nil else {
                    throw ModKitError("\(pid): 字段与记录不符 \(key)")
                }
                data.replaceSubrange(range, with: row)
            } else { data.append(row) }
            changes.append(["key": .string(key), "before": original.map(JSON.string) ?? .null,
                            "target": .string(target), "after": value.map(JSON.string) ?? .null,
                            "reason": .string(reason)])
        }
        let track = "another_song.1.song_file_name"
        if sourceHash == dingzhen && pv == 7867 {
            let parts = song["lyric_en.062"]!.components(separatedBy: prefix + "motion.01=")
            try change("lyric_en.062", parts[0], "拆开误连的英文歌词和动作声明")
            try change("motion.01", parts[1], "还原同一行中的原动作声明")
        } else if sourceHash == doatz {
            switch pv {
            case 3339:
                if try existingFile(roots, song[track]!).isEmpty {
                    try change(track, "rom/sound/song/pv_3339_shikiura.ogg", "式浦。Self Cover 与包内 OGG 标题对应")
                }
            case 3355:
                try change("disp2d.set_name", nil, "无对应 AET 及谱面调用，静态封面模式不加载该场景")
            case 3360:
                let source = song[track]!
                names[source.lowercased()] = source
                try change(track, source.lowercased(), "保留原件大小写读取，导出统一小写路径")
            case 3365:
                for key in keys where key.hasPrefix("difficulty.extreme.1.") {
                    try change(key, song[key], "唯一的 Extra Extreme 移至首个表项，保留版次 1",
                               newKey: key.replacingOccurrences(of: "extreme.1.", with: "extreme.0."))
                }
                try change("difficulty.extreme.length", "1", "仅有一份完整谱面声明")
            case 3384:
                try change("movie_file_name", "rom/movie/pv_3384.mp4", "静态背景使用本曲封面，原声明指向 PV3284")
            default: break
            }
        }
        if let blanks = try repair("BLANKS") {
            for index in try blanks.items {
                try change(String(format: "lyric.%03d", index.integer), "\u{200b}", "谱面引用缺失歌词，按授权使用透明零宽字形留白")
            }
        }
        return (data, names, changes)
    }
}

func doatzRectangles(_ path: URL, _ folder: URL) throws -> URL {
    let raw = try Data(contentsOf: path)
    let (member, data) = try farcUnpack(raw)
    var payload = data
    let h = try data.words(0,8)
    try require(h[2] == 2 && h[3] == 3, "\(member) 封面布局不符")
    var pv = member[...]
    if pv.hasPrefix("spr_sel_pv") { pv = pv.dropFirst("spr_sel_pv".count) }
    if pv.hasSuffix(".bin") { pv = pv.dropLast(4) }
    for (i,kind) in ["BG","JK","LOGO"].enumerated() {
        let offset = try data.word(h[6]+4*i)
        let old = try data.ascii(offset)
        let prefix = "SONG_\(kind)", canonical = prefix + pv
        try require(old.hasPrefix(prefix) && old.dropFirst(prefix.count).wholeMatch(of: #/[0-9]{4}/#) != nil &&
                    old.count == canonical.count, "\(member) 未知精灵 \(old)")
        payload.replaceSubrange(offset..<(offset+old.utf8.count), with: canonical.utf8)
        let pos = h[4] + 40*i
        let b = try SpriteBounds(data, at: pos)
        try require(b.texture < h[2], "\(member) 无效纹理索引")
        let base = try h[1] + data.word(h[1]+12+4*b.texture)
        let level = try base + data.word(base+12)
        let tw = try data.word(level+4), th = try data.word(level+8)
        var x = b.x, y = b.y
        if i == 2 && x == 2 && y == 2 && b.width == 800 && b.height == 360 && tw == 800 && th == 360 {
            try require(sha256(raw) == repairs["LOGO"].text, "未核准的整幅 Logo")
            x = 0
            y = 0
        }
        try require(b.width > 0 && b.width <= Double(tw)-x && b.height > 0 && b.height <= Double(th)-y,
                    "\(member) 选图矩形越界")
        let values = b.normalized(x,y,tw,th) + [x,y,b.width,b.height]
        payload.put(pos+8,values.map { Int(Float($0).bitPattern) })
    }
    if payload == data { return path }
    let output = folder.appendingPathComponent(path.lastPathComponent)
    try farcPack(member,payload).write(to: output)
    return output
}
