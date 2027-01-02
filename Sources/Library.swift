import AVFoundation
import Combine
import CryptoKit
import RhythMuseCore
import RhythMusePersistence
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
    @Published private(set) var dataProblem = false   // userdata.json exists but cannot be read

    private var byID: [String: Track] = [:]
    private var rawByID: [String: Track] = [:]     // etiquetas tal como vienen en el archivo
    private var rescanRequested = false
    private var scanTask: Task<Void, Never>?
    private var forceRescanRequested = false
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

    private lazy var userFile = GuardedJSONFile<UserData>(
        url: support.appendingPathComponent("userdata.json"),
        isPlausible: Plausible.object(withAnyOf: ["favorites", "playlists"]))
    private lazy var libraryFile = GuardedJSONFile<[Track]>(url: support.appendingPathComponent("library.json"))

    init() {
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        try? fm.createDirectory(at: artDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: customDir, withIntermediateDirectories: true)
        loadUserData()
        loadLibraryCache()
    }

    // MARK: Saved files

    private func loadUserData() {
        switch userFile.load() {
        case .missing: dataProblem = false
        case .value(let saved):
            data = saved
            dataProblem = false
        case .failed: dataProblem = true
        }
    }

    // A cache of what is on disk: a damaged one is set aside (a copy is kept) and rebuilt.
    private func loadLibraryCache() {
        switch libraryFile.load() {
        case .missing: break
        case .value(let saved): setTracks(saved)
        case .failed(.damaged): try? libraryFile.startFresh()
        case .failed(.unreadable): break
        }
    }

    // True when changes can be saved. Otherwise nothing is changed, and the user is told.
    private func canEdit() -> Bool {
        if userFile.canSave { return true }
        Toast.shared.show(tr("No se guardó: tus datos no se pudieron leer"))
        return false
    }

    func retryUserData() {
        loadUserData()
        if libraryFile.problem != nil { loadLibraryCache() }
        publishTracks()
    }

    func startFreshUserData() {
        guard (try? userFile.startFresh()) != nil else { return }
        data = UserData()
        dataProblem = false
        saveUserData()
        publishTracks()
    }

    func restoreLastGoodUserData() {
        guard let saved = try? userFile.restoreLastGood() else { return }
        data = saved
        dataProblem = false
        publishTracks()
    }

    var unreadableUserData: Data? { userFile.rawBytes() }
    var hasLastGoodUserData: Bool { userFile.hasLastGood }

    // MARK: Consultas

    func track(_ id: String) -> Track? { byID[id] }
    func tracks(_ ids: [String]) -> [Track] { ids.compactMap { byID[$0] } }
    func url(for track: Track) -> URL { musicRoot.appendingPathComponent(track.id) }
    func lyricsURL(for track: Track) -> URL {
        lyricsRoot.appendingPathComponent(track.id).deletingPathExtension().appendingPathExtension("lrc")
    }

    var favorites: [Track] { tracks.filter { data.favorites.contains($0.id) } }
    var history: [Track] { tracks(data.history) }
    // Most played in the last 7 days, the latest play breaking ties.
    var weekTop: [Track] {
        let now = Date()
        let week = data.recentPlays.mapValues { $0.filter { now.timeIntervalSince($0) < 7 * 86400 } }
            .filter { !$0.value.isEmpty }
        return tracks.filter { week[$0.id] != nil }.sorted {
            let a = week[$0.id] ?? [], b = week[$1.id] ?? []
            return a.count != b.count ? a.count > b.count : (a.max() ?? now) > (b.max() ?? now)
        }
    }

    // Songs not heard for two weeks, starting with a different one each day.
    // Ones you have played or marked as favorite come before the rest.
    var rediscover: [Track] {
        let old = Date().addingTimeInterval(-14 * 86400)
        let latest = Set(data.history.prefix(20))
        let forgotten = tracks.filter {
            !latest.contains($0.id) && (data.lastPlayed[$0.id] ?? .distantPast) < old
        }
        let known = forgotten.filter { data.playCounts[$0.id] != nil || data.favorites.contains($0.id) }
        let pool = (known.isEmpty ? forgotten.filter { $0.added < old } : known).sorted { $0.id < $1.id }
        guard !pool.isEmpty else { return [] }
        let start = Int(Date().timeIntervalSince1970 / 86400) % pool.count
        return Array(pool[start...] + pool[..<start])
    }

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

    // Files app layout: Documents/Music holds the songs and Documents/Lyrics mirrors its folders.
    // A track id is its path inside Music, so ids match the ones saved before this layout.
    var musicRoot: URL { documents.appendingPathComponent("Music", isDirectory: true) }
    var lyricsRoot: URL { documents.appendingPathComponent("Lyrics", isDirectory: true) }

    private func lyricsDestination(forMusic url: URL) -> URL {
        lyricsRoot.appendingPathComponent(relativePath(url)).deletingPathExtension().appendingPathExtension("lrc")
    }

    private func writeLyricsFile(_ bytes: Data, to target: URL) -> Bool {
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: target, options: .atomic)
            return true
        } catch {
            return false
        }
    }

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
        guard canEdit(), let raw = rawByID[id] else { return }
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

    // If a scan is already running, ask for another pass and wait for it, so the caller
    // (import, pull to refresh) knows the new files are listed when this returns.
    func scan(force: Bool = false) async {
        if let running = scanTask {
            rescanRequested = true
            forceRescanRequested = forceRescanRequested || force
            await running.value
            return
        }
        let task = Task { await self.runScan(force: force) }
        scanTask = task
        await task.value
    }

    private func runScan(force: Bool) async {
        scanning = true
        // Cleared in the same turn the scan ends, so a request arriving right after is not lost.
        defer { scanning = false; scanTask = nil }
        organizeFiles()
        var forceRead = force || UserDefaults.standard.integer(forKey: "schema") < Library.schema
        repeat {
            rescanRequested = false
            forceRead = forceRead || forceRescanRequested
            forceRescanRequested = false
            var found: [Track] = []
            for url in audioFiles(in: musicRoot) {
                let id = relativePath(url)
                if !forceRead, let known = rawByID[id] {
                    found.append(known)
                } else {
                    var track = await read(url, id: id)
                    if let old = rawByID[id] { track.added = old.added }
                    found.append(track)
                }
            }
            let changed = forceRead || Set(found.map(\.id)) != Set(rawByID.keys)
            if changed {
                forgetImages()
                setTracks(found)
            }
            forceRead = false
        } while rescanRequested
        UserDefaults.standard.set(Library.schema, forKey: "schema")
        saveLibrary()
    }

    // MARK: File layout

    // Runs before every scan: moves whatever was dropped outside Music/Lyrics into place.
    // Nothing is overwritten with different content; clashes get a numbered name.
    private func organizeFiles() {
        migrateLayoutIfNeeded()
        for folder in [musicRoot, lyricsRoot] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // Loose items at the top level (copied with the Files app) and iOS's Inbox.
        for item in contents(of: documents) where !["Music", "Lyrics"].contains(item.lastPathComponent) {
            if item.lastPathComponent == "Inbox" {
                for inner in contents(of: item) { file(inner, into: musicRoot.appendingPathComponent(inner.lastPathComponent)) }
            } else {
                file(item, into: musicRoot.appendingPathComponent(item.lastPathComponent))
            }
        }
        // Lyrics left next to a song.
        for url in files(in: musicRoot) where url.pathExtension.lowercased() == "lrc" {
            placeLyrics(url, at: lyricsDestination(forMusic: url))
        }
    }

    // One time only: a user folder called Music or Lyrics must end up inside the new Music folder,
    // so the ids of the songs in it ("Music/song.mp3") stay the same.
    private func migrateLayoutIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: "layoutMigrated") else { return }
        var parked: [(URL, String)] = []
        for name in ["Music", "Lyrics"] {
            let folder = documents.appendingPathComponent(name, isDirectory: true)
            guard files(in: folder).contains(where: { Library.audioExtensions.contains($0.pathExtension.lowercased()) })
            else { continue }
            let temporary = documents.appendingPathComponent("migrating-" + name, isDirectory: true)
            if (try? fm.moveItem(at: folder, to: temporary)) != nil { parked.append((temporary, name)) }
        }
        try? fm.createDirectory(at: musicRoot, withIntermediateDirectories: true)
        for (temporary, name) in parked {
            try? fm.moveItem(at: temporary, to: musicRoot.appendingPathComponent(name, isDirectory: true))
        }
        UserDefaults.standard.set(true, forKey: "layoutMigrated")
    }

    // Moves a file or folder into the Music tree, merging folders. Files that are neither
    // audio nor lyrics stay where they are.
    private func file(_ source: URL, into target: URL) {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir) else { return }
        if isDir.boolValue {
            for inner in contents(of: source) { file(inner, into: target.appendingPathComponent(inner.lastPathComponent)) }
            if (try? fm.contentsOfDirectory(atPath: source.path))?.isEmpty == true { try? fm.removeItem(at: source) }
            return
        }
        let ext = source.pathExtension.lowercased()
        if ext == "lrc" {
            placeLyrics(source, at: lyricsDestination(forMusic: target))
        } else if Library.audioExtensions.contains(ext) {
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.contentsEqual(atPath: source.path, andPath: target.path) {
                try? fm.removeItem(at: source)      // exact copy already in the library
            } else {
                try? fm.moveItem(at: source, to: freeName(for: target))
            }
        }
    }

    // A newer .lrc replaces the old one, because copying it again means the user wants it.
    private func placeLyrics(_ source: URL, at target: URL) {
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: target.path) {
            guard modified(source) > modified(target) else { return }
            try? fm.removeItem(at: target)
        }
        try? fm.moveItem(at: source, to: target)
    }

    private func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    // The first name that is free, or the one where an identical file already is.
    private func copyName(for source: URL, preferred: URL) -> URL {
        var candidate = preferred
        var number = 2
        while fm.fileExists(atPath: candidate.path) {
            if fm.contentsEqual(atPath: source.path, andPath: candidate.path) { break }
            let name = preferred.deletingPathExtension().lastPathComponent + " \(number)"
            candidate = preferred.deletingLastPathComponent().appendingPathComponent(name)
                .appendingPathExtension(preferred.pathExtension)
            number += 1
        }
        return candidate
    }

    private func freeName(for url: URL) -> URL {
        var candidate = url
        var number = 2
        while fm.fileExists(atPath: candidate.path) {
            let name = url.deletingPathExtension().lastPathComponent + " \(number)"
            candidate = url.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(url.pathExtension)
            number += 1
        }
        return candidate
    }

    private func contents(of folder: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    }

    private func files(in folder: URL) -> [URL] {
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                         options: [.skipsHiddenFiles]) else { return [] }
        return walker.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
    }

    func importFiles(_ urls: [URL]) async {
        let access = urls.map { $0.startAccessingSecurityScopedResource() }
        defer { for (url, granted) in zip(urls, access) where granted { url.stopAccessingSecurityScopedResource() } }
        var renamed: [String: URL] = [:]      // source path without extension -> new name of that song
        var failed = 0
        for url in lyricsLast(urls) {
            var isDir: ObjCBool = false
            fm.fileExists(atPath: url.path, isDirectory: &isDir)
            let destination = musicRoot.appendingPathComponent(url.lastPathComponent)
            if isDir.boolValue {
                copyFolder(url, to: destination, renamed: &renamed, failed: &failed)
            } else if !copyIfMissing(url, to: destination, renamed: &renamed) {
                failed += 1
            }
        }
        await scan()
        revision += 1
        if failed > 0 { Toast.shared.show(trf("No se pudieron importar %d archivos", failed)) }
    }

    private func lyricsLast(_ urls: [URL]) -> [URL] {
        urls.filter { $0.pathExtension.lowercased() != "lrc" } + urls.filter { $0.pathExtension.lowercased() == "lrc" }
    }

    private func copyFolder(_ source: URL, to destination: URL, renamed: inout [String: URL], failed: inout Int) {
        try? fm.createDirectory(at: destination, withIntermediateDirectories: true)
        guard let items = try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isDirectoryKey]) else {
            failed += 1
            return
        }
        for item in lyricsLast(items) {
            let target = destination.appendingPathComponent(item.lastPathComponent)
            if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                copyFolder(item, to: target, renamed: &renamed, failed: &failed)
            } else if !copyIfMissing(item, to: target, renamed: &renamed) {
                failed += 1
            }
        }
    }

    // False only when the file should have been copied and could not.
    private func copyIfMissing(_ source: URL, to destination: URL, renamed: inout [String: URL]) -> Bool {
        let ext = source.pathExtension.lowercased()
        guard Library.audioExtensions.contains(ext) || ext == "lrc" else { return true }
        var destination = destination
        if ext == "lrc", let song = renamed[source.deletingPathExtension().path] {
            destination = song.deletingPathExtension().appendingPathExtension("lrc")
        }
        var target = ext == "lrc" ? lyricsDestination(forMusic: destination) : destination
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if ext == "lrc" {
                // The lyrics already in the library win; a second copy would match no song.
                if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: source, to: target) }
                return true
            }
            // Same name: keep both, unless it is the very same file imported again.
            target = copyName(for: source, preferred: target)
            if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: source, to: target) }
            if target != destination { renamed[source.deletingPathExtension().path] = target }
            return true
        } catch {
            return false
        }
    }

    // Copies a hand-picked .lrc into the Lyrics folder.
    @discardableResult
    func setLyrics(from source: URL, for track: Track) -> Bool {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        guard let bytes = try? Data(contentsOf: source),
              writeLyricsFile(bytes, to: lyricsURL(for: track)) else { return false }
        revision += 1
        return true
    }

    @discardableResult
    func saveLyrics(_ text: String, for track: Track) -> Bool {
        guard writeLyricsFile(Data(text.utf8), to: lyricsURL(for: track)) else { return false }
        revision += 1
        return true
    }

    private func audioFiles(in folder: URL) -> [URL] {
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: nil,
                                         options: [.skipsHiddenFiles]) else { return [] }
        return walker.compactMap { $0 as? URL }
            .filter { Library.audioExtensions.contains($0.pathExtension.lowercased()) }
    }

    private func relativePath(_ url: URL) -> String {
        let base = musicRoot.resolvingSymlinksInPath().pathComponents.count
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

    private func saveLibrary() { try? libraryFile.save(Array(rawByID.values)) }

    func delete(_ list: [Track]) {
        let ids = Set(list.map(\.id))
        let remaining = rawByID.values.filter { !ids.contains($0.id) }
        // A .lrc shared with a song that stays (same name, other format) is kept.
        let stillUsed = Set(remaining.map { lyricsURL(for: $0) })
        for track in list {
            try? fm.removeItem(at: url(for: track))
            try? fm.removeItem(at: artURL(track.id))
            try? fm.removeItem(at: customURL(track.id))
            if !stillUsed.contains(lyricsURL(for: track)) { try? fm.removeItem(at: lyricsURL(for: track)) }
        }
        forgetImages()
        setTracks(remaining)
        // The songs are gone either way; the saved data is only touched if it could be read.
        guard userFile.canSave else {
            saveLibrary()
            return
        }
        var updated = data
        updated.favorites.subtract(ids)
        updated.history.removeAll { ids.contains($0) }
        for id in ids {
            updated.playCounts[id] = nil
            updated.recentPlays[id] = nil
            updated.lastPlayed[id] = nil
            updated.edits[id] = nil
        }
        for i in updated.playlists.indices { updated.playlists[i].trackIDs.removeAll { ids.contains($0) } }
        data = updated
        saveLibrary()
        saveUserData()
    }

    // MARK: Batch actions

    func setFavorite(_ ids: [String], _ favorite: Bool) {
        guard canEdit() else { return }
        if favorite { data.favorites.formUnion(ids) } else { data.favorites.subtract(ids) }
        saveUserData()
        Toast.shared.show(tr(favorite ? "Añadida a favoritos" : "Quitada de favoritos"))
    }

    func add(_ ids: [String], to playlistID: UUID) {
        guard canEdit(), let i = data.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        let present = Set(data.playlists[i].trackIDs)
        data.playlists[i].trackIDs += ids.filter { !present.contains($0) }
        saveUserData()
        Toast.shared.show(tr("Añadida a la lista"))
    }

    func remove(_ ids: Set<String>, from playlistID: UUID) {
        guard canEdit(), let i = data.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
        data.playlists[i].trackIDs.removeAll { ids.contains($0) }
        saveUserData()
    }

    // MARK: Favoritos, historial y listas

    func isFavorite(_ id: String) -> Bool { data.favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        guard canEdit() else { return }
        let added = data.favorites.remove(id) == nil
        if added { data.favorites.insert(id) }
        saveUserData()
        Toast.shared.show(tr(added ? "Añadida a favoritos" : "Quitada de favoritos"))
    }

    func registerPlay(_ id: String) {
        guard userFile.canSave else { return }
        var updated = data
        updated.history.removeAll { $0 == id }
        updated.history.insert(id, at: 0)
        if updated.history.count > 100 { updated.history.removeLast(updated.history.count - 100) }
        updated.playCounts[id, default: 0] += 1
        let now = Date()
        updated.lastPlayed[id] = now
        updated.recentPlays = updated.recentPlays.mapValues { $0.filter { now.timeIntervalSince($0) < 7 * 86400 } }
            .filter { !$0.value.isEmpty }
        updated.recentPlays[id, default: []].append(now)
        data = updated
        saveUserData()
    }

    func createPlaylist(_ name: String, with trackIDs: [String] = []) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, canEdit() else { return }
        var list = Playlist(name: clean)
        list.trackIDs = trackIDs
        data.playlists.append(list)
        saveUserData()
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, canEdit(), let i = data.playlists.firstIndex(where: { $0.id == id }) else { return }
        data.playlists[i].name = clean
        saveUserData()
    }

    func deletePlaylist(_ id: UUID) {
        guard canEdit() else { return }
        data.playlists.removeAll { $0.id == id }
        saveUserData()
    }

    func remove(_ trackID: String, from playlistID: UUID) {
        guard canEdit(), let i = data.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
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
        guard canEdit() else { return nil }       // a backup of unread data would be empty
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
        guard userFile.canSave,
              let backup = try? JSONDecoder().decode(Backup.self, from: bytes),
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
        for (id, dates) in backup.data.recentPlays {
            let key = match(id)
            merged.recentPlays[key] = Array(Set((merged.recentPlays[key] ?? []) + dates)).sorted()
        }
        for (id, date) in backup.data.lastPlayed {
            let key = match(id)
            merged.lastPlayed[key] = max(merged.lastPlayed[key] ?? date, date)
        }
        for (id, edit) in backup.data.edits where merged.edits[match(id)] == nil {
            merged.edits[match(id)] = edit
        }

        // Write the files before changing anything in memory, so a failure leaves no half restore.
        var pendingWrites: [(URL, Data)] = []
        for (id, cover) in backup.covers where !hasCustomCover(match(id)) {
            // Also for songs not copied yet: the cover applies when they arrive.
            pendingWrites.append((customURL(match(id)), cover))
        }
        for (id, text) in backup.lyrics {
            let key = match(id)
            guard let track = byID[key] else { continue }
            let target = lyricsURL(for: track)
            if !fm.fileExists(atPath: target.path) {
                pendingWrites.append((target, Data(text.utf8)))
            }
        }

        var created: [URL] = []
        do {
            for (target, bytes) in pendingWrites {
                let existed = fm.fileExists(atPath: target.path)
                try fm.createDirectory(at: target.deletingLastPathComponent(),
                                       withIntermediateDirectories: true)
                try bytes.write(to: target, options: .atomic)
                if !existed { created.append(target) }
            }
            try userFile.save(merged)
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

    private func saveUserData() { try? userFile.save(data) }
}
