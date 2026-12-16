import Foundation

// MARK: - Модель тегов

struct TrackTags: Equatable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var genre: String = ""
    var year: String = ""
    var trackNumber: String = ""
    var comment: String = ""

    func trimmed() -> TrackTags {
        TrackTags(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
            album: album.trimmingCharacters(in: .whitespacesAndNewlines),
            genre: genre.trimmingCharacters(in: .whitespacesAndNewlines),
            year: year.trimmingCharacters(in: .whitespacesAndNewlines),
            trackNumber: trackNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            comment: comment.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

enum TagIOError: LocalizedError {
    case unsupported(String)
    case invalidFile(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let ext):
            return "Запись тегов для формата \(ext) не поддерживается.\nПоддерживаются: MP3, M4A/MP4, FLAC, WAV, AIFF."
        case .invalidFile(let reason):
            return "Файл повреждён или имеет неожиданную структуру: \(reason)"
        case .writeFailed(let reason):
            return reason
        }
    }
}

// MARK: - Низкоуровневые помощники

private func be32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
    guard offset >= 0, offset + 4 <= bytes.count else { return nil }
    return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
        | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
}

private func le32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
    guard offset >= 0, offset + 4 <= bytes.count else { return nil }
    return UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
        | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
}

private func be64(_ bytes: [UInt8], _ offset: Int) -> UInt64? {
    guard let hi = be32(bytes, offset), let lo = be32(bytes, offset + 4) else { return nil }
    return (UInt64(hi) << 32) | UInt64(lo)
}

private func packBE32(_ value: UInt32) -> [UInt8] {
    [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF),
     UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
}

private func packBE16(_ value: UInt16) -> [UInt8] {
    [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
}

private func packLE32(_ value: UInt32) -> [UInt8] {
    [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF),
     UInt8((value >> 16) & 0xFF), UInt8((value >> 24) & 0xFF)]
}

private func syncsafeValue(_ bytes: [UInt8], _ offset: Int) -> Int? {
    guard offset >= 0, offset + 4 <= bytes.count else { return nil }
    guard bytes[offset] < 0x80, bytes[offset + 1] < 0x80,
          bytes[offset + 2] < 0x80, bytes[offset + 3] < 0x80 else { return nil }
    return (Int(bytes[offset]) << 21) | (Int(bytes[offset + 1]) << 14)
        | (Int(bytes[offset + 2]) << 7) | Int(bytes[offset + 3])
}

private func packSyncsafe(_ value: Int) -> [UInt8] {
    let v = max(0, value)
    return [UInt8((v >> 21) & 0x7F), UInt8((v >> 14) & 0x7F),
            UInt8((v >> 7) & 0x7F), UInt8(v & 0x7F)]
}

private func fourCC(_ string: String) -> [UInt8] {
    var result: [UInt8] = []
    for scalar in string.unicodeScalars {
        result.append(UInt8(truncatingIfNeeded: scalar.value))
    }
    while result.count < 4 { result.append(0x20) }
    return Array(result.prefix(4))
}

private func fourCCString(_ bytes: [UInt8]) -> String {
    String(bytes: bytes, encoding: .isoLatin1) ?? ""
}

// MARK: - ID3v2

enum ID3Tag {
    static func build(_ tags: TrackTags) -> [UInt8] {
        var frames: [UInt8] = []

        func addText(_ id: String, _ value: String) {
            guard !value.isEmpty else { return }
            let payload: [UInt8] = [0x01] + utf16WithBOM(value)
            frames += makeFrame(id, payload)
        }

        addText("TIT2", tags.title)
        addText("TPE1", tags.artist)
        addText("TALB", tags.album)
        addText("TCON", tags.genre)
        addText("TYER", tags.year)
        addText("TRCK", tags.trackNumber)

        if !tags.comment.isEmpty {
            // encoding + language + short description (terminated) + text
            var payload: [UInt8] = [0x01]
            payload += Array("eng".utf8)
            payload += utf16WithBOM("") + [0x00, 0x00]
            payload += utf16WithBOM(tags.comment)
            frames += makeFrame("COMM", payload)
        }

        guard !frames.isEmpty else { return [] }
        let header: [UInt8] = [0x49, 0x44, 0x33, 0x03, 0x00, 0x00] + packSyncsafe(frames.count)
        return header + frames
    }

    private static func utf16WithBOM(_ string: String) -> [UInt8] {
        var bytes: [UInt8] = [0xFF, 0xFE]
        for unit in string.utf16 {
            bytes.append(UInt8(unit & 0xFF))
            bytes.append(UInt8(unit >> 8))
        }
        return bytes
    }

