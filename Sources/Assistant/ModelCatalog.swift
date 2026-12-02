import Foundation

/// A model Chirkut can download and run on the Mac (GGUF, for llama.cpp).
public struct CatalogModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let maker: String
    /// Hugging Face repository and file.
    public let repo: String
    public let file: String
    public let sizeBytes: Int64
    public let sha256: String
    /// SPDX id from the model card.
    public let license: String
    public let summary: String

    public var downloadURL: URL {
        URL(string: "https://huggingface.co/\(repo)/resolve/main/\(file)")!
    }

    public var pageURL: URL {
        URL(string: "https://huggingface.co/\(repo)")!
    }

    /// Memory needed to run it: the weights plus room for the runtime and a working context.
    public var memoryNeededBytes: Int64 {
        Int64(Double(sizeBytes) * 1.15) + 1_000_000_000
    }
}

/// The built-in catalogue. Every value below was read from the Hugging Face API on 2026-12-02
/// (`/api/models/<repo>?blobs=true`: file size, LFS sha256, model-card licence). Permissive
/// licences only (CLAUDE.md). Moves to a fetched data file with 2.4 so new models need no update.
public enum ModelCatalog {
    public static let builtIn: [CatalogModel] = [
        CatalogModel(
            id: "qwen3.5-4b-q4", name: "Qwen3.5 4B", maker: "Qwen",
            repo: "unsloth/Qwen3.5-4B-GGUF", file: "Qwen3.5-4B-Q4_K_M.gguf",
            sizeBytes: 2_740_937_888,
            sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4",
            license: "apache-2.0", summary: "Smallest and fastest. Good for quick answers on any Mac."
        ),
        CatalogModel(
            id: "gemma-4-e2b-q4", name: "Gemma 4 E2B", maker: "Google",
            repo: "unsloth/gemma-4-E2B-it-GGUF", file: "gemma-4-E2B-it-Q4_K_M.gguf",
            sizeBytes: 3_106_738_272,
            sha256: "740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8",
            license: "apache-2.0", summary: "Compact Gemma built for laptops."
        ),
        CatalogModel(
            id: "gemma-4-e4b-q4", name: "Gemma 4 E4B", maker: "Google",
            repo: "unsloth/gemma-4-E4B-it-GGUF", file: "gemma-4-E4B-it-Q4_K_M.gguf",
            sizeBytes: 4_977_171_584,
            sha256: "85a896a047553e842f25297ee5b031d64ff30147d9c4af17b1e4b394cd1fab87",
            license: "apache-2.0", summary: "A step up from E2B at a modest size."
        ),
        CatalogModel(
            id: "qwen3.5-9b-q4", name: "Qwen3.5 9B", maker: "Qwen",
            repo: "unsloth/Qwen3.5-9B-GGUF", file: "Qwen3.5-9B-Q4_K_M.gguf",
            sizeBytes: 5_680_522_464,
            sha256: "03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8",
            license: "apache-2.0", summary: "A strong everyday model for 16 GB Macs."
        ),
        CatalogModel(
            id: "gemma-4-12b-q4", name: "Gemma 4 12B", maker: "Google",
            repo: "unsloth/gemma-4-12b-it-GGUF", file: "gemma-4-12b-it-Q4_K_M.gguf",
            sizeBytes: 7_121_861_440,
            sha256: "0a270ec9fe6b34f4a0d33992b6135117b484ebc4766ab76b51d4ae8c457e4c42",
            license: "apache-2.0", summary: "Larger Gemma; comfortable from 24 GB of memory."
        ),
        CatalogModel(
            id: "gemma-4-26b-a4b-q4", name: "Gemma 4 26B A4B", maker: "Google",
            repo: "unsloth/gemma-4-26B-A4B-it-GGUF", file: "gemma-4-26B-A4B-it-UD-Q4_K_M.gguf",
            sizeBytes: 16_947_541_728,
            sha256: "f2c28b3dc4776931ac6f879e11f203dec637ea0f14267a86ec8f6165f63f293f",
            license: "apache-2.0", summary: "Mixture-of-experts: big model, quick answers. Needs lots of memory."
        ),
        CatalogModel(
            id: "qwen3.6-35b-a3b-q4", name: "Qwen3.6 35B A3B", maker: "Qwen",
            repo: "unsloth/Qwen3.6-35B-A3B-GGUF", file: "Qwen3.6-35B-A3B-UD-Q4_K_M.gguf",
            sizeBytes: 22_134_528_992,
            sha256: "ac0e2c1189e055faa36eff361580e79c5bd6f8e76bffb4ce547f167d53e31a61",
            license: "apache-2.0", summary: "The most capable here. For Macs with 48 GB or more."
        ),
    ]
}

/// The Mac's memory, for deciding what fits.
public struct DeviceProfile: Equatable, Sendable {
    public let memoryBytes: Int64

    public init(memoryBytes: Int64) {
        self.memoryBytes = memoryBytes
    }

    public static var current: DeviceProfile {
        DeviceProfile(memoryBytes: Int64(ProcessInfo.processInfo.physicalMemory))
    }
}

/// How well a model fits a Mac.
public enum ModelFit: Equatable, Sendable {
    /// Under half the memory: runs alongside everyday apps.
    case comfortable
    /// Under three quarters: runs, but close heavy apps first.
    case tight
    /// More than that: would swap or fail.
    case tooLarge

    public static func of(_ model: CatalogModel, on device: DeviceProfile) -> ModelFit {
        let needed = Double(model.memoryNeededBytes)
        let memory = Double(device.memoryBytes)
        if needed <= memory * 0.5 { return .comfortable }
        if needed <= memory * 0.75 { return .tight }
        return .tooLarge
    }
}

extension ModelCatalog {
    /// The model to suggest first: the largest that fits comfortably, else the smallest that fits
    /// at all, else none.
    public static func recommended(for device: DeviceProfile, in models: [CatalogModel] = builtIn) -> CatalogModel? {
        let comfortable = models.filter { ModelFit.of($0, on: device) == .comfortable }
        if let best = comfortable.max(by: { $0.sizeBytes < $1.sizeBytes }) { return best }
        return models
            .filter { ModelFit.of($0, on: device) == .tight }
            .min(by: { $0.sizeBytes < $1.sizeBytes })
    }
}
