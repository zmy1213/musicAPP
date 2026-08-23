import Combine
import Foundation

enum DownloadJobState: String, Codable {
    case waiting
    case downloading
    case paused
    case merging
    case completed
    case failed
    case cancelled

    var title: String {
        switch self {
        case .waiting: "等待中"
        case .downloading: "下载中"
        case .paused: "已暂停"
        case .merging: "正在合并音视频"
        case .completed: "已完成"
        case .failed: "下载失败"
        case .cancelled: "已取消"
        }
    }
}

struct DownloadResourceProgress: Codable {
    var received: Int64 = 0
    var expected: Int64 = 0
    var isComplete = false
    var resumeData: Data?
}

struct DownloadJob: Identifiable, Codable {
    let id: UUID
    let candidate: VideoCandidate
    let createdAt: Date
    var state: DownloadJobState
    var resources: [String: DownloadResourceProgress]
    var speedBytesPerSecond: Double
    var failureReason: String?

    var receivedBytes: Int64 { resources.values.reduce(0) { $0 + $1.received } }
    var expectedBytes: Int64 {
        let values = Array(resources.values)
        let measured = values.reduce(0) { $0 + max($1.expected, 0) }
        if values.allSatisfy({ $0.expected > 0 }) { return measured }
        return candidate.estimatedSize ?? measured
    }
    var progress: Double {
        guard expectedBytes > 0 else { return 0 }
        return min(max(Double(receivedBytes) / Double(expectedBytes), 0), 1)
    }
    var remainingSeconds: TimeInterval? {
        guard speedBytesPerSecond > 1, expectedBytes > receivedBytes else { return nil }
        return Double(expectedBytes - receivedBytes) / speedBytesPerSecond
    }
}

@MainActor
final class DownloadManager: NSObject, ObservableObject {
    @Published private(set) var jobs: [DownloadJob] = []

    private weak var library: MusicLibrary?
    private var lastSamples: [UUID: (date: Date, bytes: Int64)] = [:]
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(
            withIdentifier: "com.quietmusic.media-downloads"
        )
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.waitsForConnectivity = true
        configuration.allowsExpensiveNetworkAccess = true
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    override init() {
        super.init()
        load()
    }

    func connect(to library: MusicLibrary) {
        self.library = library
        reconnectTasks()
    }

    @discardableResult
    func add(_ candidate: VideoCandidate) -> Bool {
        if let existing = jobs.first(where: {
            $0.candidate.id == candidate.id && [.waiting, .downloading, .paused, .merging].contains($0.state)
        }) {
            library?.importMessage = "《\(existing.candidate.title)》已在下载任务中"
            return false
        }
        var resources = ["video": DownloadResourceProgress()]
        if candidate.audioURL != nil { resources["audio"] = DownloadResourceProgress() }
        let job = DownloadJob(
            id: UUID(),
            candidate: candidate,
            createdAt: .now,
            state: .waiting,
            resources: resources,
            speedBytesPerSecond: 0,
            failureReason: nil
        )
        jobs.insert(job, at: 0)
        save()
        start(jobID: job.id)
        return true
    }

    func pause(_ jobID: UUID) {
        update(jobID) { job in
            job.state = .paused
            job.speedBytesPerSecond = 0
        }
        session.getAllTasks { [weak self] tasks in
            for case let task as URLSessionDownloadTask in tasks
            where Self.jobID(from: task.taskDescription) == jobID {
                task.cancel(byProducingResumeData: { data in
                    guard let data, let role = Self.role(from: task.taskDescription) else { return }
                    Task { @MainActor [weak self] in
                        self?.update(jobID) { $0.resources[role]?.resumeData = data }
                    }
                })
            }
        }
    }

