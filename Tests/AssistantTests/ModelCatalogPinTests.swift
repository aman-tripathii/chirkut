import Foundation
import Testing
@testable import Assistant

/// A file under `main` can be replaced by its maker, and every download would then fail its
/// checksum forever. Every built-in model names the commit its checksum belongs to.
@Suite("Model downloads are pinned")
struct ModelCatalogPinTests {
    @Test("Every built-in model has a commit, and its download URL uses it")
    func pinned() {
        for model in ModelCatalog.builtIn {
            let revision = model.revision ?? ""
            #expect(revision.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil, "\(model.id) is not pinned")
            #expect(model.downloadURL.absoluteString == "https://huggingface.co/\(model.repo)/resolve/\(revision)/\(model.file)", "\(model.id)")
        }
    }

    @Test("A model added by link without a commit still downloads from main, and old saved ones still load")
    func unpinned() throws {
        let model = CatalogModel(id: "x", name: "X", maker: "M", repo: "a/b", file: "c.gguf", sizeBytes: 1,
                                 sha256: String(repeating: "0", count: 64), license: "mit", summary: "")
        #expect(model.downloadURL.absoluteString == "https://huggingface.co/a/b/resolve/main/c.gguf")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(model)) as! [String: Any]
        json.removeValue(forKey: "revision")
        let old = try JSONDecoder().decode(CatalogModel.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.revision == nil && old.downloadURL == model.downloadURL)
    }
}