    private static func makeFrame(_ id: String, _ payload: [UInt8]) -> [UInt8] {
        var frame = Array(id.utf8.prefix(4))
        while frame.count < 4 { frame.append(0x20) }
        frame += packBE32(UInt32(payload.count))
        frame += [0x00, 0x00]
        frame += payload
        return frame
    }

    static func parse(_ bytes: [UInt8]) -> TrackTags? {
        guard bytes.count >= 10,
              bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else { return nil }
        let version = Int(bytes[3])
        guard version == 2 || version == 3 || version == 4 else { return nil }
        let flags = bytes[5]
        guard let size = syncsafeValue(bytes, 6) else { return nil }
        var pos = 10
        if flags & 0x40 != 0 {
            // extended header
            if version == 3, let extSize = be32(bytes, pos) {
                pos += 4 + Int(extSize)
            } else if version == 4, let extSize = syncsafeValue(bytes, pos) {
                pos += Int(extSize)
            }
        }
        let end = min(bytes.count, 10 + size)

        var tags = TrackTags()
        var found = false

        while pos < end {
            if version == 2 {
                guard pos + 6 <= end else { break }
                let id = String(bytes: bytes[pos..<(pos + 3)], encoding: .isoLatin1) ?? ""
                if id.trimmingCharacters(in: .whitespaces).isEmpty { break }
                let frameSize = (Int(bytes[pos + 3]) << 16) | (Int(bytes[pos + 4]) << 8) | Int(bytes[pos + 5])
                guard frameSize >= 0, pos + 6 + frameSize <= end else { break }
                let payload = Array(bytes[(pos + 6)..<(pos + 6 + frameSize)])
                applyFrame(id, payload: payload, version: version, to: &tags, found: &found)
                pos += 6 + frameSize
            } else {
                guard pos + 10 <= end else { break }
                let id = String(bytes: bytes[pos..<(pos + 4)], encoding: .isoLatin1) ?? ""
                if id.trimmingCharacters(in: .whitespaces).isEmpty { break }
                let frameSize: Int?
                if version == 4 {
                    frameSize = syncsafeValue(bytes, pos + 4)
                } else {
                    frameSize = be32(bytes, pos + 4).map { Int($0) }
                }
                guard let fs = frameSize, fs >= 0, pos + 10 + fs <= end else { break }
                let payload = Array(bytes[(pos + 10)..<(pos + 10 + fs)])
                applyFrame(id, payload: payload, version: version, to: &tags, found: &found)
                pos += 10 + fs
            }
        }
        return found ? tags : nil
    }

    private static func applyFrame(_ id: String, payload: [UInt8], version: Int,
                                   to tags: inout TrackTags, found: inout Bool) {
        switch id {
        case "TIT2", "TT2":
            let text = decodeText(payload)
            if tags.title.isEmpty { tags.title = text; found = true }
        case "TPE1", "TP1":
            let text = decodeText(payload)
            if tags.artist.isEmpty { tags.artist = text; found = true }
        case "TALB", "TAL":
            let text = decodeText(payload)
            if tags.album.isEmpty { tags.album = text; found = true }
        case "TCON", "TCO":
            let text = decodeText(payload)
            if tags.genre.isEmpty { tags.genre = text; found = true }
        case "TYER", "TYE", "TDRC":
            let text = decodeText(payload)
            if tags.year.isEmpty {
                tags.year = String(text.filter { $0.isNumber }.prefix(4)).isEmpty ? text : String(text.filter { $0.isNumber }.prefix(4))
                found = true
            }
        case "TRCK", "TRK":
            let text = decodeText(payload)
            if tags.trackNumber.isEmpty { tags.trackNumber = text; found = true }
        case "COMM", "COM":
            let text = decodeComment(payload)
            if tags.comment.isEmpty, !text.isEmpty { tags.comment = text; found = true }
        default:
            break
        }
    }

    private static func decodeText(_ payload: [UInt8]) -> String {
        guard let enc = payload.first else { return "" }
        return clean(decode(enc, Array(payload.dropFirst())))
    }

    private static func decodeComment(_ payload: [UInt8]) -> String {
        guard payload.count >= 5, let enc = payload.first else { return "" }
        var pos = 4 // encoding + language
        if enc == 0 || enc == 3 {
            while pos < payload.count && payload[pos] != 0 { pos += 1 }
            pos += 1
        } else {
            while pos + 1 < payload.count {
                if payload[pos] == 0 && payload[pos + 1] == 0 { pos += 2; break }
                pos += 2
            }
        }
        guard pos < payload.count else { return "" }
        return clean(decode(enc, Array(payload[pos...])))
    }

