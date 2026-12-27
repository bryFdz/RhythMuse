import AVFoundation
import Combine
import CryptoKit
import SwiftUI
import UIKit

struct Palette {
    let main: Color
    let dark: Color

    static func placeholder(_ text: String) -> Palette {
        let sum = text.unicodeScalars.reduce(0) { ($0 &+ Int($1.value) &* 31) % 3600 }
        let hue = Double(sum % 360) / 360
        return Palette(main: Color(hue: hue, saturation: 0.55, brightness: 0.55),
                       dark: Color(hue: hue, saturation: 0.6, brightness: 0.18))
    }

    // Color medio de la portada, dando más peso a los píxeles saturados.
    static func from(_ image: UIImage) -> Palette? {
        guard let cg = image.cgImage else { return nil }
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let pr = Double(pixels[i]) / 255
            let pg = Double(pixels[i + 1]) / 255
            let pb = Double(pixels[i + 2]) / 255
            let weight = max(pr, pg, pb) - min(pr, pg, pb) + 0.08
            r += pr * weight
            g += pg * weight
            b += pb * weight
            total += weight
        }
        let average = UIColor(red: r / total, green: g / total, blue: b / total, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let main = min(max(brightness, 0.3), 0.6)
        return Palette(main: Color(hue: Double(hue), saturation: Double(saturation), brightness: Double(main)),
                       dark: Color(hue: Double(hue), saturation: Double(saturation), brightness: Double(main) * 0.3))
    }
}

struct StorageUse {
    var music: Int64 = 0
    var lyrics: Int64 = 0
    var covers: Int64 = 0
    var free: Int64 = 0
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    @Published private(set) var data = UserData()
    @Published private(set) var scanning = false
    @Published private(set) var revision = 0      // cambia cuando cambia una letra o portada