    func resume(_ jobID: UUID) {
        guard let job = jobs.first(where: { $0.id == jobID }) else { return }
        update(jobID) {
            $0.state = .downloading
            $0.failureReason = nil
        }
        for (role, resource) in job.resources where !resource.isComplete {
            if let data = resource.resumeData {
                let task = session.downloadTask(withResumeData: data)
                task.taskDescription = Self.description(jobID: jobID, role: role)
                task.resume()
            } else {
                startResource(jobID: jobID, role: role)
            }
        }
    }

    func retry(_ jobID: UUID) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        removeStagingFiles(for: jobID)
        for role in jobs[index].resources.keys {
            jobs[index].resources[role] = DownloadResourceProgress()
        }
        jobs[index].failureReason = nil
        jobs[index].state = .waiting
        jobs[index].speedBytesPerSecond = 0
        save()
        start(jobID: jobID)
    }

    func cancel(_ jobID: UUID) {
        update(jobID) {
            $0.state = .cancelled
            $0.speedBytesPerSecond = 0
        }
        session.getAllTasks { tasks in
            for task in tasks where Self.jobID(from: task.taskDescription) == jobID {
                task.cancel()
            }
        }
        removeStagingFiles(for: jobID)
    }

    func remove(_ jobID: UUID) {
        cancel(jobID)
        jobs.removeAll { $0.id == jobID }
        save()
    }

    private func start(jobID: UUID) {
        update(jobID) {
            $0.state = .downloading
            $0.failureReason = nil
        }
        guard let job = jobs.first(where: { $0.id == jobID }) else { return }
        for role in job.resources.keys { startResource(jobID: jobID, role: role) }
    }

    private func startResource(jobID: UUID, role: String) {
        guard
            let job = jobs.first(where: { $0.id == jobID }),
            let url = role == "audio" ? job.candidate.audioURL : job.candidate.url
        else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148",
            forHTTPHeaderField: "User-Agent"
        )
        if let referer = job.candidate.referer {
            request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        }
        let task = session.downloadTask(with: request)
        task.taskDescription = Self.description(jobID: jobID, role: role)
        task.resume()
    }

    private func reconnectTasks() {
        session.getAllTasks { [weak self] tasks in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let activeIDs = Set(tasks.compactMap { Self.jobID(from: $0.taskDescription) })
                for job in self.jobs where [.waiting, .downloading].contains(job.state) && !activeIDs.contains(job.id) {
                    self.resume(job.id)
                }
            }
        }
    }

    private func updateProgress(
        jobID: UUID,
        role: String,
        received: Int64,
        expected: Int64
    ) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        jobs[index].resources[role]?.received = received
        if expected > 0 { jobs[index].resources[role]?.expected = expected }
        let now = Date()
        if let sample = lastSamples[jobID], now.timeIntervalSince(sample.date) >= 0.5 {
            let delta = max(jobs[index].receivedBytes - sample.bytes, 0)
            let instantaneous = Double(delta) / now.timeIntervalSince(sample.date)
            jobs[index].speedBytesPerSecond = jobs[index].speedBytesPerSecond == 0
                ? instantaneous
                : jobs[index].speedBytesPerSecond * 0.65 + instantaneous * 0.35
            lastSamples[jobID] = (now, jobs[index].receivedBytes)
        } else if lastSamples[jobID] == nil {
            lastSamples[jobID] = (now, jobs[index].receivedBytes)
        }
    }

    private func resourceFinished(jobID: UUID, role: String) {
        guard
            let current = jobs.first(where: { $0.id == jobID }),
            current.state != .cancelled
        else { return }
        update(jobID) { $0.resources[role]?.isComplete = true }
        guard
            let job = jobs.first(where: { $0.id == jobID }),
            job.resources.values.allSatisfy(\.isComplete)
        else { return }
        update(jobID) {
            $0.state = .merging
            $0.speedBytesPerSecond = 0
        }
        Task { @MainActor [weak self] in
            guard let self, let job = self.jobs.first(where: { $0.id == jobID }) else { return }
            let videoURL = Self.stagingURL(jobID: jobID, role: "video")
            let audioURL = job.candidate.audioURL == nil
                ? nil
                : Self.stagingURL(jobID: jobID, role: "audio")
            do {
                let grabbed = try await VideoGrabber.finishDownloaded(
                    job.candidate,
                    videoURL: videoURL,
                    audioURL: audioURL
                )
                let track = try await self.library?.addDownloadedVideo(
                    from: grabbed.fileURL,
                    suggestedTitle: grabbed.suggestedTitle
                )
                if grabbed.fileURL != videoURL { try? FileManager.default.removeItem(at: grabbed.fileURL) }
                self.removeStagingFiles(for: jobID)
                self.update(jobID) {
                    $0.state = .completed
                    $0.failureReason = nil
                }
                if let track { self.library?.importMessage = "《\(track.title)》已加入本地 MV" }
            } catch {
                self.fail(jobID, reason: error.localizedDescription)
            }
        }
    }

    private func fail(_ jobID: UUID, reason: String) {
        update(jobID) {
            guard $0.state != .paused && $0.state != .cancelled else { return }
            $0.state = .failed
            $0.failureReason = reason
            $0.speedBytesPerSecond = 0
        }
    }

    private func update(_ jobID: UUID, mutation: (inout DownloadJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == jobID }) else { return }
        mutation(&jobs[index])
        save()
    }

    private func load() {
        guard
            let data = try? Data(contentsOf: Storage.downloadJobsURL),
            let values = try? JSONDecoder().decode([DownloadJob].self, from: data)
        else { return }
        jobs = values.map { value in
            var job = value
            if job.state == .merging { job.state = .downloading }
            return job
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(jobs) else { return }
        try? data.write(to: Storage.downloadJobsURL, options: .atomic)
    }

    private func removeStagingFiles(for jobID: UUID) {
        for role in ["video", "audio"] {
            try? FileManager.default.removeItem(at: Self.stagingURL(jobID: jobID, role: role))
        }
    }

    nonisolated private static func stagingURL(jobID: UUID, role: String) -> URL {
        let fileExtension = role == "audio" ? "m4a" : "mp4"
        return Storage.documents
            .appendingPathComponent(Storage.downloadsFolder, isDirectory: true)
            .appendingPathComponent("\(jobID.uuidString)-\(role).\(fileExtension)")
    }

    nonisolated private static func description(jobID: UUID, role: String) -> String {
        "\(jobID.uuidString)|\(role)"
    }

    nonisolated private static func jobID(from description: String?) -> UUID? {
        description?.split(separator: "|").first.flatMap { UUID(uuidString: String($0)) }
    }

    nonisolated private static func role(from description: String?) -> String? {
        guard let value = description?.split(separator: "|"), value.count == 2 else { return nil }
        return String(value[1])
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async {
            QuietMusicAppDelegate.current?.finishBackgroundDownloadEvents()
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard
            let jobID = Self.jobID(from: downloadTask.taskDescription),
            let role = Self.role(from: downloadTask.taskDescription)
        else { return }
        Task { @MainActor [weak self] in
            self?.updateProgress(
                jobID: jobID,
                role: role,
                received: totalBytesWritten,
                expected: totalBytesExpectedToWrite
            )
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard
            let jobID = Self.jobID(from: downloadTask.taskDescription),
            let role = Self.role(from: downloadTask.taskDescription)
        else { return }
        let destination = Self.stagingURL(jobID: jobID, role: role)
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            Task { @MainActor [weak self] in self?.resourceFinished(jobID: jobID, role: role) }
        } catch {
            Task { @MainActor [weak self] in self?.fail(jobID, reason: error.localizedDescription) }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error, let jobID = Self.jobID(from: task.taskDescription) else { return }
        let nsError = error as NSError
        let resumeData = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        let role = Self.role(from: task.taskDescription)
        Task { @MainActor [weak self] in
            if let role, let resumeData {
                self?.update(jobID) { $0.resources[role]?.resumeData = resumeData }
            }
            self?.fail(jobID, reason: error.localizedDescription)
        }
    }
}
