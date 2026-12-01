import Foundation

/// A command that opens a web address instead of running a file. The template may
/// hold one `{argument}` placeholder, which receives the typed text.
public enum WebLink {
    public static let placeholder = "{argument}"

    /// Everything outside this set is percent-encoded, so typed text can never add
    /// a path, a query separator, a fragment or a second host to the address.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func validate(template: String, requiresArgument: Bool) throws {
        let parts = template.components(separatedBy: placeholder)
        let count = parts.count - 1
        guard !template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConfigError.invalid("A link needs a web address.")
        }
        if requiresArgument {
            guard count == 1 else {
                throw ConfigError.invalid("The address must contain \(placeholder) exactly once to receive the typed text.")
            }
        } else if count > 0 {
            throw ConfigError.invalid("Turn on the text argument, or remove \(placeholder) from the address.")
        }
        // The placeholder may only appear after the host, never in the scheme, user or host.
        if requiresArgument, let range = template.range(of: placeholder) {
            guard let schemeEnd = template.range(of: "://"), schemeEnd.upperBound <= range.lowerBound,
                  let authorityEnd = template[schemeEnd.upperBound...].firstIndex(where: { "/?#".contains($0) }),
                  authorityEnd <= range.lowerBound else {
                throw ConfigError.invalid("\(placeholder) can only be used after the host name.")
            }
        }
        guard url(from: parts.joined(separator: "x")) != nil else {
            throw ConfigError.invalid("Enter one http or https address without spaces, for example https://example.com/search?q=\(placeholder).")
        }
    }

    /// The address to open, or nil when the template is invalid or the argument is
    /// empty although the template needs one.
    public static func resolve(template: String, argument: String?) -> URL? {
        guard template.contains(placeholder) else { return url(from: template) }
        guard let text = argument?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let encoded = text.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        return url(from: template.replacingOccurrences(of: placeholder, with: encoded))
    }

    private static func url(from text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace),
              let url = URL(string: text, encodingInvalidCharacters: false),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }
}
