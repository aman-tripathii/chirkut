import Foundation
import Testing
@testable import AgentBridge

@Suite("OrderedJSON")
struct OrderedJSONTests {
    private func roundTrip(_ text: String) throws -> String {
        try OrderedJSON.parse(Data(text.utf8)).serialized()
    }

    @Test("Text already in JSON.stringify(_, null, 2) form round-trips byte for byte")
    func identity() throws {
        let text = """
        {
          "zeta": 1,
          "alpha": {
            "list": [
              true,
              false,
              null
            ],
            "empty": {},
            "none": []
          },
          "mid": "x"
        }
        """
        #expect(try roundTrip(text) == text)
    }

    @Test("Numbers keep their exact text")
    func numbers() throws {
        let value = try OrderedJSON.parse(Data(#"{"a":1.50,"b":12345678901234567890,"c":-0.0e+10}"#.utf8))
        #expect(value["a"] == .number("1.50"))
        #expect(value["b"] == .number("12345678901234567890"))
        #expect(value["c"] == .number("-0.0e+10"))
    }

    @Test("Escapes and non-ASCII survive a round trip")
    func strings() throws {
        let value = try OrderedJSON.parse(Data(#"{"s":"quote \" slash \/ tab \t nl \n ctl \u0001 é 😀 \ud83d\ude00"}"#.utf8))
        #expect(value["s"] == .string("quote \" slash / tab \t nl \n ctl \u{01} é 😀 😀"))
        #expect(try OrderedJSON.parse(Data(value.serialized().utf8)) == value)
        #expect(value.serialized().contains(#"\u0001"#))
    }

    @Test("set replaces in place and appends new keys at the end")
    func setKeepsOrder() throws {
        var value = try OrderedJSON.parse(Data(#"{"a":1,"b":2,"c":3}"#.utf8))
        value.set("b", .string("two"))
        value.set("d", .null)
        #expect(value.serialized() == "{\n  \"a\": 1,\n  \"b\": \"two\",\n  \"c\": 3,\n  \"d\": null\n}")
    }

    @Test("Invalid input is rejected", arguments: [
        "", "{", "{\"a\":}", "{\"a\":1,}", "[1,]", "{\"a\":1} x", "01", "1.", "\"\\x\"",
        "\"tab\there\"", "\"\\ud800\"", "nul", "// comment\n{}",
    ])
    func rejects(_ text: String) {
        #expect(throws: OrderedJSON.ParseError.self) { try OrderedJSON.parse(Data(text.utf8)) }
    }

    @Test("A UTF-8 byte order mark is accepted")
    func byteOrderMark() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("{}".utf8)
        #expect(try OrderedJSON.parse(data) == .object([]))
    }

    @Test("Pathological nesting is refused, not a stack overflow")
    func depth() {
        let text = String(repeating: "[", count: 10_000) + String(repeating: "]", count: 10_000)
        #expect(throws: OrderedJSON.ParseError.self) { try OrderedJSON.parse(Data(text.utf8)) }
    }
}
