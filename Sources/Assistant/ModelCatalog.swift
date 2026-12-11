import Foundation

/// A model Chirkut can download and run on the Mac (GGUF, for llama.cpp).
public struct CatalogModel: Identifiable, Equatable, Sendable, Codable {
    public let id: String
    public let name: String
    public let maker: String
    /// Hugging Face repository and file.
    public let repo: String
    public let file: String
    public let sizeBytes: Int64
    public let sha256: String
    /// The Hugging Face commit the file is taken from. A file under `main` can be replaced by its
    /// maker, and every download would then fail its checksum; a commit never changes.
    public let revision: String?
    /// SPDX id from the model card.
    public let license: String
    public let summary: String
    /// Where the file comes from. Hugging Face by default; tests point it at a local file.
    public let downloadURL: URL

    public init(
        id: String, name: String, maker: String, repo: String, file: String, sizeBytes: Int64,
        sha256: String, revision: String? = nil, license: String, summary: String, downloadURL: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.maker = maker
        self.repo = repo
        self.file = file
        self.sizeBytes = sizeBytes
        self.sha256 = sha256
        self.revision = revision
        self.license = license
        self.summary = summary
        self.downloadURL = downloadURL ?? URL(string: "https://huggingface.co/\(repo)/resolve/\(revision ?? "main")/\(file)")!
    }

    public enum Tier: String, CaseIterable, Sendable, Codable {
        /// Under 2.5 GB: runs on any Apple Silicon Mac, starts fast, light on battery.
        case edge
        case standard
        /// Over 10 GB: for Macs with a lot of memory.
        case large

        public var title: String {
            switch self {
            case .edge: "Edge"
            case .standard: "Standard"
            case .large: "Large"
            }
        }
    }

    public var tier: Tier {
        if sizeBytes < 2_500_000_000 { return .edge }
        if sizeBytes > 10_000_000_000 { return .large }
        return .standard
    }

    public var pageURL: URL {
        URL(string: "https://huggingface.co/\(repo)")!
    }

    /// Memory needed to run it: the weights plus room for the runtime and a working context.
    public var memoryNeededBytes: Int64 {
        Int64(Double(sizeBytes) * 1.15) + 1_000_000_000
    }
}