    private static func decode(_ enc: UInt8, _ bytes: [UInt8]) -> String {
        switch enc {
        case 0:
            return String(bytes: bytes, encoding: .isoLatin1) ?? ""
        case 3:
            return String(bytes: bytes, encoding: .utf8) ?? ""
        default:
            var body = bytes
            if body.count >= 2, body[0] == 0xFF, body[1] == 0xFE {
                body.removeFirst(2)
                return String(bytes: body, encoding: .utf16LittleEndian) ?? ""
            }
            if body.count >= 2, body[0] == 0xFE, body[1] == 0xFF {
                body.removeFirst(2)
                return String(bytes: body, encoding: .utf16BigEndian) ?? ""
            }
            if enc == 2 {
                return String(bytes: body, encoding: .utf16BigEndian) ?? ""
            }
            return String(bytes: body, encoding: .utf16LittleEndian) ?? ""
        }
    }

    private static func clean(_ string: String) -> String {
        string.replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Запись и чтение тегов

enum TagIO {
    static let supportedExtensions: Set<String> = [
        "mp3", "m4a", "m4b", "mp4", "flac", "wav", "wave", "aif", "aiff", "aifc"
    ]

    static func isWritable(_ url: URL) -> Bool {
        supportedExtensions.contains(url.pathExtension.lowercased())
    }

    static func write(_ inputTags: TrackTags, to url: URL) throws {
        let tags = inputTags.trimmed()
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else {
            throw TagIOError.unsupported(ext.isEmpty ? "без расширения" : ext.uppercased())
        }
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw TagIOError.invalidFile("не удалось прочитать файл")
        }
        let source = [UInt8](data)
        let result: [UInt8]
        switch ext {
        case "mp3":
            result = try writeMP3(tags, source)
        case "m4a", "m4b", "mp4":
            result = try writeMP4(tags, source)
        case "flac":
            result = try writeFLAC(tags, source)
        case "wav", "wave":
            result = try writeRIFF(tags, source)
        case "aif", "aiff", "aifc":
            result = try writeAIFF(tags, source)
        default:
            throw TagIOError.unsupported(ext.uppercased())
        }
        try Data(result).write(to: url, options: .atomic)
    }

    // MARK: MP3

    private static func writeMP3(_ tags: TrackTags, _ input: [UInt8]) throws -> [UInt8] {
        guard input.count > 4 else { throw TagIOError.invalidFile("слишком маленький файл") }
        var audioStart = 0
        if input[0] == 0x49, input[1] == 0x44, input[2] == 0x33,
           let tagSize = syncsafeValue(input, 6) {
            let footer = (input[5] & 0x10) != 0 ? 10 : 0
            let total = 10 + tagSize + footer
            if total <= input.count {
                audioStart = total
            }
        }
        var audioEnd = input.count
        if audioEnd - audioStart >= 128 {
            let tail = audioEnd - 128
            if input[tail] == 0x54, input[tail + 1] == 0x41, input[tail + 2] == 0x47 {
                audioEnd = tail
            }
        }
        let tag = ID3Tag.build(tags)
        return tag + Array(input[audioStart..<audioEnd])
    }

    // MARK: MP4 / M4A

    private struct MP4Box {
        let type: String
        let start: Int
        let raw: [UInt8]
        let payload: [UInt8]
    }

    private static func parseMP4Boxes(_ bytes: [UInt8], baseOffset: Int = 0) -> [MP4Box]? {
        var boxes: [MP4Box] = []
        var i = 0
        while i < bytes.count {
            guard i + 8 <= bytes.count else { return nil }
            let size32 = be32(bytes, i) ?? 0
            var size = Int(size32)
            var headerSize = 8
            if size == 1 {
                guard i + 16 <= bytes.count, let large = be64(bytes, i + 8) else { return nil }
                guard large <= UInt64(Int.max) else { return nil }
                size = Int(large)
                headerSize = 16
            } else if size == 0 {
                size = bytes.count - i
            }
            guard size >= headerSize, i + size <= bytes.count else { return nil }
            let type = fourCCString(Array(bytes[(i + 4)..<(i + 8)]))
            let raw = Array(bytes[i..<(i + size)])
            let payload = Array(bytes[(i + headerSize)..<(i + size)])
            boxes.append(MP4Box(type: type, start: baseOffset + i, raw: raw, payload: payload))
            i += size
        }
        return i == bytes.count ? boxes : nil
    }

    private static func makeMP4Box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        let total = payload.count + 8
        if total <= Int(UInt32.max) {
            return packBE32(UInt32(total)) + fourCC(type) + payload
        }
        let large = UInt64(total + 8)
        var out: [UInt8] = packBE32(1) + fourCC(type)
        out += packBE32(UInt32(large >> 32)) + packBE32(UInt32(large & 0xFFFF_FFFF))
        out += payload
        return out
    }

