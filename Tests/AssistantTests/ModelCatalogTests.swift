import Foundation
import Testing
@testable import Assistant

@Suite("ModelCatalog")
struct ModelCatalogTests {
    private let gb: Int64 = 1_073_741_824

    @Test("Every entry is well formed: unique id, 64-hex sha256, .gguf file, permissive licence")
    func integrity() {
        let models = ModelCatalog.builtIn
        #expect(Set(models.map(\.id)).count == models.count)
        let hex = Set("0123456789abcdef")
        for model in models {
            #expect(model.sha256.count == 64 && model.sha256.allSatisfy(hex.contains), "\(model.id) sha256")
            #expect(model.file.hasSuffix(".gguf"), "\(model.id) file")
            #expect(["apache-2.0", "mit"].contains(model.license), "\(model.id) licence")
            #expect(model.downloadURL.absoluteString == "https://huggingface.co/\(model.repo)/resolve/main/\(model.file)")
            #expect(model.sizeBytes > 1_000_000_000)
        }
    }

    @Test("Memory needed is the weights plus headroom")
    func memoryNeeded() throws {
        let model = try #require(ModelCatalog.builtIn.first { $0.id == "qwen3.5-9b-q4" })
        #expect(model.memoryNeededBytes == Int64(Double(5_680_522_464) * 1.15) + 1_000_000_000)
    }

    @Test("Fit bands: half the memory is comfortable, three quarters is tight")
    func fit() throws {
        let small = try #require(ModelCatalog.builtIn.first { $0.id == "qwen3.5-4b-q4" })
        let mid = try #require(ModelCatalog.builtIn.first { $0.id == "gemma-4-12b-q4" })
        let moe = try #require(ModelCatalog.builtIn.first { $0.id == "gemma-4-26b-a4b-q4" })
        #expect(ModelFit.of(small, on: DeviceProfile(memoryBytes: 8 * gb)) == .comfortable)
        #expect(ModelFit.of(mid, on: DeviceProfile(memoryBytes: 16 * gb)) == .tight)
        #expect(ModelFit.of(moe, on: DeviceProfile(memoryBytes: 16 * gb)) == .tooLarge)
        #expect(ModelFit.of(moe, on: DeviceProfile(memoryBytes: 32 * gb)) == .tight)
    }

    static let recommendations: [(Int64, String?)] = [
        (8, "qwen3.5-4b-q4"),       // the only comfortable one
        (16, "qwen3.5-9b-q4"),      // this Mac (M5, 16 GB)
        (32, "gemma-4-12b-q4"),
        (64, "qwen3.6-35b-a3b-q4"),
        (4, nil),                   // nothing fits
    ]

    @Test("The recommendation is the largest comfortable model", arguments: recommendations)
    func recommended(_ testCase: (Int64, String?)) {
        let device = DeviceProfile(memoryBytes: testCase.0 * gb)
        #expect(ModelCatalog.recommended(for: device)?.id == testCase.1)
    }
}
