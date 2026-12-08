import Foundation
import Testing
@testable import Assistant

@Suite("Adding a model by its Hugging Face link")
struct HuggingFaceLookupTests {
    @Test("A page link, a bare name and a file link all name the repository", arguments: [
        ("https://huggingface.co/LiquidAI/LFM3-1.7B-GGUF", "LiquidAI/LFM3-1.7B-GGUF", nil),
        ("LiquidAI/LFM3-1.7B-GGUF", "LiquidAI/LFM3-1.7B-GGUF", nil),
        ("https://huggingface.co/unsloth/Qwen3.5-2B-GGUF/blob/main/Qwen3.5-2B-Q8_0.gguf?download=true", "unsloth/Qwen3.5-2B-GGUF", "Qwen3.5-2B-Q8_0.gguf"),
        ("huggingface.co/a/b/tree/main", "a/b", nil),
    ] as [(String, String, String?)])
    func parses(text: String, repo: String, file: String?) {
        let found = HuggingFaceLookup.parse(text)
        #expect(found?.repo == repo && found?.file == file)
    }

    @Test("Other sites, half a name and odd characters are refused", arguments: ["https://example.com/a/b", "LiquidAI", "", "a/b c", "https://huggingface.co/api/models/x"])
    func refuses(text: String) { #expect(HuggingFaceLookup.parse(text) == nil) }

    static let answer = Data("""
    {"cardData": {"license": "other", "license_name": "lfm1.0"}, "siblings": [
      {"rfilename": "README.md", "size": 100},
      {"rfilename": "mmproj-model-f16.gguf", "size": 5, "lfs": {"sha256": "pp"}},
      {"rfilename": "Model-Q8_0.gguf", "size": 2000, "lfs": {"sha256": "bb"}},
      {"rfilename": "Model-Q4_K_M.gguf", "size": 1100, "lfs": {"sha256": "aa"}}]}
    """.utf8)

    @Test("The 4-bit file is chosen, with its size, checksum and real licence; a named file wins")
    func chooses() throws {
        let model = try HuggingFaceLookup.model(repo: "Maker/Model-GGUF", file: nil, from: Self.answer)
        #expect(model.file == "Model-Q4_K_M.gguf" && model.sizeBytes == 1100 && model.sha256 == "aa" && model.license == "lfm1.0" && model.maker == "Maker")
        #expect(model.id.hasPrefix("hf-") && model.downloadURL.absoluteString == "https://huggingface.co/Maker/Model-GGUF/resolve/main/Model-Q4_K_M.gguf")
        #expect(try HuggingFaceLookup.model(repo: "Maker/Model-GGUF", file: "Model-Q8_0.gguf", from: Self.answer).sha256 == "bb")
        #expect(!ModelCatalog.openLicenses.contains(model.license))
    }

    @Test("A repository without a GGUF file says so; added models are kept and removed")
    func keeps() throws {
        #expect(throws: HuggingFaceLookup.Problem.self) { try HuggingFaceLookup.model(repo: "a/b", file: nil, from: Data(#"{"siblings": [{"rfilename": "model.safetensors", "size": 9}]}"#.utf8)) }
        let defaults = UserDefaults(suiteName: "chirkut-test-\(UUID().uuidString)")!
        let model = try HuggingFaceLookup.model(repo: "Maker/Model-GGUF", file: nil, from: Self.answer)
        ModelCatalog.add(model, to: defaults)
        ModelCatalog.add(model, to: defaults)
        #expect(ModelCatalog.custom(defaults) == [model] && ModelCatalog.all(defaults).count == ModelCatalog.builtIn.count + 1)
        ModelCatalog.remove(model.id, from: defaults)
        #expect(ModelCatalog.custom(defaults).isEmpty)
        let stats = ModelStats(loadSeconds: 1, firstWordSeconds: 0.12, tokensPerSecond: 70, memoryBytes: 1_500_000_000, measured: Date(timeIntervalSince1970: 0))
        ModelStatsStore.save(stats, for: "x", in: defaults)
        #expect(ModelStatsStore.all(defaults)["x"] == stats && stats.summary == "1.4 GB of memory · first word in 0.12 s · 70 tokens a second")
    }
}