    private static func writeMP4(_ tags: TrackTags, _ input: [UInt8]) throws -> [UInt8] {
        guard let top = parseMP4Boxes(input) else {
            throw TagIOError.invalidFile("не удалось разобрать MP4-атомы")
        }
        guard let moovIndex = top.firstIndex(where: { $0.type == "moov" }) else {
            throw TagIOError.invalidFile("не найден атом moov")
        }
        let oldMoov = top[moovIndex]
        let newMoovPayload = try transformMoov(oldMoov.payload, tags: tags)
        var newMoov = makeMP4Box("moov", newMoovPayload)
        let oldMoovEnd = oldMoov.start + oldMoov.raw.count
        let delta = newMoov.count - oldMoov.raw.count
        if delta != 0 {
            newMoov = shiftChunkOffsets(in: newMoov, threshold: UInt64(oldMoovEnd), delta: Int64(delta))
        }
        var out: [UInt8] = []
        out.reserveCapacity(input.count + delta)
        for (index, box) in top.enumerated() {
            out += index == moovIndex ? newMoov : box.raw
        }
        return out
    }

    private static func transformMoov(_ payload: [UInt8], tags: TrackTags) throws -> [UInt8] {
        guard let boxes = parseMP4Boxes(payload) else {
            throw TagIOError.invalidFile("повреждён атом moov")
        }
        var out: [UInt8] = []
        var hasUdta = false
        for box in boxes {
            if box.type == "udta" {
                hasUdta = true
                out += makeMP4Box("udta", try transformUdta(box.payload, tags: tags))
            } else if box.type == "meta" {
                out += makeMP4Box("meta", try transformMeta(box.payload, tags: tags))
            } else {
                out += box.raw
            }
        }
        if !hasUdta {
            let meta = try makeMeta(tags: tags, existingPayload: nil)
            out += makeMP4Box("udta", makeMP4Box("meta", meta))
        }
        return out
    }

    private static func transformUdta(_ payload: [UInt8], tags: TrackTags) throws -> [UInt8] {
        guard let boxes = parseMP4Boxes(payload) else {
            throw TagIOError.invalidFile("повреждён атом udta")
        }
        var out: [UInt8] = []
        var hasMeta = false
        for box in boxes {
            if box.type == "meta" {
                hasMeta = true
                out += makeMP4Box("meta", try transformMeta(box.payload, tags: tags))
            } else {
                out += box.raw
            }
        }
        if !hasMeta {
            out += makeMP4Box("meta", try makeMeta(tags: tags, existingPayload: nil))
        }
        return out
    }

    private static func transformMeta(_ payload: [UInt8], tags: TrackTags) throws -> [UInt8] {
        guard payload.count >= 4 else {
            throw TagIOError.invalidFile("повреждён атом meta")
        }
        let header = Array(payload.prefix(4))
        let children = Array(payload.dropFirst(4))
        guard let boxes = parseMP4Boxes(children) else {
            throw TagIOError.invalidFile("повреждён атом meta")
        }
        var out = header
        var hasIlst = false
        var hasHdlr = false
        for box in boxes {
            if box.type == "ilst" {
                hasIlst = true
                out += makeMP4Box("ilst", transformIlst(box.payload, tags: tags))
            } else {
                if box.type == "hdlr" { hasHdlr = true }
                out += box.raw
            }
        }
        if !hasHdlr {
            // hdlr уже мог быть в meta до нас; если его нет, добавляем перед ilst
            let handler = makeMP4Box("hdlr", [0, 0, 0, 0, 0, 0, 0, 0] + fourCC("mdir")
                + fourCC("appl") + [0, 0, 0, 0, 0, 0, 0, 0])
            if hasIlst {
                // Вставляем hdlr после header, этого достаточно для iTunes-совместимости.
                out = header + handler + Array(out.dropFirst(4))
            } else {
                out += handler
            }
        }
        if !hasIlst {
            out += makeMP4Box("ilst", transformIlst([], tags: tags))
        }
        return out
    }

    private static func makeMeta(tags: TrackTags, existingPayload: [UInt8]?) throws -> [UInt8] {
        let handler = makeMP4Box("hdlr", [0, 0, 0, 0, 0, 0, 0, 0] + fourCC("mdir")
            + fourCC("appl") + [0, 0, 0, 0, 0, 0, 0, 0])
        let ilst = makeMP4Box("ilst", transformIlst([], tags: tags))
        return [0, 0, 0, 0] + handler + ilst
    }

