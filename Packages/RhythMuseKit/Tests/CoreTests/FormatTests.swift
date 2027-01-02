import Foundation
import Testing
@testable import RhythMuseCore

// Samples of what installed versions have on disk. If one of these fails, an update would lose data.
@Test func readsTheUserDataOfVersion20() throws {
    let old = #"{"favorites":["Rock/a.mp3"],"playlists":[{"id":"6F1B6E1E-52B5-4C7B-9C0B-2C0B2C1B7A11","name":"Viaje","trackIDs":["Rock/a.mp3"]}]}"#
    let data = try JSONDecoder().decode(UserData.self, from: Data(old.utf8))
    #expect(data.favorites == ["Rock/a.mp3"])
    #expect(data.playlists.first?.name == "Viaje")
    #expect(data.playCounts.isEmpty)
}

@Test func readsTheUserDataOfVersion23() throws {
    let saved = #"{"favorites":[],"playlists":[],"history":["b.flac"],"playCounts":{"b.flac":3},"edits":{"b.flac":{"title":"Nuevo"}},"recentPlays":{"b.flac":[780000000]},"lastPlayed":{"b.flac":780000000}}"#
    let data = try JSONDecoder().decode(UserData.self, from: Data(saved.utf8))
    #expect(data.playCounts["b.flac"] == 3)
    #expect(data.edits["b.flac"]?.title == "Nuevo")
    #expect(data.lastPlayed["b.flac"] == Date(timeIntervalSinceReferenceDate: 780000000))
}

@Test func readsTheLibraryFile() throws {
    let saved = #"[{"id":"b.flac","title":"B","artist":"X","album":"Y","duration":61.5,"added":780000000,"codec":"FLAC","bitDepth":24,"sampleRate":96000}]"#
    let tracks = try JSONDecoder().decode([Track].self, from: Data(saved.utf8))
    #expect(tracks.first?.isHiRes == true)
}

@Test func sharedAddressesCarryNoKeys() {
    #expect(Redaction.address("https://a.io/s?q={query}&api_key=SECRET&page=1") == "https://a.io/s?q={query}&api_key=&page=1")
    #expect(Redaction.address("https://a.io/s?key={id}&token=SECRET") == "https://a.io/s?key={id}&token=")
    #expect(Redaction.address("https://user:pass@a.io/x") == "https://a.io/x")
    #expect(Redaction.address("https://a.io/s?term={query}") == "https://a.io/s?term={query}")
}