    private var byID: [String: Track] = [:]
    private var rescanRequested = false
    private let imageCache = NSCache<NSString, UIImage>()
    private var withoutArt: Set<String> = []
    private var palettes: [String: Palette] = [:]
    private let fm = FileManager.default
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "caf"]
    private static let schema = 2

    let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private let artDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("art")

    init() {
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        try? fm.createDirectory(at: artDir, withIntermediateDirectories: true)
        if let saved: [Track] = load("library.json") { setTracks(saved) }
        if let saved: UserData = load("userdata.json") { data = saved }
    }

    // MARK: Consultas

    func track(_ id: String) -> Track? { byID[id] }
    func tracks(_ ids: [String]) -> [Track] { ids.compactMap { byID[$0] } }
    func url(for track: Track) -> URL { documents.appendingPathComponent(track.id) }
    func lyricsURL(for track: Track) -> URL {
        url(for: track).deletingPathExtension().appendingPathExtension("lrc")
    }

    var favorites: [Track] { tracks.filter { data.favorites.contains($0.id) } }
    var history: [Track] { tracks(data.history) }
    var recentlyAdded: [Track] { tracks.sorted { $0.added > $1.added } }
    var mostPlayed: [Track] {
        tracks.filter { (data.playCounts[$0.id] ?? 0) > 0 }
            .sorted { (data.playCounts[$0.id] ?? 0) > (data.playCounts[$1.id] ?? 0) }
    }

    var albums: [TrackGroup] { groups { $0.album } }
    var artists: [TrackGroup] { groups { $0.artist } }
    var genres: [TrackGroup] { groups { $0.genre ?? "Sin género" } }

    private func groups(_ key: (Track) -> String) -> [TrackGroup] {
        Dictionary(grouping: tracks, by: key)
            .map { TrackGroup(name: $0.key, tracks: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func playlist(_ id: UUID) -> Playlist? { data.playlists.first { $0.id == id } }

    // MARK: Portadas

    func artwork(for id: String, small: Bool = false) -> UIImage? {
        let key = ((small ? "s:" : "f:") + id) as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        if withoutArt.contains(id) { return nil }
        guard var image = UIImage(contentsOfFile: artURL(id).path) else {
            withoutArt.insert(id)
            return nil
        }
        if small { image = resized(image, maximum: 180) }
        imageCache.setObject(image, forKey: key)
        return image
    }

    func palette(for id: String) -> Palette {
        if let known = palettes[id] { return known }
        let result = artwork(for: id, small: true).flatMap { Palette.from($0) } ?? Palette.placeholder(id)
        palettes[id] = result
        return result
    }

    private func resized(_ image: UIImage, maximum: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maximum else { return image }
        let scale = maximum / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return image.preparingThumbnail(of: size) ?? image
    }

    private func artURL(_ id: String) -> URL {
        let hash = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return artDir.appendingPathComponent(hash + ".jpg")
    }

    private func forgetImages() {
        imageCache.removeAllObjects()
        withoutArt = []
        palettes = [:]
    }

    // MARK: Escaneo e importación

    func scan(force: Bool = false) async {
        if scanning { rescanRequested = true; return }
        scanning = true
        defer { scanning = false }
        var forceRead = force || UserDefaults.standard.integer(forKey: "schema") < Library.schema
        repeat {
            rescanRequested = false
            var found: [Track] = []
            for url in audioFiles(in: documents) {
                let id = relativePath(url)
                if !forceRead, let known = byID[id] {
                    found.append(known)
                } else {
                    var track = await read(url, id: id)
                    if let old = byID[id] { track.added = old.added }
                    found.append(track)
                }
            }
            forgetImages()
            setTracks(found)
            forceRead = false
        } while rescanRequested
        UserDefaults.standard.set(Library.schema, forKey: "schema")
        save(tracks, "library.json")
    }

    func importFiles(_ urls: [URL]) async {
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            let destination = documents.appendingPathComponent(url.lastPathComponent)
            if isDir.boolValue {
                copyFolder(url, to: destination)
            } else {
                copyIfMissing(url, to: destination)
            }
        }
        await scan()
        revision += 1
    }

    private func copyFolder(_ source: URL, to destination: URL) {
        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let items = (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for item in items {
            let target = destination.appendingPathComponent(item.lastPathComponent)
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                copyFolder(item, to: target)
            } else {
                copyIfMissing(item, to: target)
            }
        }
    }

    private func copyIfMissing(_ source: URL, to destination: URL) {
        let ext = source.pathExtension.lowercased()
        guard Library.audioExtensions.contains(ext) || ext == "lrc" else { return }
        if !fm.fileExists(atPath: destination.path) {
            try? fm.copyItem(at: source, to: destination)
        }
    }

    // Copia un .lrc elegido a mano junto a la canción.
    func setLyrics(from source: URL, for track: Track) {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        guard let bytes = try? Data(contentsOf: source) else { return }
        try? bytes.write(to: lyricsURL(for: track), options: .atomic)
        revision += 1
    }

    func saveLyrics(_ text: String, for track: Track) {
        try? text.write(to: lyricsURL(for: track), atomically: true, encoding: .utf8)
        revision += 1
    }

    private func audioFiles(in folder: URL) -> [URL] {
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: nil,
                                         options: [.skipsHiddenFiles]) else { return [] }
        return walker.compactMap { $0 as? URL }
            .filter { Library.audioExtensions.contains($0.pathExtension.lowercased()) }
    }

    private func relativePath(_ url: URL) -> String {
        let base = documents.resolvingSymlinksInPath().pathComponents.count
        return url.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/")
    }

    private func read(_ url: URL, id: String) async -> Track {
        var track = Track(id: id, title: url.deletingPathExtension().lastPathComponent,
                          artist: "Artista desconocido", album: "Álbum desconocido",
                          duration: 0, added: Date())
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration) { track.duration = d.seconds }
        for item in (try? await asset.load(.commonMetadata)) ?? [] {
            guard let key = item.commonKey else { continue }
            if key == .commonKeyArtwork {
                if let bytes = try? await item.load(.dataValue), let image = UIImage(data: bytes) {
                    let small = resized(image, maximum: 1200)
                    try? small.jpegData(compressionQuality: 0.85)?.write(to: artURL(id))
                }
                continue
            }
            guard let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
            if key == .commonKeyTitle { track.title = value }
            if key == .commonKeyArtist { track.artist = value }
            if key == .commonKeyAlbumName { track.album = value }
        }
        let genreKeys: [AVMetadataIdentifier] = [.id3MetadataContentType, .iTunesMetadataUserGenre,
                                                 .quickTimeMetadataGenre]
        for item in (try? await asset.load(.metadata)) ?? [] {
            guard let identifier = item.identifier, genreKeys.contains(identifier),
                  let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
            track.genre = value
        }
        return track
    }

    private func setTracks(_ list: [Track]) {
        tracks = list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func delete(_ track: Track) {
        try? fm.removeItem(at: url(for: track))
        try? fm.removeItem(at: artURL(track.id))
        forgetImages()
        setTracks(tracks.filter { $0.id != track.id })
        data.favorites.remove(track.id)
        data.history.removeAll { $0 == track.id }
        data.playCounts[track.id] = nil
        for i in data.playlists.indices { data.playlists[i].trackIDs.removeAll { $0 == track.id } }
        save(tracks, "library.json")
        saveUserData()
    }

    // MARK: Favoritos, historial y listas

    func isFavorite(_ id: String) -> Bool { data.favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        if data.favorites.remove(id) == nil { data.favorites.insert(id) }
        saveUserData()
    }

    func registerPlay(_ id: String) {
        var updated = data
        updated.history.removeAll { $0 == id }
        updated.history.insert(id, at: 0)
        if updated.history.count > 100 { updated.history.removeLast(updated.history.count - 100) }
        updated.playCounts[id, default: 0] += 1
        data = updated
        saveUserData()
    }

    func createPlaylist(_ name: String, with trackID: String? = nil) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return }
        var list = Playlist(name: clean)
        if let trackID { list.trackIDs = [trackID] }
        data.playlists.append(list)
        saveUserData()
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, let i = data.playlists.firstIndex(where: { $0.id == id }) else { return }
        data.playlists[i].name = clean
        saveUserData()
    }

    func deletePlaylist(_ id: UUID) {
        data.playlists.removeAll { $0.id == id }
        saveUserData()
    }

    func add(_ trackID: String, to playlistID: UUID) {
        guard let i = data.playlists.firstIndex(where: { $0.id == playlistID }),
              !data.playlists[i].trackIDs.contains(trackID) else { return }
        data.playlists[i].trackIDs.append(trackID)
        saveUserData()
    }

    func remove(_ trackID: String, from playlistID: UUID) {
        guard let i = data.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        data.playlists[i].trackIDs.removeAll { $0 == trackID }
        saveUserData()
    }

    // MARK: Almacenamiento

    func storageUse() -> StorageUse {
        var use = StorageUse()
        if let walker = fm.enumerator(at: documents, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let file as URL in walker {
                let size = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                if file.pathExtension.lowercased() == "lrc" { use.lyrics += size } else { use.music += size }
            }
        }
        let covers = (try? fm.contentsOfDirectory(at: artDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        for file in covers {
            use.covers += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        use.free = values?.volumeAvailableCapacityForImportantUsage ?? 0
        return use
    }

    func rebuildCovers() async {
        try? fm.removeItem(at: artDir)
        try? fm.createDirectory(at: artDir, withIntermediateDirectories: true)
        forgetImages()
        await scan(force: true)
    }

    // MARK: Persistencia

    private func saveUserData() { save(data, "userdata.json") }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        guard let bytes = try? JSONEncoder().encode(value) else { return }
        try? bytes.write(to: support.appendingPathComponent(name), options: .atomic)
    }

    private func load<T: Decodable>(_ name: String) -> T? {
        guard let bytes = try? Data(contentsOf: support.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: bytes)
    }
}
