import Foundation
import os

/// 开发版按启动参数开启，只记录固定操作名、数量和耗时，不记录私人资料。
nonisolated struct PerformanceTrace: Sendable {
    enum Operation: String, Sendable {
        case startup, databaseOpen, archiveCapture, salesBackfill, trashMaintenance
        case playbackRestore, homeLoad, homePrepare, rosterLoad, rosterPrepare
        case peoplePrepare, workDetailLoad, overviewRead, directoryScan, tabChange, detailPanelChange
        case authorSummary, categoryPrepare, homeListeningSummary
        case fileImportFolders, fileImportPickerRequest, fileImportPickerReturn, fileImportCopy, fileImportRefresh
        case pendingScan, pendingMovePreparation, pendingMove, mediaScan, savedTrackRead, audioDurationRead
    }

    #if DEBUG
    private static let enabled = ProcessInfo.processInfo.arguments.contains("-CherryPlayPerformance")
    private static let log = OSLog(subsystem: "CherryPlay.Performance", category: "Baseline")
    private let operation: Operation
    private let count: Int
    private let started: TimeInterval?
    private let signpostID: OSSignpostID
    #endif

    static func begin(_ operation: Operation, count: Int = 0) -> Self {
        #if DEBUG
        let started = enabled ? ProcessInfo.processInfo.systemUptime : nil
        let id = enabled ? OSSignpostID(log: log) : .invalid
        if enabled {
            os_signpost(.begin, log: log, name: "MeasuredOperation", signpostID: id,
                        "%{public}s count=%{public}ld", operation.rawValue, count)
        }
        return Self(operation: operation, count: count, started: started, signpostID: id)
        #else
        return Self()
        #endif
    }

    /// 开关判断供较昂贵的音频属性采样使用；Release 不采样。
    static var isEnabled: Bool {
        #if DEBUG
        enabled
        #else
        false
        #endif
    }

    /// 数值采样用于核对渲染、输入预读和输出延迟；不记录媒体或字幕内容。
    static func playbackClock(position: Double, render: Double, input: Double, latency: Double, rate: Float) {
        #if DEBUG
        guard enabled else { return }
        os_log(.info, log: log,
               "[Performance] playbackClock media_s=%{public}.4f render_s=%{public}.4f input_s=%{public}.4f downstream_s=%{public}.4f rate=%{public}.2f",
               position, render, input, latency, Double(rate))
        #endif
    }

    /// 每个 begin 在调用处用 defer 配对，包括取消和抛错路径。
    func end() {
        #if DEBUG
        guard let started else { return }
        let milliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1_000
        os_signpost(.end, log: Self.log, name: "MeasuredOperation", signpostID: signpostID,
                    "%{public}s ms=%{public}.2f", operation.rawValue, milliseconds)
        os_log(.info, log: Self.log, "[Performance] %{public}s count=%{public}ld ms=%{public}.2f",
               operation.rawValue, count, milliseconds)
        #endif
    }

    /// 只标记动作时刻，不将状态变化误算为屏幕已绘制完成。
    static func event(_ operation: Operation, count: Int = 0) {
        #if DEBUG
        guard enabled else { return }
        os_signpost(.event, log: log, name: "UserAction",
                    "%{public}s value=%{public}ld", operation.rawValue, count)
        os_log(.info, log: log, "[Performance] %{public}s value=%{public}ld", operation.rawValue, count)
        #endif
    }
}
