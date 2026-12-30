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
    private var rawByID: [String: Track] = [:]     // etiquetas tal como vienen en el archivo
    private var rescanRequested = false
    private var forceRescanRequested = false
    private var scanWaiters: [CheckedContinuation<Void, Never>] = []
    private let imageCache = NSCache<NSString, UIImage>()
    private var withoutArt: Set<String> = []
    private var palettes: [String: Palette] = [:]
    private let fm = FileManager.default
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "caf"]
    private static let schema = 3

    let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private let artDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("art")

    init() {
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        try? fm.createDirectory(at: artDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: customDir, withIntermediateDirectories: true)
        if let saved: UserData = load("userdata.json") { data = saved }
        if let saved: [Track] = load("library.json") { setTracks(saved) }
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
        guard var image = UIImage(contentsOfFile: customURL(id).path)
                ?? UIImage(contentsOfFile: artURL(id).path) else {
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

    private var customDir: URL { support.appendingPathComponent("covers") }

    private func fileName(_ id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    private func artURL(_ id: String) -> URL { artDir.appendingPathComponent(fileName(id)) }
    private func customURL(_ id: String) -> URL { customDir.appendingPathComponent(fileName(id)) }

    func hasCustomCover(_ id: String) -> Bool { fm.fileExists(atPath: customURL(id).path) }

    // Las portadas elegidas a mano no van en la caché: el sistema no las borra.
    @discardableResult
    func setCover(_ bytes: Data, for id: String) -> Bool {
        guard let image = UIImage(data: bytes),
              let jpeg = resized(image, maximum: 1200).jpegData(compressionQuality: 0.85),
              (try? jpeg.write(to: customURL(id), options: .atomic)) != nil else { return false }
        forgetImages()
        revision += 1
        return true
    }

    func removeCover(for id: String) {
        try? fm.removeItem(at: customURL(id))
        forgetImages()
        revision += 1
    }

    // MARK: Edición de datos

    func rawTrack(_ id: String) -> Track? { rawByID[id] }

    func saveEdit(_ id: String, title: String, artist: String, album: String, genre: String) {
        guard let raw = rawByID[id] else { return }
        func changed(_ value: String, from original: String) -> String? {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty || clean == original ? nil : clean
        }
        let edit = TrackEdit(title: changed(title, from: raw.title),
                             artist: changed(artist, from: raw.artist),
                             album: changed(album, from: raw.album),
                             genre: changed(genre, from: raw.genre ?? ""))
        let empty = edit.title == nil && edit.artist == nil && edit.album == nil && edit.genre == nil
        data.edits[id] = empty ? nil : edit
        publishTracks()
        saveUserData()
    }

    private func forgetImages() {
        imageCache.removeAllObjects()
        withoutArt = []
        palettes = [:]
    }

    // MARK: Escaneo e importación

    func scan(force: Bool = false) async {
        if scanning {
            rescanRequested = true
            forceRescanRequested = forceRescanRequested || force
            await withCheckedContinuation { continuation in
                scanWaiters.append(continuation)
            }
            return
        }
        scanning = true
        defer {
            scanning = false
            let waiters = scanWaiters
            scanWaiters.removeAll()
            waiters.forEach { $0.resume() }
        }
        var forceRead = force || UserDefaults.standard.integer(forKey: "schema") < Library.schema
        repeat {
            rescanRequested = false
            forceRead = forceRead || forceRescanRequested
            forceRescanRequested = false
            var found: [Track] = []
            for url in audioFiles(in: documents) {
                let id = relativePath(url)
                if !forceRead, let known = rawByID[id] {
                    found.append(known)
                } else {
                    var track = await read(url, id: id)
                    if let old = rawByID[id] { track.added = old.added }
                    found.append(track)
                }
            }
            forgetImages()
            setTracks(found)
            forceRead = false
        } while rescanRequested
        UserDefaults.standard.set(Library.schema, forKey: "schema")
        saveLibrary()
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
        let parent = destination.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            var target = destination
            var suffix = 2
            while fm.fileExists(atPath: target.path) {
                let stem = destination.deletingPathExtension().lastPathComponent
                let ext = destination.pathExtension
                let name = ext.isEmpty ? "\(stem) (\(suffix))" : "\(stem) (\(suffix)).\(ext)"
                target = parent.appendingPathComponent(name)
                suffix += 1
            }
            try fm.copyItem(at: source, to: target)
        } catch {
            print("RhythMuse import failed for \(source.lastPathComponent): \(error.localizedDescription)")
        }
    }

    // Copia un .lrc elegido a mano junto a la canción.
    @discardableResult
    func setLyrics(from source: URL, for track: Track) -> Bool {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        do {
            let bytes = try Data(contentsOf: source)
            try bytes.write(to: lyricsURL(for: track), options: .atomic)
            revision += 1
            return true
        } catch {
            print("RhythMuse lyrics import failed: \\(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    func saveLyrics(_ text: String, for track: Track) -> Bool {
        do {
            try text.write(to: lyricsURL(for: track), atomically: true, encoding: .utf8)
            revision += 1
            return true
        } catch {
            print("RhythMuse lyrics save failed: \\(error.localizedDescription)")
            return false
        }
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
        await readQuality(asset, into: &track)
        return track
    }

    private func readQuality(_ asset: AVURLAsset, into track: inout Track) async {
        guard let audio = (try? await asset.loadTracks(withMediaType: .audio))?.first else { return }
        if let rate = try? await audio.load(.estimatedDataRate), rate > 0 {
            track.bitrate = Int((Double(rate) / 1000).rounded())
        }
        guard let description = (try? await audio.load(.formatDescriptions))?.first,
              let info = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else { return }
        if info.mSampleRate > 0 { track.sampleRate = info.mSampleRate }
        let ext = (track.id as NSString).pathExtension.lowercased()
        switch info.mFormatID {
        case kAudioFormatMPEGLayer3: track.codec = "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: track.codec = "AAC"
        case kAudioFormatFLAC: track.codec = "FLAC"
        case kAudioFormatAppleLossless: track.codec = "ALAC"
        case kAudioFormatLinearPCM:
            track.codec = ext == "wav" ? "WAV" : (ext == "aif" || ext == "aiff" ? "AIFF" : "PCM")
            if info.mBitsPerChannel > 0 { track.bitDepth = Int(info.mBitsPerChannel) }
        default: break
        }
        // En FLAC y ALAC la profundidad de bits viene indicada en las banderas.
        if info.mFormatID == kAudioFormatFLAC || info.mFormatID == kAudioFormatAppleLossless {
            let depths: [AudioFormatFlags: Int] = [1: 16, 2: 20, 3: 24, 4: 32]
            track.bitDepth = depths[info.mFormatFlags]
        }
    }

    private func setTracks(_ list: [Track]) {
        rawByID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        publishTracks()
    }

    private func publishTracks() {
        let list = rawByID.values.map { raw -> Track in
            guard let edit = data.edits[raw.id] else { return raw }
            var track = raw
            if let title = edit.title { track.title = title }
            if let artist = edit.artist { track.artist = artist }
            if let album = edit.album { track.album = album }
            if let genre = edit.genre { track.genre = genre }
            return track
        }
        byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        tracks = list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func saveLibrary() { save(Array(rawByID.values), "library.json") }

    func delete(_ track: Track) {
        try? fm.removeItem(at: url(for: track))
        try? fm.removeItem(at: artURL(track.id))
        try? fm.removeItem(at: customURL(track.id))
        data.edits[track.id] = nil
        forgetImages()
        setTracks(rawByID.values.filter { $0.id != track.id })
        data.favorites.remove(track.id)
        data.history.removeAll { $0 == track.id }
        data.playCounts[track.id] = nil
        for i in data.playlists.indices { data.playlists[i].trackIDs.removeAll { $0 == track.id } }
        saveLibrary()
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

    // MARK: Respaldo

    func makeBackup() -> Data? {
        var backup = Backup(data: data)
        for track in tracks {
            if let cover = try? Data(contentsOf: customURL(track.id)) { backup.covers[track.id] = cover }
            if let bytes = try? Data(contentsOf: lyricsURL(for: track)) {
                let text = String(data: bytes, encoding: .utf8)
                    ?? String(data: bytes, encoding: .isoLatin1)
                if let text { backup.lyrics[track.id] = text }
            }
        }
        return try? JSONEncoder().encode(backup)
    }

    // Combina el respaldo con lo que ya hay; no borra favoritos, listas ni letras.
    func restore(_ bytes: Data) -> Bool {
        guard let backup = try? JSONDecoder().decode(Backup.self, from: bytes),
              backup.version == Backup.currentVersion else { return false }

        let byName = Dictionary(grouping: rawByID.keys) { ($0 as NSString).lastPathComponent }
        func match(_ id: String) -> String {
            if rawByID[id] != nil { return id }
            let same = byName[(id as NSString).lastPathComponent] ?? []
            return same.count == 1 ? same[0] : id
        }

        var merged = data
        merged.favorites.formUnion(backup.data.favorites.map(match))
        for var list in backup.data.playlists {
            list.trackIDs = list.trackIDs.map(match)
            if let i = merged.playlists.firstIndex(where: { $0.id == list.id }) {
                let extra = list.trackIDs.filter { !merged.playlists[i].trackIDs.contains($0) }
                merged.playlists[i].trackIDs += extra
            } else {
                merged.playlists.append(list)
            }
        }
        for id in backup.data.history.map(match) where !merged.history.contains(id) {
            merged.history.append(id)
        }
        merged.history = Array(merged.history.prefix(100))
        for (id, count) in backup.data.playCounts {
            let key = match(id)
            merged.playCounts[key] = max(merged.playCounts[key] ?? 0, count)
        }
        for (id, edit) in backup.data.edits where merged.edits[match(id)] == nil {
            merged.edits[match(id)] = edit
        }

        // Prepara y escribe los archivos antes de cambiar el estado en memoria.
        var pendingWrites: [(URL, Data)] = []
        for (id, cover) in backup.covers {
            let key = match(id)
            guard rawByID[key] != nil, !hasCustomCover(key) else { continue }
            pendingWrites.append((customURL(key), cover))
        }
        for (id, text) in backup.lyrics {
            let key = match(id)
            guard let track = byID[key] else { continue }
            let target = lyricsURL(for: track)
            if !fm.fileExists(atPath: target.path), let bytes = text.data(using: .utf8) {
                pendingWrites.append((target, bytes))
            }
        }

        var created: [URL] = []
        do {
            for (target, bytes) in pendingWrites {
                try fm.createDirectory(at: target.deletingLastPathComponent(),
                                       withIntermediateDirectories: true)
                try bytes.write(to: target, options: .atomic)
                created.append(target)
            }
            let metadata = try JSONEncoder().encode(merged)
            try metadata.write(to: support.appendingPathComponent("userdata.json"),
                               options: .atomic)
        } catch {
            for url in created { try? fm.removeItem(at: url) }
            return false
        }

        data = merged
        publishTracks()
        forgetImages()
        revision += 1
        return true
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
