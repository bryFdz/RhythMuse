import CryptoKit
import Foundation

// Cover files are named after the song id, so any character in a path is safe.
public enum CoverFiles {
    public static func name(for id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }
}
