import os
import Foundation

/// Measures download speed, upload speed, and ping latency on demand.
/// Speed tests are triggered explicitly (app start delay, WiFi change, user tap) —
/// there is no background polling timer.
final class NetworkSpeedMonitor {

    struct Snapshot {
        var downloadMbps: Double?
        var uploadMbps:   Double?
        var pingMs:       Double?
        /// Recent pings, oldest first, for the latency sparkline.
        var pingHistory:  [Double] = []
    }

    /// What a running test is measuring. Upload comes second, so it carries the download result.
    enum Stage: Equatable {
        case download
        case upload(download: Double?)
    }

    static let pingHistoryLength = 20

    var snapshotHandler: ((Snapshot) -> Void)?
    /// `nil` when no test is running.
    var stageChangedHandler: ((Stage?) -> Void)?
    private(set) var snapshot = Snapshot()

    private var downloadTask: URLSessionDownloadTask?
    private var uploadTask: URLSessionDataTask?
    private var isCancelled = false
    private var stage: Stage? {
        didSet {
            guard stage != oldValue else { return }
            stageChangedHandler?(stage)
        }
    }

    // 25 MB download for accuracy on fast connections; 5 MB upload.
    private static let downloadBytes = 25_000_000
    private static let downloadURL = URL(string: "https://speed.cloudflare.com/__down?bytes=\(downloadBytes)")!
    private static let uploadURL   = URL(string: "https://speed.cloudflare.com/__up")!
    private let uploadPayload = Data(count: 5_000_000)

    private let session: URLSession

    /// `session` is injectable so tests can stub the network.
    init(session: URLSession = NetworkSpeedMonitor.makeSession()) {
        self.session = session
    }

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest  = 60
        config.timeoutIntervalForResource = 60
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    // MARK: - Control

    /// Main thread only, like everything else on this class; the work itself is async URLSession tasks.
    func runNow() {
        guard stage == nil else { return }
        isCancelled = false
        stage = .download
        measureSpeeds()
    }

    /// Cancelled tasks complete with `nil`, so the normal completion path clears `stage`.
    func cancel() {
        isCancelled = true
        downloadTask?.cancel()
        uploadTask?.cancel()
    }

    /// Cancels any run and blanks the speeds, e.g. when speed tests are turned off.
    func clearSpeeds() {
        cancel()
        snapshot.downloadMbps = nil
        snapshot.uploadMbps   = nil
        snapshotHandler?(snapshot)
    }

    /// A different network: cancels any run and forgets speeds and ping history, which described the old one.
    /// Doesn't notify; the caller clears the display.
    func reset() {
        cancel()
        snapshot = Snapshot()
    }

    // MARK: - Ping (pushed from AppState on every connectivity check)

    func updatePing(_ ms: Double) {
        snapshot.pingMs = ms
        snapshot.pingHistory = Array((snapshot.pingHistory + [ms]).suffix(Self.pingHistoryLength))
        snapshotHandler?(snapshot)
    }

    // MARK: - Speed measurement

    /// Download, then upload: run together, the two transfers share the link and both read low.
    private func measureSpeeds() {
        measureDownload { [weak self] dl in
            DispatchQueue.main.async {
                guard let self else { return }
                guard !self.isCancelled else { return self.finish(download: nil, upload: nil) }
                self.stage = .upload(download: dl)
                self.measureUpload { [weak self] ul in
                    DispatchQueue.main.async { self?.finish(download: dl, upload: ul) }
                }
            }
        }
    }

    private func finish(download: Double?, upload: Double?) {
        if isCancelled {
            Log.speed.info("Speed test cancelled")
        } else {
            let down = download.map { String(format: "%.1f Mbps", $0) } ?? "failed"
            let up   = upload.map { String(format: "%.1f Mbps", $0) } ?? "failed"
            Log.speed.info("Speed test: down \(down, privacy: .public), up \(up, privacy: .public)")
        }
        snapshot.downloadMbps = isCancelled ? nil : download
        snapshot.uploadMbps   = isCancelled ? nil : upload
        stage = nil
        snapshotHandler?(snapshot)
    }

    private func measureDownload(completion: @escaping (Double?) -> Void) {
        let start = Date()
        downloadTask?.cancel()
        // A download task streams to disk instead of buffering all 25 MB in memory.
        let task = session.downloadTask(with: Self.downloadURL) { fileURL, response, error in
            if let urlError = error as? URLError, urlError.code == .cancelled {
                completion(nil)
                return
            }
            guard error == nil, fileURL != nil, (response as? HTTPURLResponse)?.statusCode == 200 else {
                completion(nil)
                return
            }
            let elapsed = Date().timeIntervalSince(start)
            guard elapsed > 0 else { completion(nil); return }
            completion(Double(Self.downloadBytes) * 8 / elapsed / 1_000_000)
        }
        downloadTask = task
        task.resume()
    }

    private func measureUpload(completion: @escaping (Double?) -> Void) {
        var request = URLRequest(url: Self.uploadURL)
        request.httpMethod = "POST"
        request.httpBody   = uploadPayload
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")

        let start = Date()
        uploadTask?.cancel()
        let task = session.dataTask(with: request) { _, response, error in
            if let urlError = error as? URLError, urlError.code == .cancelled {
                completion(nil)
                return
            }
            guard error == nil, (response as? HTTPURLResponse)?.statusCode == 200 else {
                completion(nil)
                return
            }
            let elapsed = Date().timeIntervalSince(start)
            guard elapsed > 0 else { completion(nil); return }
            completion(Double(self.uploadPayload.count) * 8 / elapsed / 1_000_000)
        }
        uploadTask = task
        task.resume()
    }
}
