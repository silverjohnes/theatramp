import Foundation

enum ExportFormat: String, CaseIterable, Identifiable {
    case m3u8, m3u, pls, xspf, json, csv

    var id: String { rawValue }

    var ext: String { rawValue }

    var title: String {
        switch self {
        case .m3u8: return "M3U8 (UTF-8)"
        case .m3u: return "M3U"
        case .pls: return "PLS"
        case .xspf: return "XSPF"
        case .json: return "JSON"
        case .csv: return "CSV (таблица)"
        }
    }
}

enum Exporter {
    static func data(for playlist: Playlist, format: ExportFormat) -> Data {
        switch format {
        case .m3u8, .m3u: return m3u(playlist).data(using: .utf8) ?? Data()
        case .pls: return pls(playlist).data(using: .utf8) ?? Data()
        case .xspf: return xspf(playlist).data(using: .utf8) ?? Data()
        case .json: return json(playlist)
        case .csv: return csv(playlist).data(using: .utf8) ?? Data()
        }
    }

    private static func m3u(_ playlist: Playlist) -> String {
        var lines = ["#EXTM3U", "#PLAYLIST:\(playlist.name)"]
        for track in playlist.tracks {
            lines.append("#EXTINF:\(Int(track.duration.rounded())),\(label(track))")
            lines.append(track.path)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func pls(_ playlist: Playlist) -> String {
        var lines = ["[playlist]", "NumberOfEntries=\(playlist.tracks.count)"]
        for (i, track) in playlist.tracks.enumerated() {
            let n = i + 1
            lines.append("File\(n)=\(track.path)")
            lines.append("Title\(n)=\(label(track))")
            lines.append("Length\(n)=\(Int(track.duration.rounded()))")
        }
        lines.append("Version=2")
        return lines.joined(separator: "\n") + "\n"
    }

    /// «Исполнитель — Название», а для треков без исполнителя только название.
    private static func label(_ track: Track) -> String {
        track.artist.isEmpty ? track.title : "\(track.artist) - \(track.title)"
    }

    private static func xspf(_ playlist: Playlist) -> String {
        var out = """
        <?xml version="1.0" encoding="UTF-8"?>
        <playlist version="1" xmlns="http://xspf.org/ns/0/">
          <title>\(xmlEscape(playlist.name))</title>
          <trackList>

        """
        for track in playlist.tracks {
            out += "    <track>\n"
            out += "      <location>\(xmlEscape(track.url.absoluteString))</location>\n"
            out += "      <title>\(xmlEscape(track.title))</title>\n"
            if !track.artist.isEmpty {
                out += "      <creator>\(xmlEscape(track.artist))</creator>\n"
            }
            if !track.album.isEmpty {
                out += "      <album>\(xmlEscape(track.album))</album>\n"
            }
            if !track.genre.isEmpty {
                out += "      <genre>\(xmlEscape(track.genre))</genre>\n"
            }
            out += "      <duration>\(Int(track.duration * 1000))</duration>\n"
            out += "    </track>\n"
        }
        out += "  </trackList>\n</playlist>\n"
        return out
    }

    private static func json(_ playlist: Playlist) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(playlist)) ?? Data()
    }

    private static func csv(_ playlist: Playlist) -> String {
        let header = ["Название", "Исполнитель", "Альбом", "Жанр", "Год", "Время",
                      "Формат", "Битрейт", "Размер", "Добавлен", "Комментарий", "Файл", "Путь"]
        var rows: [String] = [header.map(csvEscape).joined(separator: ",")]
        for track in playlist.tracks {
            let values = [
                track.title, track.artist, track.album, track.genre, track.year,
                Format.duration(track.duration), track.format,
                track.bitrate > 0 ? "\(track.bitrate)" : "",
                track.fileSize > 0 ? "\(track.fileSize)" : "",
                Format.date(track.dateAdded), track.comment, track.fileName, track.path
            ]
            rows.append(values.map(csvEscape).joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }

    private static func csvEscape(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private static func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