    private static func transformIlst(_ payload: [UInt8], tags: TrackTags) -> [UInt8] {
        let managed: Set<String> = ["©nam", "©ART", "©alb", "©gen", "©day", "©cmt", "trkn", "gnre"]
        var out: [UInt8] = []
        if let existing = parseMP4Boxes(payload) {
            for box in existing where !managed.contains(box.type) {
                out += box.raw
            }
        }

        func textItem(_ type: String, _ value: String) {
            guard !value.isEmpty else { return }
            let utf8 = Array(value.utf8)
            let dataAtom = makeMP4Box("data", [0, 0, 0, 1, 0, 0, 0, 0] + utf8)
            out += makeMP4Box(type, dataAtom)
        }

        textItem("©nam", tags.title)
        textItem("©ART", tags.artist)
        textItem("©alb", tags.album)
        textItem("©gen", tags.genre)
        textItem("©day", tags.year)
        textItem("©cmt", tags.comment)

        if !tags.trackNumber.isEmpty {
            let parts = tags.trackNumber.split(separator: "/")
            let number = Int(parts.first?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
            let total = parts.count > 1 ? (Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0) : 0
            if number > 0 || total > 0 {
                let n = UInt16(clamping: number)
                let t = UInt16(clamping: total)
                var body: [UInt8] = [0, 0]
                body += packBE16(n)
                body += packBE16(t)
                body += [0, 0]
                let dataAtom = makeMP4Box("data", [0, 0, 0, 0, 0, 0, 0, 0] + body)
                out += makeMP4Box("trkn", dataAtom)
            }
        }
        return out
    }

    private static func shiftChunkOffsets(in box: [UInt8], threshold: UInt64, delta: Int64) -> [UInt8] {
        guard let parsed = parseMP4Boxes(box), let root = parsed.first, root.type == "moov" else {
            return box
        }
        return makeMP4Box("moov", shiftChildren(root.payload, threshold: threshold, delta: delta))
    }

    private static func shiftChildren(_ payload: [UInt8], threshold: UInt64, delta: Int64) -> [UInt8] {
        guard let boxes = parseMP4Boxes(payload) else { return payload }
        var out: [UInt8] = []
        let containers: Set<String> = ["moov", "trak", "mdia", "minf", "stbl", "edts", "dinf", "udta", "mvex"]
        for box in boxes {
            switch box.type {
            case "stco":
                if box.payload.count >= 8, let count = be32(box.payload, 4) {
                    var p = Array(box.payload.prefix(8))
                    var ok = true
                    for i in 0..<Int(count) {
                        let off = 8 + i * 4
                        guard let value = be32(box.payload, off) else { ok = false; break }
                        let adjusted = Int64(value) + (UInt64(value) >= threshold ? delta : 0)
                        guard adjusted >= 0, adjusted <= Int64(UInt32.max) else { ok = false; break }
                        p += packBE32(UInt32(adjusted))
                    }
                    if ok, p.count == box.payload.count {
                        out += makeMP4Box("stco", p)
                    } else {
                        out += box.raw
                    }
                } else {
                    out += box.raw
                }
            case "co64":
                if box.payload.count >= 8, let count = be32(box.payload, 4) {
                    var p = Array(box.payload.prefix(8))
                    var ok = true
                    for i in 0..<Int(count) {
                        let off = 8 + i * 8
                        guard let value = be64(box.payload, off) else { ok = false; break }
                        let adjusted = UInt64(Int64(clamping: Int64(bitPattern: value)) + (value >= threshold ? delta : 0))
                        p += packBE32(UInt32(adjusted >> 32)) + packBE32(UInt32(adjusted & 0xFFFF_FFFF))
                    }
                    if ok, p.count == box.payload.count {
                        out += makeMP4Box("co64", p)
                    } else {
                        out += box.raw
                    }
                } else {
                    out += box.raw
                }
            case "meta":
                if box.payload.count >= 4 {
                    let shifted = shiftChildren(Array(box.payload.dropFirst(4)), threshold: threshold, delta: delta)
                    out += makeMP4Box("meta", Array(box.payload.prefix(4)) + shifted)
                } else {
                    out += box.raw
                }
            default:
                if containers.contains(box.type) {
                    out += makeMP4Box(box.type, shiftChildren(box.payload, threshold: threshold, delta: delta))
                } else {
                    out += box.raw
                }
            }
        }
        return out
    }

    // MARK: FLAC

    private static func writeFLAC(_ tags: TrackTags, _ input: [UInt8]) throws -> [UInt8] {
        guard input.count >= 4, input[0] == 0x66, input[1] == 0x4C,
              input[2] == 0x61, input[3] == 0x43 else {
            throw TagIOError.invalidFile("нет сигнатуры fLaC")
        }
        struct Block {
            let type: UInt8
            let payload: [UInt8]
        }
        var blocks: [Block] = []
        var pos = 4
        var lastFound = false
        while pos + 4 <= input.count {
            let first = input[pos]
            let isLast = (first & 0x80) != 0
            let type = first & 0x7F
            let length = (Int(input[pos + 1]) << 16) | (Int(input[pos + 2]) << 8) | Int(input[pos + 3])
            guard pos + 4 + length <= input.count else {
                throw TagIOError.invalidFile("повреждён блок метаданных FLAC")
            }
            let payload = Array(input[(pos + 4)..<(pos + 4 + length)])
            blocks.append(Block(type: type, payload: payload))
            pos += 4 + length
            if isLast {
                lastFound = true
                break
            }
        }
        guard lastFound, let streamInfo = blocks.first, streamInfo.type == 0 else {
            throw TagIOError.invalidFile("не найден блок STREAMINFO")
        }
        let audio = Array(input[pos...])

        var vendor = "theatramp"
        var preserved: [String] = []
        let managedKeys: Set<String> = ["TITLE", "ARTIST", "ALBUM", "GENRE", "DATE", "YEAR", "TRACKNUMBER", "COMMENT"]
        if let old = blocks.first(where: { $0.type == 4 }) {
            let p = old.payload
            var o = 0
            if o + 4 <= p.count, let vlen = le32(p, o) {
                o += 4
                let len = Int(vlen)
                if o + len <= p.count {
                    if let v = String(bytes: p[o..<(o + len)], encoding: .utf8), !v.isEmpty {
                        vendor = v
                    }
                    o += len
                    if o + 4 <= p.count, let count = le32(p, o) {
                        o += 4
                        for _ in 0..<Int(count) {
                            guard o + 4 <= p.count, let clen = le32(p, o) else { break }
                            o += 4
                            let len = Int(clen)
                            if o + len <= p.count,
                               let item = String(bytes: p[o..<(o + len)], encoding: .utf8) {
                                let key = item.split(separator: "=", maxSplits: 1).first.map(String.init)?.uppercased() ?? ""
                                if !managedKeys.contains(key) {
                                    preserved.append(item)
                                }
                            }
                            o += len
                        }
                    }
                }
            }
        }

        var comments: [String] = []
        func add(_ key: String, _ value: String) {
            guard !value.isEmpty else { return }
            comments.append("\(key)=\(value)")
        }
        add("TITLE", tags.title)
        add("ARTIST", tags.artist)
        add("ALBUM", tags.album)
        add("GENRE", tags.genre)
        add("DATE", tags.year)
        add("TRACKNUMBER", tags.trackNumber)
        add("COMMENT", tags.comment)
        comments += preserved

        let vendorBytes = Array(vendor.utf8)
        var payload = packLE32(UInt32(vendorBytes.count)) + vendorBytes
        payload += packLE32(UInt32(comments.count))
        for comment in comments {
            let bytes = Array(comment.utf8)
            payload += packLE32(UInt32(bytes.count)) + bytes
        }

        var newBlocks: [Block] = []
        var replaced = false
        for block in blocks {
            if block.type == 4 {
                newBlocks.append(Block(type: 4, payload: payload))
                replaced = true
            } else {
                newBlocks.append(block)
            }
        }
        if !replaced {
            newBlocks.insert(Block(type: 4, payload: payload), at: min(1, newBlocks.count))
        }

        var out: [UInt8] = [0x66, 0x4C, 0x61, 0x43]
        for (index, block) in newBlocks.enumerated() {
            let isLast = index == newBlocks.count - 1
            let len = block.payload.count
            let firstByte: UInt8 = (isLast ? 0x80 : 0x00) | (block.type & 0x7F)
            out.append(firstByte)
            out.append(UInt8((len >> 16) & 0xFF))
            out.append(UInt8((len >> 8) & 0xFF))
            out.append(UInt8(len & 0xFF))
            out += block.payload
        }
        out += audio
        return out
    }

    // MARK: WAV (RIFF)

    private static func writeRIFF(_ tags: TrackTags, _ input: [UInt8]) throws -> [UInt8] {
        guard input.count >= 12,
              input[0] == 0x52, input[1] == 0x49, input[2] == 0x46, input[3] == 0x46,
              input[8] == 0x57, input[9] == 0x41, input[10] == 0x56, input[11] == 0x45 else {
            throw TagIOError.invalidFile("нет сигнатуры RIFF/WAVE")
        }
        struct Chunk {
            let id: [UInt8]
            let payload: [UInt8]
        }
        var chunks: [Chunk] = []
        var pos = 12
        while pos + 8 <= input.count {
            let id = Array(input[pos..<(pos + 4)])
            guard let size32 = le32(input, pos + 4) else { break }
            let size = Int(size32)
            guard pos + 8 + size <= input.count else { break }
            let payload = Array(input[(pos + 8)..<(pos + 8 + size)])
            chunks.append(Chunk(id: id, payload: payload))
            pos += 8 + size + (size % 2)
        }
        let id3Id = Array("id3 ".utf8)
        let id3Upper = Array("ID3 ".utf8)

        // Обновляем и стандартный LIST/INFO, чтобы старые теги не оставались.
        let managedInfo: Set<String> = ["INAM", "IART", "IPRD", "IGNR", "ICRD", "ITRK", "ICMT"]
        var preservedInfo: [[UInt8]] = []
        var cleanedChunks: [Chunk] = []
        let listId = Array("LIST".utf8)
        for chunk in chunks {
            if chunk.id == listId, chunk.payload.count >= 4,
               String(bytes: chunk.payload[0..<4], encoding: .isoLatin1) == "INFO" {
                let info = Array(chunk.payload.dropFirst(4))
                var p = 0
                while p + 8 <= info.count {
                    let subId = String(bytes: info[p..<(p + 4)], encoding: .isoLatin1) ?? ""
                    let subSize = Int(le32(info, p + 4) ?? 0)
                    if subSize < 0 || p + 8 + subSize > info.count { break }
                    let padded = subSize % 2 == 0 ? subSize : subSize + 1
                    let rawSub = p + 8 + padded <= info.count
                        ? Array(info[p..<(p + 8 + padded)])
                        : Array(info[p..<(p + 8 + subSize)])
                    if !managedInfo.contains(subId) {
                        preservedInfo.append(rawSub)
                    }
                    p += 8 + padded
                }
            } else if chunk.id != id3Id && chunk.id != id3Upper {
                cleanedChunks.append(chunk)
            }
        }
        chunks = cleanedChunks

        func infoSub(_ id: String, _ value: String) -> [UInt8]? {
            guard !value.isEmpty else { return nil }
            var data = Array(value.utf8)
            data.append(0)
            var out = Array(id.utf8)
            out += packLE32(UInt32(data.count))
            out += data
            if data.count % 2 == 1 { out.append(0) }
            return out
        }
        var infoChunks = preservedInfo
        for (id, value) in [("INAM", tags.title), ("IART", tags.artist), ("IPRD", tags.album),
                            ("IGNR", tags.genre), ("ICRD", tags.year),
                            ("ITRK", tags.trackNumber), ("ICMT", tags.comment)] {
            if let sub = infoSub(id, value) {
                infoChunks.append(sub)
            }
        }
        if !infoChunks.isEmpty {
            var payload = Array("INFO".utf8)
            for sub in infoChunks { payload += sub }
            chunks.append(Chunk(id: listId, payload: payload))
        }

        let tag = ID3Tag.build(tags)
        if !tag.isEmpty {
            chunks.append(Chunk(id: id3Id, payload: tag))
        }
        var body: [UInt8] = Array("WAVE".utf8)
        for chunk in chunks {
            body += chunk.id
            body += packLE32(UInt32(chunk.payload.count))
            body += chunk.payload
            if chunk.payload.count % 2 == 1 { body.append(0) }
        }
        var out: [UInt8] = Array("RIFF".utf8)
        out += packLE32(UInt32(body.count))
        out += body
        return out
    }

    // MARK: AIFF

    private static func writeAIFF(_ tags: TrackTags, _ input: [UInt8]) throws -> [UInt8] {
        guard input.count >= 12,
              input[0] == 0x46, input[1] == 0x4F, input[2] == 0x52, input[3] == 0x4D,
              input[8] == 0x41, input[9] == 0x49, input[10] == 0x46 else {
            throw TagIOError.invalidFile("нет сигнатуры FORM/AIFF")
        }
        let formType = Array(input[8..<12])
        struct Chunk {
            let id: [UInt8]
            let payload: [UInt8]
        }
        var chunks: [Chunk] = []
        var pos = 12
        while pos + 8 <= input.count {
            let id = Array(input[pos..<(pos + 4)])
            guard let size32 = be32(input, pos + 4) else { break }
            let size = Int(size32)
            guard pos + 8 + size <= input.count else { break }
            let payload = Array(input[(pos + 8)..<(pos + 8 + size)])
            chunks.append(Chunk(id: id, payload: payload))
            pos += 8 + size + (size % 2)
        }
        let id3Id = Array("ID3 ".utf8)
        let id3Lower = Array("id3 ".utf8)
        let legacyTextIds: Set<String> = ["NAME", "AUTH", "ANNO", "(c) "]
        chunks.removeAll { chunk in
            if chunk.id == id3Id || chunk.id == id3Lower { return true }
            let id = String(bytes: chunk.id, encoding: .isoLatin1) ?? ""
            return legacyTextIds.contains(id)
        }
        func textChunk(_ id: String, _ value: String) -> Chunk? {
            guard !value.isEmpty else { return nil }
            var data = Array(value.utf8)
            data.append(0)
            return Chunk(id: Array(id.utf8), payload: data)
        }
        if let c = textChunk("NAME", tags.title) { chunks.append(c) }
        if let c = textChunk("AUTH", tags.artist) { chunks.append(c) }
        if let c = textChunk("ANNO", tags.comment) { chunks.append(c) }
        let tag = ID3Tag.build(tags)
        if !tag.isEmpty {
            chunks.append(Chunk(id: id3Id, payload: tag))
        }
        var body = formType
        for chunk in chunks {
            body += chunk.id
            body += packBE32(UInt32(chunk.payload.count))
            body += chunk.payload
            if chunk.payload.count % 2 == 1 { body.append(0) }
        }
        var out: [UInt8] = Array("FORM".utf8)
        out += packBE32(UInt32(body.count))
        out += body
        return out
    }

    // MARK: - Чтение тегов (запасной вариант для форматов, которые не читает AVFoundation)

    static func readTags(from url: URL) -> TrackTags? {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "mp3":
            return readMP3Tags(url)
        case "wav", "wave":
            return readID3ChunkTags(url, isRIFF: true)
        case "aif", "aiff", "aifc":
            return readID3ChunkTags(url, isRIFF: false)
        case "flac":
            return readFLACTags(url)
        default:
            return nil
        }
    }

