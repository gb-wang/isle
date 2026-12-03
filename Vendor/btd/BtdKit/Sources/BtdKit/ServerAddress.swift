import Foundation

/// Normalizes a server address typed by a person or passed on the command line
/// into the canonical URL the client uses.
///
/// The rules match `BtdSession`: HTTPS anywhere, plain HTTP only on loopback.
/// A missing scheme is inferred, so `127.0.0.1:3000` becomes
/// `http://127.0.0.1:3000` and `btd.gbwang.me` becomes `https://btd.gbwang.me`.
/// The result carries no trailing slash, because the session key and the
/// Keychain entry are derived from this exact string: two spellings of one
/// server must not become two accounts.
public enum ServerAddress {
    /// Loopback hosts that may be reached over plain HTTP.
    ///
    /// `BtdSession` applies the same rule, so an address this accepts is never
    /// rejected later as insecure. Keep both lists in step.
    public static func isLoopback(host: String) -> Bool {
        ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
    }

    /// The host part of an address written without a scheme.
    static func hostPart(of text: String) -> String {
        let head = text.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? text
        if head.hasPrefix("["), let close = head.firstIndex(of: "]") { return String(head[head.startIndex...close]) }
        return String(head.split(separator: ":", maxSplits: 1).first ?? "")
    }

    /// The spelling used for the session key: no trailing slash.
    public static func canonical(_ url: URL) -> String {
        var text = url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    public static func same(_ first: URL, _ second: URL) -> Bool {
        canonical(first) == canonical(second)
    }

    /// Finds a flag's value in an argument list.
    ///
    /// Both `--flag=value` and `--flag value` are accepted. The first match
    /// wins, so an earlier flag overrides a later one. A value that looks
    /// like another flag is not taken, so `--url --demo` reads as a missing
    /// value rather than a server called "--demo".
    public static func argumentValue(for flag: String, in arguments: [String]) -> String? {
        let prefix = flag + "="
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument.hasPrefix(prefix) {
                let value = String(argument.dropFirst(prefix.count))
                if !value.isEmpty { return value }
            } else if argument == flag, index + 1 < arguments.count {
                let next = arguments[index + 1]
                if !next.isEmpty && !next.hasPrefix("--") { return next }
            }
            index += 1
        }
        return nil
    }

    /// Turns user or command line input into a usable server URL.
    public static func normalize(_ raw: String) throws -> URL {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw BtdError.insecureServer }
        if !text.lowercased().contains("://") {
            text = (isLoopback(host: hostPart(of: text)) ? "http://" : "https://") + text
        }
        guard var components = URLComponents(string: text) else { throw BtdError.insecureServer }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw BtdError.insecureServer
        }
        guard components.user == nil, components.password == nil, components.query == nil, components.fragment == nil else {
            throw BtdError.insecureServer
        }
        guard let host = components.host, !host.isEmpty else { throw BtdError.insecureServer }
        guard scheme == "https" || isLoopback(host: host) else { throw BtdError.insecureServer }
        components.scheme = scheme
        components.host = host.lowercased()
        if components.path == "/" { components.path = "" }
        if components.path.count > 1, components.path.hasSuffix("/") { components.path.removeLast() }
        guard let url = components.url else { throw BtdError.insecureServer }
        return url
    }
}
