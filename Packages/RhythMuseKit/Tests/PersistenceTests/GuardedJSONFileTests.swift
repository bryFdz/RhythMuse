import Foundation
import Testing
@testable import RhythMusePersistence
import RhythMuseCore

private func scratch() -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appendingPathComponent("userdata.json")
}

private func userFile(_ url: URL) -> GuardedJSONFile<UserData> {
    GuardedJSONFile(url: url, isPlausible: Plausible.object(withAnyOf: ["favorites", "playlists"]))
}

@Test func aMissingFileIsAFirstRun() throws {
    let file = userFile(scratch())
    guard case .missing = file.load() else { Issue.record("expected missing"); return }
    try file.save(UserData())
    #expect(file.canSave)
}

@Test func nothingIsSavedBeforeLoading() {
    let file = userFile(scratch())
    #expect(throws: GuardedJSONFile<UserData>.SaveError.locked) { try file.save(UserData()) }
}

@Test(arguments: ["{ not json", "", "{}", #"{"other":1}"#, #"{"favorites":5}"#, "[]"])
func aDamagedFileIsNeverOverwritten(contents: String) throws {
    let url = scratch()
    try Data(contents.utf8).write(to: url)
    let file = userFile(url)
    guard case .failed(.damaged) = file.load() else { Issue.record("expected damaged"); return }
    #expect(throws: GuardedJSONFile<UserData>.SaveError.locked) { try file.save(UserData()) }
    #expect(try Data(contentsOf: url) == Data(contents.utf8))
    #expect(try Data(contentsOf: file.damagedCopyURL) == Data(contents.utf8))
}

@Test func aFileThatCannotBeReadIsLockedAndCanBeRetried() throws {
    let url = scratch()
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)   // reading it fails
    let file = userFile(url)
    guard case .failed(.unreadable) = file.load() else { Issue.record("expected unreadable"); return }
    #expect(!file.canSave)
    try FileManager.default.removeItem(at: url)
    try Data(#"{"favorites":["a"]}"#.utf8).write(to: url)
    guard case .value(let data) = file.load() else { Issue.record("expected value"); return }
    #expect(data.favorites == ["a"])
    #expect(file.canSave)
}

@Test func startingOverKeepsTheOldFile() throws {
    let url = scratch()
    try Data("broken".utf8).write(to: url)
    let file = userFile(url)
    file.load()
    try file.startFresh()
    try file.save(UserData())
    let kept = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
    #expect(kept.contains { $0.hasPrefix("userdata.json.damaged") })
}

@Test func theLastGoodCopyCanBeRestored() throws {
    let url = scratch()
    try Data(#"{"favorites":["a"]}"#.utf8).write(to: url)
    userFile(url).load()
    try Data("broken".utf8).write(to: url)
    let file = userFile(url)
    file.load()
    #expect(file.hasLastGood)
    #expect(try file.restoreLastGood().favorites == ["a"])
    #expect(file.canSave)
}

@Test func whatWasSavedLastCanBeRestored() throws {
    let url = scratch()
    let file = userFile(url)
    file.load()
    var data = UserData()
    data.favorites = ["b"]
    try file.save(data)
    try Data("broken".utf8).write(to: url)
    file.load()
    #expect(try file.restoreLastGood().favorites == ["b"])
}

@Test func startingOverKeepsTheLastGoodCopy() throws {
    let url = scratch()
    try Data(#"{"favorites":["a"]}"#.utf8).write(to: url)
    let file = userFile(url)
    file.load()
    try file.startFresh()
    try file.save(UserData())
    let kept = url.appendingPathExtension("previous")
    #expect(try Data(contentsOf: kept) == Data(#"{"favorites":["a"]}"#.utf8))
}