/// The built-in catalogue, smallest first. Every value below was read from the Hugging Face API on 2026-12-02
/// (`/api/models/<repo>?blobs=true`: file size, LFS sha256, model-card licence); the Liquid ones on
/// 2026-12-08. Permissive licences, plus Liquid's LFM Open License 1.0 (free, also commercially,
/// below 10 million US dollars of yearly revenue; the owner accepted it on 2026-12-08). Moves to a fetched data file with 2.4 so new models need no update.
public enum ModelCatalog {
    public static let builtIn: [CatalogModel] = [
        CatalogModel(
            id: "lfm2.5-350m-q4", name: "LFM2.5 350M", maker: "Liquid AI",
            repo: "LiquidAI/LFM2.5-350M-GGUF", file: "LFM2.5-350M-Q4_K_M.gguf",
            sizeBytes: 229_312_224,
            sha256: "7e6f72643caafc9a68256686638c4d7916f2cec76d1df478d4c3ddcd95a6aed4",
            revision: "657e078c94084481950a2d555a941481f715536b",
            license: "lfm1.0", summary: "The lightest here. Short answers on any Mac, next to everything else you run."
        ),
        CatalogModel(
            id: "qwen3.5-0.8b-q4", name: "Qwen3.5 0.8B", maker: "Qwen",
            repo: "unsloth/Qwen3.5-0.8B-GGUF", file: "Qwen3.5-0.8B-Q4_K_M.gguf",
            sizeBytes: 532_517_120,
            sha256: "bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517",
            revision: "6ab461498e2023f6e3c1baea90a8f0fe38ab64d0",
            license: "apache-2.0", summary: "Tiny and instant. Simple rewrites, short answers, quick lookups."
        ),
        CatalogModel(
            id: "minicpm5-1b-q4", name: "MiniCPM5 1B", maker: "OpenBMB",
            repo: "openbmb/MiniCPM5-1B-GGUF", file: "MiniCPM5-1B-Q4_K_M.gguf",
            sizeBytes: 688_065_920,
            sha256: "81b64d05a23b17b34c475f42b3e72fbde62d4b92cc34541f7a8031d0752deafa",
            revision: "5385560dd3e232bcc3577fd9442c332cad2facbd",
            license: "apache-2.0", summary: "OpenBMB's on-device model, published as GGUF by its makers."
        ),
        CatalogModel(
            id: "lfm3-1.7b-q4", name: "LFM3 1.7B", maker: "Liquid AI",
            repo: "LiquidAI/LFM3-1.7B-GGUF", file: "LFM3-1.7B-Q4_K_M.gguf",
            sizeBytes: 1_099_627_808,
            sha256: "3793e1e6e2266919d6e015287221b41100175a98eddaba92e111aed3b05c93c4",
            revision: "cd0c74c575b5c416f3011b5b4c298077f26ca8c2",
            license: "lfm1.0", summary: "Made for agents and tools, in about 1 GB. Speaks Hindi."
        ),
        CatalogModel(
            id: "qwen3.5-2b-q4", name: "Qwen3.5 2B", maker: "Qwen",
            repo: "unsloth/Qwen3.5-2B-GGUF", file: "Qwen3.5-2B-Q4_K_M.gguf",
            sizeBytes: 1_280_835_840,
            sha256: "aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223",
            revision: "f6d5376be1edb4d416d56da11e5397a961aca8ae",
            license: "apache-2.0", summary: "Small and quick, with noticeably better answers than 0.8B."
        ),
        CatalogModel(
            id: "smollm3-3b-q4", name: "SmolLM3 3B", maker: "Hugging Face",
            repo: "bartowski/HuggingFaceTB_SmolLM3-3B-GGUF", file: "HuggingFaceTB_SmolLM3-3B-Q4_K_M.gguf",
            sizeBytes: 1_915_305_792,
            sha256: "519732558d5fa7420ab058e1b776dcfe73da78013c2fe59c7ca43c325ef89132",
            revision: "86b3536ed1ca0dcb4716745642db4e6804bf3d32",
            license: "apache-2.0", summary: "Hugging Face's open edge model, built for on-device use."
        ),
        CatalogModel(
            id: "granite-4.2-3b-q4", name: "Granite 4.2 3B", maker: "IBM",
            repo: "ibm-granite/granite-4.2-3b-GGUF", file: "granite-4.2-3b-Q4_K_M.gguf",
            sizeBytes: 2_244_011_552,
            sha256: "e0406663965846ae22a403456eb826ccce5f450840491f71952f18a7cb78e7d5",
            revision: "c40945d71cd90f249a56985e8155551a9188dc30",
            license: "apache-2.0", summary: "IBM's small model, tuned for following instructions."
        ),
        CatalogModel(
            id: "qwen3.5-4b-q4", name: "Qwen3.5 4B", maker: "Qwen",
            repo: "unsloth/Qwen3.5-4B-GGUF", file: "Qwen3.5-4B-Q4_K_M.gguf",
            sizeBytes: 2_740_937_888,
            sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4",
            revision: "e87f176479d0855a907a41277aca2f8ee7a09523",
            license: "apache-2.0", summary: "Smallest and fastest. Good for quick answers on any Mac."
        ),
        CatalogModel(
            id: "gemma-4-e2b-q4", name: "Gemma 4 E2B", maker: "Google",
            repo: "unsloth/gemma-4-E2B-it-GGUF", file: "gemma-4-E2B-it-Q4_K_M.gguf",
            sizeBytes: 3_106_738_272,
            sha256: "740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8",
            revision: "0314792d7f1f7e229411f620751375812bb9faf2",
            license: "apache-2.0", summary: "Compact Gemma built for laptops."
        ),
        CatalogModel(
            id: "gemma-4-e4b-q4", name: "Gemma 4 E4B", maker: "Google",
            repo: "unsloth/gemma-4-E4B-it-GGUF", file: "gemma-4-E4B-it-Q4_K_M.gguf",
            sizeBytes: 4_977_171_584,
            sha256: "85a896a047553e842f25297ee5b031d64ff30147d9c4af17b1e4b394cd1fab87",
            revision: "bfc15c382204943c3a8fff0c750b94ae2364d7a3",
            license: "apache-2.0", summary: "A step up from E2B at a modest size."
        ),
        CatalogModel(
            id: "qwen3.5-9b-q4", name: "Qwen3.5 9B", maker: "Qwen",
            repo: "unsloth/Qwen3.5-9B-GGUF", file: "Qwen3.5-9B-Q4_K_M.gguf",
            sizeBytes: 5_680_522_464,
            sha256: "03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8",
            revision: "3885219b6810b007914f3a7950a8d1b469d598a5",
            license: "apache-2.0", summary: "A strong everyday model for 16 GB Macs."
        ),
        CatalogModel(
            id: "gemma-4-12b-q4", name: "Gemma 4 12B", maker: "Google",
            repo: "unsloth/gemma-4-12b-it-GGUF", file: "gemma-4-12b-it-Q4_K_M.gguf",
            sizeBytes: 7_121_861_440,
            sha256: "0a270ec9fe6b34f4a0d33992b6135117b484ebc4766ab76b51d4ae8c457e4c42",
            revision: "fc034cfff751157913579611efad8462ac1be606",
            license: "apache-2.0", summary: "Larger Gemma; comfortable from 24 GB of memory."
        ),
        CatalogModel(
            id: "gemma-4-26b-a4b-q4", name: "Gemma 4 26B A4B", maker: "Google",
            repo: "unsloth/gemma-4-26B-A4B-it-GGUF", file: "gemma-4-26B-A4B-it-UD-Q4_K_M.gguf",
            sizeBytes: 16_947_541_728,
            sha256: "f2c28b3dc4776931ac6f879e11f203dec637ea0f14267a86ec8f6165f63f293f",
            revision: "c099eb48e663fd284577b04978a94ffccb261841",
            license: "apache-2.0", summary: "Mixture-of-experts: big model, quick answers. Needs lots of memory."
        ),
        CatalogModel(
            id: "qwen3.6-35b-a3b-q4", name: "Qwen3.6 35B A3B", maker: "Qwen",
            repo: "unsloth/Qwen3.6-35B-A3B-GGUF", file: "Qwen3.6-35B-A3B-UD-Q4_K_M.gguf",
            sizeBytes: 22_134_528_992,
            sha256: "ac0e2c1189e055faa36eff361580e79c5bd6f8e76bffb4ce547f167d53e31a61",
            revision: "a483e9e6cbd595906af30beda3187c2663a1118c",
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
        of(bytes: model.sizeBytes, on: device)
    }

    /// For a model file of `bytes`: the file, a little more, and about a gigabyte of context.
    public static func of(bytes: Int64, on device: DeviceProfile) -> ModelFit {
        let needed = Double(bytes) * 1.15 + 1_000_000_000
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
