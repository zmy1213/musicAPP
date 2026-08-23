import SwiftUI

struct DownloadTasksView: View {
    @EnvironmentObject private var manager: DownloadManager

    private var activeJobs: [DownloadJob] {
        manager.jobs.filter { ![.completed, .failed, .cancelled].contains($0.state) }
    }

    private var historyJobs: [DownloadJob] {
        manager.jobs.filter { [.completed, .failed, .cancelled].contains($0.state) }
    }

    private var completedCount: Int {
        manager.jobs.filter { $0.state == .completed }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                if manager.jobs.isEmpty {
                    ContentUnavailableView(
                        "没有下载任务",
                        systemImage: "arrow.down.circle",
                        description: Text("在视频抓取页面选择画质后，任务会显示在这里。")
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
                } else {
                    if !activeJobs.isEmpty {
                        DownloadTaskSection(title: "进行中", count: activeJobs.count) {
                            ForEach(activeJobs) { job in
                                DownloadJobRow(job: job, manager: manager)
                            }
                        }
                    }

                    if !historyJobs.isEmpty {
                        DownloadTaskSection(title: "历史记录", count: historyJobs.count) {
                            ForEach(historyJobs) { job in
                                DownloadJobRow(job: job, manager: manager)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: QuietLayout.maximumContentWidth, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(MusicTheme.canvas)
        .navigationTitle("下载任务")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Label("下载概览", systemImage: "arrow.down.circle.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(MusicTheme.accent)

                Text(headerDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 16) {
                DownloadTaskMetric(value: activeJobs.count, label: "进行中", tint: MusicTheme.indigo)
                DownloadTaskMetric(value: completedCount, label: "已完成", tint: .green)
            }
        }
        .padding(.bottom, 2)
    }

    private var headerDescription: String {
        if activeJobs.isEmpty {
            return completedCount == 0 ? "选择视频后，下载进度会显示在这里" : "所有下载已处理完成"
        }
        return "\(activeJobs.count) 个任务正在处理，可在后台继续下载"
    }
}

private struct DownloadTaskMetric: View {
    let value: Int
    let label: String
    let tint: Color

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text("\(value)")
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 45, alignment: .trailing)
    }
}

private struct DownloadTaskSection<Content: View>: View {
    let title: String
    let count: Int
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text("\(count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(MusicTheme.surface, in: Capsule())
                Spacer()
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                content
            }
            .background(MusicTheme.surface.opacity(0.68), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(MusicTheme.separator, lineWidth: 0.5)
            }
        }
    }
}

private struct DownloadJobRow: View {
    let job: DownloadJob
    @ObservedObject var manager: DownloadManager

    private var isActive: Bool {
        [.waiting, .downloading, .paused, .merging].contains(job.state)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: stateIcon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(stateColor)
                    .frame(width: 26, height: 30)

                VStack(alignment: .leading, spacing: 4) {
                    Text(job.candidate.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(isActive ? 2 : 1)

                    Text(metadataText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                statusBadge

                actions
            }

            if isActive {
                activeDetail
            } else if let reason = job.failureReason, job.state == .failed {
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.leading, 38)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, isActive ? 14 : 12)
        .background(alignment: .bottom) {
            if !isLastJob {
                Divider().padding(.leading, 56)
            }
        }
    }

    private var isLastJob: Bool {
        // The container uses dividers as a visual rhythm; an extra final divider is harmless in dynamic lists.
        false
    }

    private var metadataText: String {
        let source = job.candidate.sourceDescription
        let size = job.expectedBytes > 0
            ? ByteCountFormatter.string(fromByteCount: job.expectedBytes, countStyle: .file)
            : "大小待确定"
        return "\(source) · \(size)"
    }

    private var statusBadge: some View {
        Text(job.state.title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(stateColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(stateColor.opacity(0.11), in: Capsule())
            .fixedSize()
    }

    @ViewBuilder
    private var actions: some View {
        switch job.state {
        case .waiting, .downloading:
            HStack(spacing: 4) {
                taskButton(systemName: "pause.fill", label: "暂停下载") { manager.pause(job.id) }
                taskButton(systemName: "xmark", label: "取消下载", role: .destructive) { manager.cancel(job.id) }
            }
        case .paused:
            HStack(spacing: 4) {
                taskButton(systemName: "play.fill", label: "继续下载") { manager.resume(job.id) }
                taskButton(systemName: "xmark", label: "取消下载", role: .destructive) { manager.cancel(job.id) }
            }
        case .failed, .cancelled:
            HStack(spacing: 4) {
                taskButton(systemName: "arrow.clockwise", label: "重试下载") { manager.retry(job.id) }
                taskButton(systemName: "trash", label: "移除记录", role: .destructive) { manager.remove(job.id) }
            }
        case .completed:
            taskButton(systemName: "trash", label: "移除记录", role: .destructive) { manager.remove(job.id) }
        case .merging:
            ProgressView().controlSize(.small).frame(width: 30, height: 30)
        }
    }

    private var activeDetail: some View {
        VStack(spacing: 7) {
            ProgressView(value: job.progress)
                .tint(stateColor)

            HStack(spacing: 0) {
                Text(sizeText)
                Spacer()
                if job.state == .downloading {
                    Text(speedText)
                    if let remaining = job.remainingSeconds {
                        Text(" · 剩余 \(duration(remaining))")
                    }
                } else if job.state == .merging {
                    Text("正在无损合并音视频")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(.leading, 38)
    }

    private func taskButton(
        systemName: String,
        label: String,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Image(systemName: systemName)
                .font(.subheadline.weight(.semibold))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(role == .destructive ? MusicTheme.accent : Color.secondary)
        .background(
            role == .destructive ? MusicTheme.accentSoft : MusicTheme.surface,
            in: Circle()
        )
        .accessibilityLabel(label)
        .help(label)
    }

    private var stateIcon: String {
        switch job.state {
        case .completed: "checkmark.circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .paused: "pause.circle.fill"
        case .cancelled: "xmark.circle.fill"
        case .merging: "arrow.triangle.2.circlepath.circle.fill"
        case .waiting, .downloading: "arrow.down.circle.fill"
        }
    }

    private var stateColor: Color {
        switch job.state {
        case .completed: .green
        case .failed: .red
        case .paused, .cancelled: .secondary
        case .waiting, .downloading: MusicTheme.indigo
        case .merging: MusicTheme.amber
        }
    }

    private var sizeText: String {
        let received = ByteCountFormatter.string(fromByteCount: job.receivedBytes, countStyle: .file)
        guard job.expectedBytes > 0 else { return received }
        let expected = ByteCountFormatter.string(fromByteCount: job.expectedBytes, countStyle: .file)
        return "\(received) / \(expected)"
    }

    private var speedText: String {
        guard job.speedBytesPerSecond > 0 else { return "正在测速" }
        return "\(ByteCountFormatter.string(fromByteCount: Int64(job.speedBytesPerSecond), countStyle: .file))/s"
    }

    private func duration(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded()), 0)
        if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
