import Foundation
import Testing
@testable import RhythMusePersistence
import RhythMuseCore

private func folder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private struct Nope: Error {}

@Test func onlyKnownBackupVersionsAreAccepted() throws {
    var backup = Backup(data: UserData())
    #expect(Backup.decode(try JSONEncoder().encode(backup)) != nil)
    backup.version = 2
    #expect(Backup.decode(try JSONEncoder().encode(backup)) == nil)
    #expect(Backup.decode(Data("{}".utf8)) == nil)
}

@Test func restoringAddsWithoutRemoving() {
    var current = UserData()
    current.favorites = ["keep.mp3"]
    current.playCounts = ["new/a.mp3": 5]
    var old = UserData()
    old.favorites = ["old/a.mp3"]
    old.playCounts = ["old/a.mp3": 2]
    let merged = Backup(data: old).merged(into: current, knownIDs: ["keep.mp3", "new/a.mp3"])
    #expect(merged.favorites == ["keep.mp3", "new/a.mp3"])
    #expect(merged.playCounts["new/a.mp3"] == 5)
}

@Test func restoreWritesMissingFilesAndKeepsExistingOnes() throws {
    let root = folder()
    let cover: (String) -> URL = { root.appendingPathComponent("c-" + $0) }
    let lyrics: (String) -> URL = { root.appendingPathComponent("l-" + $0) }
    try Data("mine".utf8).write(to: lyrics("a"))
    var backup = Backup(data: UserData())
    backup.covers = ["a": Data("cover".utf8), "notyet": Data("later".utf8)]
    backup.lyrics = ["a": "theirs", "b": "words", "notyet": "x"]
    var saved = false
    _ = try backup.restore(into: UserData(), knownIDs: ["a", "b"], coverURL: cover, lyricsURL: lyrics) { _ in
        saved = true
    }
    #expect(saved)
    #expect(try String(contentsOf: lyrics("a"), encoding: .utf8) == "mine")
    #expect(try String(contentsOf: lyrics("b"), encoding: .utf8) == "words")
    #expect(!FileManager.default.fileExists(atPath: lyrics("notyet").path))
    #expect(FileManager.default.fileExists(atPath: cover("notyet").path))
}

@Test func aFailedRestoreLeavesNothingBehind() {
    let root = folder()
    var backup = Backup(data: UserData())
    backup.covers = ["a": Data("cover".utf8)]
    #expect(throws: Nope.self) {
        _ = try backup.restore(into: UserData(), knownIDs: ["a"],
                               coverURL: { root.appendingPathComponent("c-" + $0) },
                               lyricsURL: { root.appendingPathComponent("l-" + $0) }) { _ in throw Nope() }
    }
    #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("c-a").path))
}

@Test func coverFileNamesStayTheSame() {
    // Names used by earlier versions: SHA-256 of the id.
    #expect(CoverFiles.name(for: "abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad.jpg")
}
