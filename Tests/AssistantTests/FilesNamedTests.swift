import Testing
@testable import Assistant

@Suite("Finding files by name")
struct FilesNamedTests {
    /// A one-word search once crashed the app: NSMetadataQuery throws for an AND of one predicate.
    @Test("One word, two words and none all answer", arguments: ["zzqqxxyy", "zzqq xxyy", ""]) @MainActor
    func answers(words: String) async { #expect(await filesNamed(words).isEmpty) }

    @Test("Packages and hidden folders are skipped")
    func ownFiles() {
        #expect(isOwnFile("/Users/a/Documents/invoice.pdf"))
        #expect(!isOwnFile("/Users/a/app/node_modules/x/README.md") && !isOwnFile("/Users/a/.cache/README"))
    }
}
