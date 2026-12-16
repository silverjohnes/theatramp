import Foundation
import AVFoundation
import UniformTypeIdentifiers

enum TrackLoader {
    static let audioExtensions: Set<String> = [
        "mp3", "m4a", "m4b", "aac", "alac", "flac", "wav", "wave",
        "aif", "aiff", "aifc", "caf", "ogg", "oga", "opus", "wma"
    ]

    static var audioContentTypes: [UTType] {
        var types: [UTType] = [.audio]
        for ext in audioExtensions {
            if let t = UTType(filenameExtension: ext), !types.contains(t) {
                types.append(t)
            }
        }
        return types
    }

    /// Разворачивает папки в список аудиофайлов, сохраняя порядок.
    static func expand(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        let fm = FileManager.default

        func append(_ url: URL) {
            let key = url.standardizedFileURL.path
            guard !seen.contains(key) else { return }
            seen.insert(key)
            result.append(url)
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey]
                guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: keys,
                                                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                var found: [URL] = []
                for case let fileURL as URL in enumerator {
                    let ext = fileURL.pathExtension.lowercased()
                    guard audioExtensions.contains(ext) else { continue }
                    if (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                        found.append(fileURL)
                    }
                }
                found.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                found.forEach(append)
            } else {
                let ext = url.pathExtension.lowercased()
                if audioExtensions.contains(ext) {
                    append(url)
                }
            }
        }
        return result
    }

    static func loadOne(_ url: URL) async -> Track? {
        let ext = url.pathExtension.lowercased()
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { return nil }

        let asset = AVURLAsset(url: url)
        var duration: Double = 0
        if let time = try? await asset.load(.duration) {
            let d = CMTimeGetSeconds(time)
            if d.isFinite, d > 0 { duration = d }
        }

        var title = ""
        var artist = ""
        var album = ""
        var genre = ""
        var year = ""
        var trackNumber = ""
        var comment = ""

        if let metadata = try? await asset.load(.metadata) {
            for item in metadata {
                let ident = (item.identifier?.rawValue ?? "").lowercased()
                    .replacingOccurrences(of: "%a9", with: "©")
                let key = ident.split(separator: "/").last.map(String.init) ?? ident
                let common = item.commonKey?.rawValue.lowercased() ?? ""

                if trackNumber.isEmpty, key == "trkn" || key == "trck" || key == "tracknumber" {
                    if let raw = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                        trackNumber = raw
                        continue
                    }
                    if let data = try? await item.load(.value) as? Data {
                        let bytes = [UInt8](data)
                        if bytes.count >= 4 {
                            let number = (Int(bytes[2]) << 8) | Int(bytes[3])
                            let total = bytes.count >= 6 ? (Int(bytes[4]) << 8) | Int(bytes[5]) : 0
                            if number > 0 {
                                trackNumber = total > 0 ? "\(number)/\(total)" : "\(number)"
                                continue
                            }
                        }
                    }
                }

                guard let raw = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty else { continue }

                if title.isEmpty, common == "title" || key == "tit2" || key == "©nam" || key == "title" {
                    title = raw
                } else if artist.isEmpty, common == "artist" || key == "tpe1" || key == "©art" || key == "artist" {
                    artist = raw
                } else if album.isEmpty, common == "albumname" || key == "talb" || key == "©alb" || key == "album" {
                    album = raw
                } else if genre.isEmpty, common == "type" || key == "tcon" || key == "gnre" || key == "©gen" || key == "genre" {
                    genre = raw
                } else if year.isEmpty, key == "tyer" || key == "tdrc" || key == "©day" || key == "date" || key == "year" {
                    year = Self.extractYear(raw)
                } else if comment.isEmpty, common == "comment" || key == "comm" || key == "©cmt" || key == "comment" {
                    comment = raw
                }
            }
        }

        // Запасное чтение тегов для WAV/AIFF/FLAC/MP3, если AVFoundation их не увидел.
        if let fallback = TagIO.readTags(from: url) {
            if title.isEmpty { title = fallback.title }
            if artist.isEmpty { artist = fallback.artist }
            if album.isEmpty { album = fallback.album }
            if genre.isEmpty { genre = fallback.genre }
            if year.isEmpty { year = fallback.year }
            if trackNumber.isEmpty { trackNumber = fallback.trackNumber }
            if comment.isEmpty { comment = fallback.comment }
        }

        var sampleRate = 0
        if let audioFile = try? AVAudioFile(forReading: url) {
            sampleRate = Int(audioFile.fileFormat.sampleRate)
            if duration <= 0, audioFile.fileFormat.sampleRate > 0 {
                duration = Double(audioFile.length) / audioFile.fileFormat.sampleRate
            }
        }

        let bitrate = duration > 0 ? Int(Double(size) * 8.0 / duration / 1000.0) : 0
        let fileName = url.lastPathComponent
        let fallbackTitle = url.deletingPathExtension().lastPathComponent

        return Track(
            path: url.path,
            title: title.isEmpty ? fallbackTitle : title,
            artist: artist,
            album: album,
            genre: genre,
            year: year,
            trackNumber: trackNumber,
            fileName: fileName,
            format: ext.uppercased(),
            duration: duration,
            bitrate: bitrate,
            sampleRate: sampleRate,
            fileSize: size,
            dateAdded: Date(),
            comment: comment
        )
    }

    private static func extractYear(_ raw: String) -> String {
        let digits = raw.filter { $0.isNumber }
        if digits.count >= 4 {
            return String(digits.prefix(4))
        }
        return raw
    }
}
