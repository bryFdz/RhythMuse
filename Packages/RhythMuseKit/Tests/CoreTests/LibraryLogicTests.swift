import Foundation
import Testing
@testable import RhythMuseCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func song(_ id: String, added: Date = now) -> Track {
    Track(id: id, title: id, artist: "a", album: "b", duration: 1, added: added)
}

@Test func editsReplaceTagsAndResortTheList() {
    var data = UserData()
    data.setEdit(for: song("a"), title: "z", artist: " a ", album: "", genre: "Rock")
    #expect(data.edits["a"]?.title == "z")
    #expect(data.edits["a"]?.artist == nil)
    #expect(data.edits["a"]?.album == nil)
    let list = LibraryQueries.edited([song("a"), song("b")], edits: data.edits)
    #expect(list.map(\.id) == ["b", "a"])
    #expect(list.last?.genre == "Rock")
    data.setEdit(for: song("a"), title: "a", artist: "a", album: "b", genre: "")
    #expect(data.edits.isEmpty)
}

@Test func aPlayUpdatesHistoryCountsAndTheWeek() {
    var data = UserData()
    data.registerPlay("a", at: now.addingTimeInterval(-8 * 86400))
    data.registerPlay("b", at: now.addingTimeInterval(-60))
    data.registerPlay("b", at: now)
    #expect(data.history == ["b", "a"])
    #expect(data.playCounts == ["a": 1, "b": 2])
    #expect(data.recentPlays["a"] == nil)
    #expect(data.recentPlays["b"]?.count == 2)
    let tracks = [song("a"), song("b")]
    #expect(LibraryQueries.weekTop(tracks, data: data, now: now).map(\.id) == ["b"])
    #expect(LibraryQueries.mostPlayed(tracks, data: data).map(\.id) == ["b", "a"])
}

@Test func historyKeepsTheLastHundred() {
    var data = UserData()
    for number in 0..<130 { data.registerPlay("\(number)", at: now) }
    #expect(data.history.count == 100)
    #expect(data.history.first == "129")
}

@Test func rediscoverSkipsWhatWasJustHeard() {
    var data = UserData()
    data.registerPlay("heard", at: now)
    data.favorites = ["old"]
    let tracks = [song("heard"), song("old"), song("new")]
    #expect(LibraryQueries.rediscover(tracks, data: data, now: now).map(\.id) == ["old"])
}

@Test func playlistsAndForgettingSongs() {
    var data = UserData()
    let blank = data.createPlaylist("   ")
    let created = data.createPlaylist(" mix ", with: ["a"])
    #expect(!blank)
    #expect(created)
    let id = data.playlists[0].id
    #expect(data.playlists[0].name == "mix")
    let added = data.addToPlaylist(["a", "b"], id)
    #expect(added)
    #expect(data.playlists[0].trackIDs == ["a", "b"])
    let renamed = data.renamePlaylist(id, to: " ")
    #expect(!renamed)
    data.setFavorite(["a", "b"], true)
    let favorite = data.toggleFavorite("b")
    #expect(!favorite)
    data.registerPlay("a", at: now)
    data.forget(["a"])
    #expect(data.favorites.isEmpty)
    #expect(data.history.isEmpty)
    #expect(data.playCounts.isEmpty)
    #expect(data.playlists[0].trackIDs == ["b"])
    data.deletePlaylist(id)
    #expect(data.playlists.isEmpty)
}
