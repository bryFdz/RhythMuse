import Foundation
import Testing
@testable import RhythMuseImport
import RhythMuseCore

private struct Place {
    let folders: MusicFolders
    let outside: URL

    init() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        folders = MusicFolders(documents: root.appendingPathComponent("Documents"))
        outside = root.appendingPathComponent("outside")
        for url in [folders.music, folders.lyrics, outside] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    @discardableResult
    func write(_ text: String, _ url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
}

@Test func aDifferentSongWithTheSameNameIsKeptWithItsLyrics() throws {
    let place = Place()
    try place.write("old", place.folders.music.appendingPathComponent("song.mp3"))
    let song = try place.write("new", place.outside.appendingPathComponent("song.mp3"))
    let words = try place.write("words", place.outside.appendingPathComponent("song.lrc"))
    #expect(SongImporter(folders: place.folders).importItems([words, song]) == 0)
    #expect(place.read(place.folders.music.appendingPathComponent("song.mp3")) == "old")
    #expect(place.read(place.folders.music.appendingPathComponent("song 2.mp3")) == "new")
    #expect(place.read(place.folders.lyrics.appendingPathComponent("song 2.lrc")) == "words")
}

@Test func theSameSongIsNotDuplicated() throws {
    let place = Place()
    let song = try place.write("same", place.outside.appendingPathComponent("song.mp3"))
    let importer = SongImporter(folders: place.folders)
    _ = importer.importItems([song])
    _ = importer.importItems([song])
    #expect(try FileManager.default.contentsOfDirectory(atPath: place.folders.music.path) == ["song.mp3"])
}

@Test func lyricsAlreadyInTheLibraryWin() throws {
    let place = Place()
    try place.write("mine", place.folders.lyrics.appendingPathComponent("song.lrc"))
    let words = try place.write("theirs", place.outside.appendingPathComponent("song.lrc"))
    _ = SongImporter(folders: place.folders).importItems([words])
    #expect(place.read(place.folders.lyrics.appendingPathComponent("song.lrc")) == "mine")
}

@Test func looseFilesAreFiledAndOthersStay() throws {
    let place = Place()
    let documents = place.folders.documents
    try place.write("s", documents.appendingPathComponent("Album/one.flac"))
    try place.write("l", documents.appendingPathComponent("Album/one.lrc"))
    try place.write("n", documents.appendingPathComponent("notes.txt"))
    FileOrganizer(folders: place.folders).organize()
    #expect(place.read(place.folders.music.appendingPathComponent("Album/one.flac")) == "s")
    #expect(place.read(place.folders.lyrics.appendingPathComponent("Album/one.lrc")) == "l")
    #expect(place.read(documents.appendingPathComponent("notes.txt")) == "n")
}

@Test func anOldMusicFolderKeepsItsIds() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let folders = MusicFolders(documents: root)
    let old = root.appendingPathComponent("Music/song.mp3")
    try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("s".utf8).write(to: old)
    FileOrganizer(folders: folders).migrateLayout()
    let files = folders.audioFiles()
    #expect(files.map { folders.relativePath($0) } == ["Music/song.mp3"])
}