    private static func readMP3Tags(_ url: URL) -> TrackTags? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 10), head.count == 10 else { return nil }
        let bytes = [UInt8](head)
        guard bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33,
              let size = syncsafeValue(bytes, 6) else { return nil }
        let total = min(10 + size, 4 * 1024 * 1024)
        let rest = (try? handle.read(upToCount: total)) ?? Data()
        return ID3Tag.parse(bytes + [UInt8](rest))
    }

    private static func readID3ChunkTags(_ url: URL, isRIFF: Bool) -> TrackTags? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 12), head.count == 12 else { return nil }
        var pos = 12
        let fm = FileManager.default
        let fileSize = (try? fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        while pos + 8 <= fileSize {
            try? handle.seek(toOffset: UInt64(pos))
            guard let header = try? handle.read(upToCount: 8), header.count == 8 else { break }
            let h = [UInt8](header)
            let id = String(bytes: h[0..<4], encoding: .isoLatin1) ?? ""
            let rawSize: UInt32 = isRIFF
                ? (UInt32(h[4]) | (UInt32(h[5]) << 8) | (UInt32(h[6]) << 16) | (UInt32(h[7]) << 24))
                : ((UInt32(h[4]) << 24) | (UInt32(h[5]) << 16) | (UInt32(h[6]) << 8) | UInt32(h[7]))
            let size = Int(rawSize)
            if id.lowercased() == "id3 " {
                let payload = (try? handle.read(upToCount: min(size, 4 * 1024 * 1024))) ?? Data()
                return ID3Tag.parse([UInt8](payload))
            }
            pos += 8 + size + (size % 2)
        }
        return nil
    }

    private static func readFLACTags(_ url: URL) -> TrackTags? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let sig = try? handle.read(upToCount: 4), [UInt8](sig) == [0x66, 0x4C, 0x61, 0x43] else {
            return nil
        }
        while true {
            guard let header = try? handle.read(upToCount: 4), header.count == 4 else { return nil }
            let h = [UInt8](header)
            let isLast = (h[0] & 0x80) != 0
            let type = h[0] & 0x7F
            let length = (Int(h[1]) << 16) | (Int(h[2]) << 8) | Int(h[3])
            guard let payloadData = try? handle.read(upToCount: length),
                  payloadData.count == length else { return nil }
            if type == 4 {
                let p = [UInt8](payloadData)
                guard p.count >= 4, let vlen = le32(p, 0) else { return nil }
                var o = 4 + Int(vlen)
                guard o + 4 <= p.count, let count = le32(p, o) else { return nil }
                o += 4
                var tags = TrackTags()
                var found = false
                for _ in 0..<Int(count) {
                    guard o + 4 <= p.count, let clen = le32(p, o) else { break }
                    o += 4
                    let len = Int(clen)
                    guard o + len <= p.count else { break }
                    let item = String(bytes: p[o..<(o + len)], encoding: .utf8) ?? ""
                    o += len
                    guard let eq = item.firstIndex(of: "=") else { continue }
                    let key = item[..<eq].uppercased()
                    let value = String(item[item.index(after: eq)...])
                    switch key {
                    case "TITLE": tags.title = value; found = true
                    case "ARTIST": tags.artist = value; found = true
                    case "ALBUM": tags.album = value; found = true
                    case "GENRE": tags.genre = value; found = true
                    case "DATE", "YEAR":
                        let digits = value.filter { $0.isNumber }
                        tags.year = digits.count >= 4 ? String(digits.prefix(4)) : value
                        found = true
                    case "TRACKNUMBER": tags.trackNumber = value; found = true
                    case "COMMENT": tags.comment = value; found = true
                    default: break
                    }
                }
                return found ? tags : nil
            }
            if isLast { return nil }
        }
    }
}
