import Foundation
import Testing
@testable import MediaKit

/// Answers LRCLIB requests from a script: the first rule whose text is in the URL wins.
private final class FakeLRCLIB: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var rules: [(match: String, status: Int, body: String)] = []
    nonisolated(unsafe) static var requests: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url?.absoluteString.removingPercentEncoding ?? ""
        Self.requests.append(url)
        let rule = Self.rules.first { url.contains($0.match) } ?? ("", 404, "{}")
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: rule.status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(rule.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("Lyrics fallbacks", .serialized)
struct LyricsFallbackTests {
    private func client(_ rules: [(String, Int, String)], folder: URL? = nil) -> LyricsClient {
        FakeLRCLIB.rules = rules.map { (match: $0.0, status: $0.1, body: $0.2) }
        FakeLRCLIB.requests = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeLRCLIB.self]
        return LyricsClient(session: URLSession(configuration: configuration), cacheFolder: folder, retryDelay: .milliseconds(1))
    }
    private func track(_ title: String = "Khat", artist: String = "Navjot Ahuja") -> NowPlaying {
        NowPlaying(player: .spotify, title: title, artist: artist, album: "", isPlaying: true, position: 0, duration: 200)
    }
    private func synced(_ text: String, _ duration: Int) -> String {
        #"{"syncedLyrics":"[00:01.00]\#(text)","plainLyrics":"\#(text)","duration":\#(duration)}"#
    }
    private func line(_ result: LyricsClient.Result?) -> String? {
        if case .synced(let lyrics)? = result { return lyrics.lines.first?.text }
        return nil
    }

    @Test("An exact match without timing does not stop the search; the nearest length wins")
    func untimedMatch() async {
        let client = client([("/get", 200, #"{"plainLyrics":"words","duration":200}"#),
                             ("/search", 200, "[\(synced("long cut", 260)),\(synced("near", 206)),\(synced("right", 201))]")])
        #expect(line(await client.lyrics(for: track())) == "right")
    }

    @Test("Decorated titles are searched again without the decoration")
    func decorated() async {
        let client = client([("/get", 404, "{}"), ("From", 200, "[]"), ("track_name=Kesariya&artist_name=Pritam", 200, "[\(synced("kesariya", 200))]")])
        #expect(line(await client.lyrics(for: track(#"Kesariya (From "Brahmastra")"#, artist: "Pritam, Arijit Singh"))) == "kesariya")
        func simple(_ title: String) -> String { LyricsQuery.simplified(.init(title: title, artist: "A", fromVideo: false)).title }
        #expect(simple("Bohemian Rhapsody - Remastered 2011") == "Bohemian Rhapsody")
        #expect(simple("Ishq Bawla | Coke Studio Bharat") == "Ishq Bawla")
        #expect(simple(#"Tum Hi Ho - From "Aashiqui 2""#) == "Tum Hi Ho")
        #expect(simple("Live and Let Die") == "Live and Let Die")
    }

    @Test("With no timed version near the length, the words alone; an instrumental has none")
    func plain() async {
        let words = client([("/get", 200, #"{"plainLyrics":"one\n\ntwo","duration":200}"#), ("/search", 200, "[\(synced("other cut", 320))]")])
        #expect(await words.lyrics(for: track()) == .plain(["one", "two"]))
        let instrumental = client([("/get", 200, #"{"instrumental":true}"#)])
        #expect(await instrumental.lyrics(for: track()) == .unavailable)
    }

    @Test("A server error is tried once more, then a saved copy is used")
    func offline() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lyrics-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let down = client([("/get", 503, "")], folder: folder)
        #expect(await down.lyrics(for: track()) == nil)
        #expect(FakeLRCLIB.requests.count == 2)

        #expect(line(await client([("/get", 200, synced("saved", 200))], folder: folder).lyrics(for: track())) == "saved")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == 1 && names.allSatisfy { !$0.contains("Khat") })
        #expect(line(await client([("/get", 503, "")], folder: folder).lyrics(for: track())) == "saved")
        #expect(FakeLRCLIB.requests.isEmpty, "a fresh copy needs no request")

        let old = Date(timeIntervalSinceNow: -LyricsCache.fresh - 60)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: folder.appendingPathComponent(names[0]).path)
        #expect(line(await client([("/get", 200, synced("better", 200))], folder: folder).lyrics(for: track())) == "better")
    }

    /// LIVE_LYRICS=1 scripts/test.sh --filter live: real songs against the real LRCLIB.
    @Test("live", .enabled(if: ProcessInfo.processInfo.environment["LIVE_LYRICS"] == "1"))
    func live() async {
        let client = LyricsClient()
        for (title, artist, duration) in [("Khat", "Navjot Ahuja", 254.0), ("Ishq Bawla | Coke Studio Bharat", "Dhanda Nyoliwala", 268), ("Mann Mera", "Gajendra Verma", 198),
                                          (#"Kesariya (From "Brahmastra")"#, "Pritam, Arijit Singh, Amitabh Bhattacharya", 268), ("Zehnaseeb", "Vishal-Shekhar", 212),
                                          ("Bohemian Rhapsody - Remastered 2011", "Queen", 354)] {
            let result = await client.lyrics(for: NowPlaying(player: .spotify, title: title, artist: artist, album: "", isPlaying: true, position: 0, duration: duration), preferLatin: true)
            let summary = switch result {
            case .synced(let lyrics): "timed, \(lyrics.lines.count) lines"
            case .plain(let lines): "words only, \(lines.count) lines"
            case .unavailable: "none"
            case nil: "failed"
            }
            print("LIVE \(title): \(summary)")
        }
    }
}
