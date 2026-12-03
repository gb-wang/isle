import Foundation
import Testing
@testable import BtdKit

@Suite struct ServerAddressTests {
    @Test func bareLoopbackBecomesHTTP() throws {
        let url = try ServerAddress.normalize("127.0.0.1:3000")
        #expect(url.absoluteString == "http://127.0.0.1:3000")
        #expect(try ServerAddress.normalize("localhost:3000").absoluteString == "http://localhost:3000")
        #expect(try ServerAddress.normalize("[::1]:3000").absoluteString == "http://[::1]:3000")
        #expect(try ServerAddress.normalize("http://127.0.0.1:3000").absoluteString == "http://127.0.0.1:3000")
    }

    @Test func bareRemoteHostBecomesHTTPS() throws {
        #expect(try ServerAddress.normalize("btd.gbwang.me").absoluteString == "https://btd.gbwang.me")
        #expect(try ServerAddress.normalize("https://btd.gbwang.me").absoluteString == "https://btd.gbwang.me")
        #expect(try ServerAddress.normalize("https://BTD.gbwang.me").absoluteString == "https://btd.gbwang.me")
    }

    @Test func trailingSlashIsRemoved() throws {
        #expect(try ServerAddress.normalize("http://127.0.0.1:3000/").absoluteString == "http://127.0.0.1:3000")
        #expect(try ServerAddress.normalize("127.0.0.1:3000/").absoluteString == "http://127.0.0.1:3000")
        #expect(try ServerAddress.normalize("https://btd.gbwang.me/").absoluteString == "https://btd.gbwang.me")
    }

    @Test func plainHTTPToARemoteHostIsRefused() {
        #expect(throws: BtdError.insecureServer) { try ServerAddress.normalize("http://btd.gbwang.me") }
        #expect(throws: BtdError.insecureServer) { try ServerAddress.normalize("http://192.168.1.10:3000") }
    }

    @Test func unsupportedShapesAreRefused() {
        #expect(throws: BtdError.insecureServer) { try ServerAddress.normalize("") }
        #expect(throws: BtdError.insecureServer) { try ServerAddress.normalize("   ") }
        #expect(throws: BtdError.insecureServer) { try ServerAddress.normalize("ftp://btd.gbwang.me") }
        #expect(throws: BtdError.insecureServer) { try ServerAddress.normalize("http://user:pass@btd.gbwang.me") }
        #expect(throws: BtdError.insecureServer) { try ServerAddress.normalize("http://btd.gbwang.me/?a=1") }
        #expect(throws: BtdError.insecureServer) { try ServerAddress.normalize("http://btd.gbwang.me/#x") }
    }

    @Test func normalizedAddressesPassTheSessionCheck() throws {
        for text in ["127.0.0.1:3000", "localhost:3000", "btd.gbwang.me", "https://btd.gbwang.me"] {
            let url = try ServerAddress.normalize(text)
            #expect(throws: Never.self) { try BtdSession(server: url, account: "1") }
        }
    }

    @Test func oneServerHasOneSpelling() throws {
        let first = try ServerAddress.normalize("127.0.0.1:3000")
        let second = try ServerAddress.normalize("http://127.0.0.1:3000/")
        #expect(ServerAddress.same(first, second))
        #expect(ServerAddress.canonical(first) == "http://127.0.0.1:3000")
        let other = try ServerAddress.normalize("127.0.0.1:3001")
        #expect(!ServerAddress.same(first, other))
    }

    @Test func loopbackRuleMatchesTheSessionRule() {
        for host in ["localhost", "127.0.0.1", "::1", "[::1]"] {
            #expect(ServerAddress.isLoopback(host: host))
            #expect(ServerAddress.isLoopback(host: host.uppercased()))
        }
        for host in ["btd.gbwang.me", "example.com", "127.0.0.1.evil.test", "192.168.1.10"] {
            #expect(!ServerAddress.isLoopback(host: host))
        }
    }

    @Test func argumentValuesAreFoundInBothForms() {
        #expect(ServerAddress.argumentValue(for: "--url", in: ["--url=127.0.0.1:3000"]) == "127.0.0.1:3000")
        #expect(ServerAddress.argumentValue(for: "--url", in: ["--url", "127.0.0.1:3000"]) == "127.0.0.1:3000")
        #expect(ServerAddress.argumentValue(for: "--url", in: ["--demo", "--url=127.0.0.1:3000"]) == "127.0.0.1:3000")
        #expect(ServerAddress.argumentValue(for: "--url", in: ["--url=first", "--url=second"]) == "first")
        #expect(ServerAddress.argumentValue(for: "--url", in: ["--demo"]) == nil)
        #expect(ServerAddress.argumentValue(for: "--url", in: []) == nil)
    }

    @Test func aFollowingFlagIsNotTakenAsAValue() {
        #expect(ServerAddress.argumentValue(for: "--url", in: ["--url", "--demo"]) == nil)
        #expect(ServerAddress.argumentValue(for: "--url", in: ["--url", ""]) == nil)
    }
}
