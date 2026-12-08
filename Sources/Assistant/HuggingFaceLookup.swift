import Foundation

/// Adds a model the built-in list does not have yet, from its Hugging Face page: new models come
/// out every few weeks, and using one must not wait for an app update. Only the model's public
/// page details are read (file names, sizes, checksums, licence); nothing about the user is sent.
public enum HuggingFaceLookup {
    public struct Problem: LocalizedError, Equatable {
        public let text: String
        public var errorDescription: String? { text }
    }

    /// The repository and, when the link points at one file, that file.
    /// Accepts `owner/name`, a page link, and a link to a file (`/blob/main/x.gguf`, `/resolve/main/x.gguf`).
    public static func parse(_ text: String) -> (repo: String, file: String?)? {
        var path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = path.range(of: "huggingface.co/") { path = String(path[range.upperBound...]) } else if path.contains("://") { return nil }
        path = String(path.split(separator: "?").first ?? "")
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] != "api", parts.allSatisfy({ $0.range(of: #"^[\w.\-]+$"#, options: .regularExpression) != nil }) else { return nil }
        let file = parts.count >= 5 && ["blob", "resolve"].contains(parts[2]) && parts.last!.hasSuffix(".gguf") ? parts[4...].joined(separator: "/") : nil
        return (parts[0] + "/" + parts[1], file)
    }

    /// The catalogue entry for a repository's API answer (`/api/models/<repo>?blobs=true`).
    public static func model(repo: String, file wanted: String?, from data: Data) throws -> CatalogModel {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let siblings = object["siblings"] as? [[String: Any]] else {
            throw Problem(text: "Hugging Face has no model at \(repo).")
        }
        let files = siblings.compactMap { entry -> (name: String, size: Int64, sha: String)? in
            guard let name = entry["rfilename"] as? String, name.lowercased().hasSuffix(".gguf"), !name.lowercased().contains("mmproj"),
                  let size = (entry["size"] as? NSNumber)?.int64Value, let sha = (entry["lfs"] as? [String: Any])?["sha256"] as? String else { return nil }
            return (name, size, sha)
        }
        guard !files.isEmpty else { throw Problem(text: "\(repo) has no GGUF file. Chirkut runs GGUF models: look for a repository whose name ends in GGUF.") }
        // The 4-bit file is the usual balance of size and quality.
        let order = ["q4_k_m", "q4_0", "q4_k_s", "q4", "q5_k_m", "q6_k", "q8_0"]
        let rank: (String) -> Int = { name in order.firstIndex { name.lowercased().contains($0) } ?? order.count }
        guard let pick = wanted.flatMap({ name in files.first { $0.name == name } }) ?? files.min(by: { (rank($0.name), $0.size) < (rank($1.name), $1.size) }) else {
            throw Problem(text: "That file is not in \(repo).")
        }
        let card = object["cardData"] as? [String: Any]
        var license = (card?["license"] as? String) ?? "unknown"
        if license == "other", let named = card?["license_name"] as? String { license = named }
        let name = (pick.name.split(separator: "/").last.map(String.init) ?? pick.name).replacingOccurrences(of: ".gguf", with: "", options: .caseInsensitive)
        return CatalogModel(id: "hf-" + (repo + "-" + name).lowercased().replacingOccurrences(of: #"[^a-z0-9.]+"#, with: "-", options: .regularExpression),
                            name: name, maker: String(repo.split(separator: "/")[0]), repo: repo, file: pick.name.split(separator: "/").last.map(String.init) ?? pick.name,
                            sizeBytes: pick.size, sha256: pick.sha, license: license, summary: "Added by you from Hugging Face.",
                            downloadURL: URL(string: "https://huggingface.co/\(repo)/resolve/main/\(pick.name)"))
    }

    public static func find(_ text: String, session: URLSession = .shared) async throws -> CatalogModel {
        guard let (repo, file) = parse(text) else { throw Problem(text: "Paste a Hugging Face model link, like huggingface.co/owner/name-GGUF.") }
        let (data, response) = try await session.data(from: URL(string: "https://huggingface.co/api/models/\(repo)?blobs=true")!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem(text: "Hugging Face has no public model at \(repo).") }
        return try model(repo: repo, file: file, from: data)
    }
}

extension ModelCatalog {
    static let customKey = "models.custom"
    /// Licences that allow any use. Others are shown with a note to read them.
    public static let openLicenses = ["apache-2.0", "mit", "bsd-2-clause", "bsd-3-clause", "cc0-1.0"]

    /// Models the user added by link.
    public static func custom(_ defaults: UserDefaults = .standard) -> [CatalogModel] {
        defaults.data(forKey: customKey).flatMap { try? JSONDecoder().decode([CatalogModel].self, from: $0) } ?? []
    }

    public static func all(_ defaults: UserDefaults = .standard) -> [CatalogModel] {
        let own = custom(defaults)
        return builtIn + own.filter { model in !builtIn.contains { $0.file == model.file } }
    }

    public static func add(_ model: CatalogModel, to defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(custom(defaults).filter { $0.id != model.id } + [model]), forKey: customKey)
    }

    public static func remove(_ id: String, from defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(custom(defaults).filter { $0.id != id }), forKey: customKey)
    }
}
