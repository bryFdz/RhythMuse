import Foundation

public enum ModuleAPI {
    public static let current = 1
}

public enum Capability: String, Codable, CaseIterable, Sendable {
    case musicSearch, lyrics, artwork, charts, share
}

public struct SettingField: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case text, secret, toggle
        case choice([String])
    }

    public let key: String
    public let label: String
    public let kind: Kind
    public let defaultValue: String

    public init(key: String, label: String, kind: Kind, defaultValue: String = "") {
        self.key = key
        self.label = label
        self.kind = kind
        self.defaultValue = defaultValue
    }
}

public struct ModuleDescriptor: Equatable, Sendable {
    public let id: String          // stable: settings and order are saved under it
    public let name: String
    public let summary: String
    public let version: String
    public let minimumAPI: Int
    public let capabilities: Set<Capability>
    public let settings: [SettingField]

    public init(id: String, name: String, summary: String, version: String, minimumAPI: Int = ModuleAPI.current,
                capabilities: Set<Capability>, settings: [SettingField] = []) {
        self.id = id
        self.name = name
        self.summary = summary
        self.version = version
        self.minimumAPI = minimumAPI
        self.capabilities = capabilities
        self.settings = settings
    }
}

// Enabled state, priority and saved values belong to the registry, not to the module.
public protocol RhythMuseModule: Sendable {
    var descriptor: ModuleDescriptor { get }
}

public protocol LyricsModule: RhythMuseModule {
    func lyrics(for query: TrackQuery) async throws -> LyricsAnswer?
}

public protocol ArtworkModule: RhythMuseModule {
    func covers(for query: TrackQuery) async throws -> [CoverResult]
}

public protocol MusicSourceModule: RhythMuseModule {
    func search(_ term: String) async throws -> [SongMatch]
}

public protocol ChartsModule: RhythMuseModule {
    func chart(country: String, kind: String) async throws -> [ChartSong]
}

public protocol ShareModule: RhythMuseModule {
    func send(_ message: String, to destination: ShareDestination) async throws -> SendOutcome
}
