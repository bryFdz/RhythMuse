import Foundation
import Testing
@testable import RhythMuseLibrary
import RhythMuseCore

private func scratch() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

// One tenth of a second of silence: 16-bit mono PCM at 8 kHz.
private func wave() -> Data {
    func number(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8((value >> (8 * $0)) & 0xff) } }
    let samples = [UInt8](repeating: 0, count: 1600)
    var bytes = Array("RIFF".utf8) + number(36 + samples.count, 4) + Array("WAVEfmt ".utf8)
    bytes += number(16, 4) + number(1, 2) + number(1, 2) + number(8000, 4) + number(16000, 4)
    bytes += number(2, 2) + number(16, 2) + Array("data".utf8) + number(samples.count, 4) + samples
    return Data(bytes)
}

@Test func aFileWithoutTagsUsesItsNameAndReportsItsQuality() async throws {
    let url = scratch().appendingPathComponent("Silence.wav")
    try wave().write(to: url)
    let read = await MetadataReader.read(url, id: "Silence.wav")
    #expect(read.track.title == "Silence")
    #expect(read.track.artist == "Artista desconocido")
    #expect(read.track.codec == "WAV")
    #expect(read.track.sampleRate == 8000)
    #expect(read.track.bitDepth == 16)
    #expect(abs(read.track.duration - 0.1) < 0.01)
    #expect(read.artwork.isEmpty)
}

@Test func deletingASongKeepsLyricsAnotherOneUses() throws {
    let folders = MusicFolders(documents: scratch())
    for name in ["a.mp3", "a.flac", "b.mp3"] {
        #expect(SongFiles.writeLyrics(Data("s".utf8), to: folders.url(forID: name)))
    }
    for name in ["a.mp3", "b.mp3"] {
        #expect(SongFiles.writeLyrics(Data("l".utf8), to: folders.lyricsURL(forID: name)))
    }
    SongFiles.delete(["a.mp3", "b.mp3"], keeping: ["a.flac"], folders: folders)
    let fm = FileManager.default
    #expect(!fm.fileExists(atPath: folders.url(forID: "a.mp3").path))
    #expect(fm.fileExists(atPath: folders.lyricsURL(forID: "a.flac").path))
    #expect(!fm.fileExists(atPath: folders.lyricsURL(forID: "b.mp3").path))
}
