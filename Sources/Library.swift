import Combine
import RhythMuseCore
import RhythMuseImport
import RhythMuseLibrary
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
    private static let schema = 3

    let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private let artDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("art")

    private var folders: MusicFolders { MusicFolders(documents: documents) }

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
    func url(for track: Track) -> URL { folders.url(forID: track.id) }
    func lyricsURL(for track: Track) -> URL { folders.lyricsURL(forID: track.id) }

    var favorites: [Track] { tracks.filter { data.favorites.contains($0.id) } }
    var history: [Track] { tracks(data.history) }
    var weekTop: [Track] { LibraryQueries.weekTop(tracks, data: data) }
    var rediscover: [Track] { LibraryQueries.rediscover(tracks, data: data) }
    var recentlyAdded: [Track] { LibraryQueries.recentlyAdded(tracks) }
    var mostPlayed: [Track] { LibraryQueries.mostPlayed(tracks, data: data) }

    var albums: [TrackGroup] { LibraryQueries.groups(tracks) { $0.album } }
    var artists: [TrackGroup] { LibraryQueries.groups(tracks) { $0.artist } }
    var genres: [TrackGroup] { LibraryQueries.groups(tracks) { $0.genre ?? "Sin género" } }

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

    var musicRoot: URL { folders.music }
    var lyricsRoot: URL { folders.lyrics }

    private func artURL(_ id: String) -> URL { artDir.appendingPathComponent(CoverFiles.name(for: id)) }
    private func customURL(_ id: String) -> URL { customDir.appendingPathComponent(CoverFiles.name(for: id)) }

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
        data.setEdit(for: raw, title: title, artist: artist, album: album, genre: genre)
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
            for url in folders.audioFiles() {
                let id = folders.relativePath(url)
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

    // Runs before every scan: moves whatever was dropped outside Music/Lyrics into place.
    private func organizeFiles() {
        let organizer = FileOrganizer(folders: folders)
        if !UserDefaults.standard.bool(forKey: "layoutMigrated") {
            organizer.migrateLayout()
            UserDefaults.standard.set(true, forKey: "layoutMigrated")
        }
        organizer.organize()
    }

    func importFiles(_ urls: [URL]) async {
        let access = urls.map { $0.startAccessingSecurityScopedResource() }
        defer { for (url, granted) in zip(urls, access) where granted { url.stopAccessingSecurityScopedResource() } }
        let failed = SongImporter(folders: folders).importItems(urls)
        await scan()
        revision += 1
        if failed > 0 { Toast.shared.show(trf("No se pudieron importar %d archivos", failed)) }
    }

    // Copies a hand-picked .lrc into the Lyrics folder.
    @discardableResult
    func setLyrics(from source: URL, for track: Track) -> Bool {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        guard let bytes = try? Data(contentsOf: source),
              SongFiles.writeLyrics(bytes, to: lyricsURL(for: track)) else { return false }
        revision += 1
        return true
    }

    @discardableResult
    func saveLyrics(_ text: String, for track: Track) -> Bool {
        guard SongFiles.writeLyrics(Data(text.utf8), to: lyricsURL(for: track)) else { return false }
        revision += 1
        return true
    }

    private func read(_ url: URL, id: String) async -> Track {
        let found = await MetadataReader.read(url, id: id)
        for bytes in found.artwork {
            guard let image = UIImage(data: bytes) else { continue }
            try? resized(image, maximum: 1200).jpegData(compressionQuality: 0.85)?.write(to: artURL(id))
        }
        return found.track
    }

    private func setTracks(_ list: [Track]) {
        rawByID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        publishTracks()
    }

    private func publishTracks() {
        let list = LibraryQueries.edited(rawByID.values, edits: data.edits)
        byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        tracks = list
    }

    private func saveLibrary() { try? libraryFile.save(Array(rawByID.values)) }

    func delete(_ list: [Track]) {
        let ids = Set(list.map(\.id))
        let remaining = rawByID.values.filter { !ids.contains($0.id) }
        SongFiles.delete(ids, keeping: remaining.map(\.id), folders: folders)
        for id in ids {
            try? fm.removeItem(at: artURL(id))
            try? fm.removeItem(at: customURL(id))
        }
        forgetImages()
        setTracks(remaining)
        saveLibrary()
        // The songs are gone either way; the saved data is only touched if it could be read.
        guard userFile.canSave else { return }
        data.forget(ids)
        saveUserData()
    }

    // MARK: Batch actions

    func setFavorite(_ ids: [String], _ favorite: Bool) {
        guard canEdit() else { return }
        data.setFavorite(ids, favorite)
        saveUserData()
        Toast.shared.show(tr(favorite ? "Añadida a favoritos" : "Quitada de favoritos"))
    }

    func add(_ ids: [String], to playlistID: UUID) {
        guard canEdit(), data.addToPlaylist(ids, playlistID) else { return }
        saveUserData()
        Toast.shared.show(tr("Añadida a la lista"))
    }

    func remove(_ ids: Set<String>, from playlistID: UUID) {
        guard canEdit(), data.removeFromPlaylist(ids, playlistID) else { return }
        saveUserData()
    }

    // MARK: Favoritos, historial y listas

    func isFavorite(_ id: String) -> Bool { data.favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        guard canEdit() else { return }
        let added = data.toggleFavorite(id)
        saveUserData()
        Toast.shared.show(tr(added ? "Añadida a favoritos" : "Quitada de favoritos"))
    }

    func registerPlay(_ id: String) {
        guard userFile.canSave else { return }
        data.registerPlay(id)
        saveUserData()
    }

    func createPlaylist(_ name: String, with trackIDs: [String] = []) {
        guard canEdit(), data.createPlaylist(name, with: trackIDs) else { return }
        saveUserData()
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        guard canEdit(), data.renamePlaylist(id, to: name) else { return }
        saveUserData()
    }

    func deletePlaylist(_ id: UUID) {
        guard canEdit() else { return }
        data.deletePlaylist(id)
        saveUserData()
    }

    func remove(_ trackID: String, from playlistID: UUID) {
        remove([trackID], from: playlistID)
    }

    // MARK: Almacenamiento

    func storageUse() -> StorageUse {
        StorageUse.measure(documents: documents, covers: artDir)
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
        let folders = self.folders
        let backup = Backup.make(data: data, trackIDs: tracks.map(\.id), coverURL: { self.customURL($0) },
                                 lyricsURL: { folders.lyricsURL(forID: $0) })
        return try? JSONEncoder().encode(backup)
    }

    // Combina el respaldo con lo que ya hay; no borra favoritos, listas ni letras.
    func restore(_ bytes: Data) -> Bool {
        guard userFile.canSave, let backup = Backup.decode(bytes) else { return false }
        let folders = self.folders, file = userFile
        guard let merged = try? backup.restore(into: data, knownIDs: Set(rawByID.keys),
                                               coverURL: { self.customURL($0) },
                                               lyricsURL: { folders.lyricsURL(forID: $0) },
                                               save: { try file.save($0) }) else { return false }
        data = merged
        publishTracks()
        forgetImages()
        revision += 1
        return true
    }

    // MARK: Persistencia

    private func saveUserData() { try? userFile.save(data) }
}
