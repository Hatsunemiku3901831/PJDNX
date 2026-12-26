import CArchive
import Foundation

package func discoverInbox(_ mods: URL, scratch: URL) throws -> [JSON] {
    try require(checkPlain(mods.path), "歌曲输入目录无效：\(mods.path)")
    let names = try FileManager.default.contentsOfDirectory(atPath: mods.path)
    var entries = [(String,URL)]()
    for name in names.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
        if [".DS_Store", ".gitkeep", "__MACOSX"].contains(name) || name.hasPrefix("._") { continue }
        let entry = mods.appendingPathComponent(name), suffix = entry.pathExtension.lowercased()
        let directory = try checkPlain(entry.path)
        if suffix == "dll" { throw try ModKitError(dllMessage([name], name)) }
        if directory {
            entries.append((name, entry))
        } else {
            try require(["zip", "7z", "rar"].contains(suffix), "\(name) 需要先解压成完整歌曲包目录")
            let folder = scratch.appendingPathComponent("archives/" + entry.deletingPathExtension().lastPathComponent)
            try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try readArchive(entry, to: folder, want: { !$0.lowercased().hasSuffix(".usm") })
            entries.append((name, folder))
        }
    }
    return try discoverPackages(entries)
}

@discardableResult
func readArchive(_ file: URL, to root: URL?, want: (String) -> Bool,
                 member: (Int) throws -> Void = { _ in }) throws -> [(name: String, bytes: Int)] {
    let input = try FileHandle(forReadingFrom: file)
    defer { try? input.close() }
    let data = try input.read(upToCount: 65536) ?? Data()
    let reader = archive_read_new()!
    defer { archive_read_free(reader) }
    var paths: [String]?
    if data.starts(with: [80,75]) {
        paths = try zipNames(input)
        archive_read_support_format_zip_seekable(reader)
        archive_read_set_format_option(reader, "zip", "mac-ext", nil)
    } else if data.starts(with: [0x37,0x7a,0xbc,0xaf,0x27,0x1c]) {
        archive_read_support_format_7zip(reader)
    } else if data.starts(with: [82,97,114,33,26,7,0]) {
        try require(data.count > 10 && data[10] & 1 == 0, "不支持 RAR4 分卷包")
        archive_read_support_format_rar(reader)
    } else if data.starts(with: [82,97,114,33,26,7,1,0]) {
        try checkRAR5Header(data)
        archive_read_support_format_rar5(reader)
    } else {
        throw ModKitError("无法识别压缩包 \(file.lastPathComponent)")
    }
    func readError() -> ModKitError {
        let detail = archive_error_string(reader).map { String(cString: $0) } ?? "读取失败"
        return ModKitError("\(file.lastPathComponent) \(detail)")
    }
    try input.seek(toOffset: 0)
    guard archive_read_open_fd(reader, input.fileDescriptor, 65536) == ARCHIVE_OK else { throw readError() }
    var index = 0, written = 0, entry: OpaquePointer?
    var files = [(name: String, bytes: Int)]()
    var block = [UInt8](repeating: 0, count: 65536)
    while true {
        let status = archive_read_next_header(reader, &entry)
        if status == ARCHIVE_EOF { break }
        guard let entry else { throw readError() }
        try require(archive_entry_is_encrypted(entry) == 0, "不支持加密包 \(file.lastPathComponent)")
        guard status == ARCHIVE_OK else { throw readError() }
        let name: String
        if let paths {
            try require(index < paths.count, "ZIP 中央目录与成员不符")
            name = paths[index]
        } else {
            guard let raw = archive_entry_pathname_utf8(entry) else { throw readError() }
            name = String(cString: raw)
        }
        index += 1
        let mode = archive_entry_filetype(entry)
        try require(mode != S_IFLNK && archive_entry_hardlink(entry) == nil, "不支持链接 \(name)")
        try require(mode == S_IFREG || mode == S_IFDIR, "不支持设备或特殊文件 \(name)")
        let directory = mode == S_IFDIR
        let trailing = directory && (name.hasSuffix("/") || name.hasSuffix("\\"))
        let relative = try safeRelative(trailing ? String(name.dropLast()) : name)
        if directory { continue }
        if !relative.hasPrefix("__MACOSX/") && want(relative) {
            files.append((relative, Int(archive_entry_size(entry))))
            if let root { try extract(relative, to: root) }
        }
        try member(written)
    }
    if let paths { try require(index == paths.count, "ZIP 中央目录与成员不符") }
    return files

    func extract(_ relative: String, to root: URL) throws {
        let target = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(target.path, O_WRONLY | O_CREAT | O_EXCL, 0o666)
        guard fd >= 0 else { throw ModKitError("\(relative): \(String(cString: strerror(errno)))") }
        let out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        while true {
            let length = archive_read_data(reader, &block, block.count)
            guard length >= 0 else { throw readError() }
            if length == 0 { break }
            try out.write(contentsOf: block[..<length])
            written += length
        }
        try out.close()
    }
}

func modRoots(_ names: [String]) -> [String] {
    var candidates = Set<String>()
    for name in names {
        let parts = name.split(separator: "/")
        guard let file = parts.last, file == "config.toml" || file == "pack.json" else { continue }
        if parts.dropLast().contains(where: { $0 == "__MACOSX" || $0.hasPrefix(".") }) { continue }
        candidates.insert(String(name.dropLast(file.count)))
    }
    var roots = [String]()
    for prefix in candidates.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) {
        if let parent = roots.last, prefix.hasPrefix(parent) { continue }
        roots.append(prefix)
    }
    return roots
}

// RAR may report a clean end after the first volume. Read the main header's
// volume flag before extraction. Only the low bits of each vint are needed.
private func checkRAR5Header(_ bytes: Data) throws {
    var offset = 12
    func field() throws -> UInt8 {
        let start = offset
        repeat {
            try require(offset < bytes.count, "RAR5 主头不完整")
            offset += 1
        } while bytes[offset-1] & 0x80 != 0
        return bytes[start] & 0x7f
    }
    _ = try field()
    let type = try field()
    try require(type != 4, "不支持 RAR5 加密包")
    let flags = try field()
    if flags & 1 != 0 { _ = try field() }
    try require(field() & 1 == 0, "不支持 RAR5 分卷包")
}
