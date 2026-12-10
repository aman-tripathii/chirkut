import Foundation
import Observation

/// Downloads catalogue models with pause, resume (across launches) and checksum verification.
@MainActor
@Observable
public final class ModelDownloader {
    public enum State: Equatable, Sendable {
        case notDownloaded
        /// 0...1
        case downloading(Double)
        case paused(Double)
        case verifying
        case installed
        case failed(String)
    }

    public private(set) var states: [String: State] = [:]
    public let store: ModelStore

    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var progress: [String: Double] = [:]
    private let delegate = DownloadDelegate()
    private let session: URLSession

    public init(store: ModelStore = ModelStore()) {
        self.store = store
        delegate.partials = store.partials
        session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        delegate.owner = self
    }

    public func state(_ model: CatalogModel) -> State {
        if let state = states[model.id] { return state }
        if store.isInstalled(model) { return .installed }
        if store.hasResumeData(model) { return .paused(0) }
        return .notDownloaded
    }

    // MARK: - Actions

    public func download(_ model: CatalogModel) {
        guard tasks[model.id] == nil else { return }
        guard store.hasSpace(for: model) else {
            states[model.id] = .failed("Not enough disk space: needs about \(Self.gigabytes(model.sizeBytes + model.sizeBytes / 10)) free.")
            return
        }
        try? FileManager.default.createDirectory(at: store.partials, withIntermediateDirectories: true)

        let task: URLSessionDownloadTask
        if let resume = try? Data(contentsOf: store.resumeDataURL(model)) {
            task = session.downloadTask(withResumeData: resume)
            try? FileManager.default.removeItem(at: store.resumeDataURL(model))
        } else {
            task = session.downloadTask(with: model.downloadURL)
        }
        task.taskDescription = model.id
        tasks[model.id] = task
        states[model.id] = .downloading(progress[model.id] ?? 0)
        task.resume()
    }

    /// Pauses and keeps the resume point on disk, so it continues after relaunching Chirkut.
    public func pause(_ model: CatalogModel) {
        guard let task = tasks.removeValue(forKey: model.id) else { return }
        let fraction = progress[model.id] ?? 0
        states[model.id] = .paused(fraction)
        let url = store.resumeDataURL(model)
        task.cancel { data in
            if let data { try? data.write(to: url, options: .atomic) }
        }
    }

    public func cancel(_ model: CatalogModel) {
        tasks.removeValue(forKey: model.id)?.cancel()
        try? FileManager.default.removeItem(at: store.resumeDataURL(model))
        progress[model.id] = nil
        states[model.id] = .notDownloaded
    }

    public func delete(_ model: CatalogModel) {
        cancel(model)
        do {
            try store.delete(model)
            states[model.id] = .notDownloaded
        } catch {
            states[model.id] = .failed("Could not delete: \(error.localizedDescription)")
        }
    }

    // MARK: - Delegate callbacks (hopped to the main actor)

    fileprivate func didWrite(_ id: String, written: Int64, expected: Int64) {
        guard tasks[id] != nil else { return }
        let model = ModelCatalog.lookup(id, in: catalogue)
        let total = expected > 0 ? expected : (model?.sizeBytes ?? 0)
        guard total > 0 else { return }
        let fraction = min(Double(written) / Double(total), 1)
        progress[id] = fraction
        states[id] = .downloading(fraction)
    }

    /// `staged` is already moved out of URLSession's temporary location.
    fileprivate func didFinish(_ id: String, staged: URL?, error: String?) {
        tasks[id] = nil
        guard let model = ModelCatalog.lookup(id, in: catalogue) else { return }
        if let error {
            // A pause cancels the task too; that is not a failure.
            if case .paused = states[id] { return }
            states[id] = .failed(error)
            return
        }
        guard let staged else {
            states[id] = .failed("The download ended without a file.")
            return
        }
        states[id] = .verifying
        let store = store
        Task.detached(priority: .utility) {
            let result = Result { try ModelStore.sha256(of: staged) }
            await MainActor.run { self.finishVerification(model, staged: staged, hash: result, store: store) }
        }
    }

    private func finishVerification(_ model: CatalogModel, staged: URL, hash: Result<String, Error>, store: ModelStore) {
        let manager = FileManager.default
        switch hash {
        case .success(let digest) where digest == model.sha256:
            do {
                let destination = store.installedURL(model)
                if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
                try manager.moveItem(at: staged, to: destination)
                progress[model.id] = nil
                states[model.id] = .installed
            } catch {
                states[model.id] = .failed("Could not install: \(error.localizedDescription)")
            }
        case .success:
            try? manager.removeItem(at: staged)
            progress[model.id] = nil
            states[model.id] = .failed("The download did not match its checksum and was deleted. Try again.")
        case .failure(let error):
            try? manager.removeItem(at: staged)
            states[model.id] = .failed("Could not verify the download: \(error.localizedDescription)")
        }
    }

    /// The models this downloader serves; tests replace it.
    public var catalogue: [CatalogModel] = ModelCatalog.all()

    public static func gigabytes(_ bytes: Int64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
    }
}

extension ModelCatalog {
    static func lookup(_ id: String, in models: [CatalogModel] = builtIn) -> CatalogModel? {
        models.first { $0.id == id }
    }
}

/// URLSession delegate. Callbacks arrive on URLSession's queue; the finished file must be moved
/// before `didFinishDownloadingTo` returns, then everything hops to the main actor.
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    // @unchecked: `owner` and `partials` are written once during setup, before any task starts,
    // and only read afterwards.
    weak var owner: ModelDownloader?
    var partials: URL?
    private let staged = Staged()

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription else { return }
        Task { @MainActor [weak owner] in
            owner?.didWrite(id, written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        }
    }

    /// Runs on URLSession's queue, never the main actor.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription, let partials else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            staged.set(id, error: "The server returned \(http.statusCode).")
            return
        }
        // Move now: URLSession deletes `location` as soon as this method returns.
        let destination = partials.appendingPathComponent("\(id).download")
        do {
            let manager = FileManager.default
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
            try manager.moveItem(at: location, to: destination)
            staged.set(id, url: destination)
        } catch {
            staged.set(id, error: "Could not keep the download: \(error.localizedDescription)")
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        let (url, stagedError) = staged.take(id)
        let message = stagedError ?? error.map { ($0 as NSError).localizedDescription }
        Task { @MainActor [weak owner] in
            owner?.didFinish(id, staged: message == nil ? url : nil, error: message)
        }
    }
}

/// Finished-file handoff between the two delegate callbacks.
private final class Staged: @unchecked Sendable {
    // @unchecked: every access holds `lock`.
    private let lock = NSLock()
    private var urls: [String: URL] = [:]
    private var errors: [String: String] = [:]

    func set(_ id: String, url: URL) { lock.withLock { urls[id] = url } }
    func set(_ id: String, error: String) { lock.withLock { errors[id] = error } }
    func take(_ id: String) -> (URL?, String?) {
        lock.withLock { (urls.removeValue(forKey: id), errors.removeValue(forKey: id)) }
    }
}
