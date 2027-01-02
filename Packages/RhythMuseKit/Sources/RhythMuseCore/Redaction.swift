import Foundation

// Keys often travel in the address of an API. They must not leave the phone in a shared setup.
public enum Redaction {
    private static let sensitive = ["key", "apikey", "api_key", "token", "access_token", "secret",
                                    "client_secret", "client_id", "auth", "password", "sig", "signature"]

    public static func address(_ text: String) -> String {
        let names = sensitive.joined(separator: "|")
        // A placeholder like {id} is part of the setup, not a secret, and stays.
        var result = text.replacingOccurrences(of: "([?&](?:\(names))=)(?!\\{[^}&#]*\\}(?:[&#]|$))[^&#]*", with: "$1",
                                               options: [.regularExpression, .caseInsensitive])
        // user:password@host
        result = result.replacingOccurrences(of: "(://)[^/@?#]+@", with: "$1", options: .regularExpression)
        return result
    }
}
