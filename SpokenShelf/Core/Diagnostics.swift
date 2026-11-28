import Foundation
import MetricKit
import os

/// Signposted intervals for the performance budget. They show in
/// Instruments' Points of Interest track and are what the XCTest
/// `XCTOSSignpostMetric` performance tests measure.
enum PerfSignpost {
    static let subsystem = "tv.cruzjones.spokenshelf"
    static let signposter = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)

    static func begin(_ name: StaticString) -> OSSignpostIntervalState {
        signposter.beginInterval(name, id: signposter.makeSignpostID())
    }

    static func end(_ name: StaticString, _ state: OSSignpostIntervalState) {
        signposter.endInterval(name, state)
    }

    static func event(_ name: StaticString) {
        signposter.emitEvent(name)
    }

    // Launch to first Home frame, and Resume tap to first audio, span
    // several objects, so they are held here.
    nonisolated(unsafe) private static var launchState: OSSignpostIntervalState?
    nonisolated(unsafe) private static var resumeState: OSSignpostIntervalState?
    private static let lock = NSLock()

    static func beginLaunch() {
        lock.withLock { launchState = begin("Launch to Home") }
    }

    static func endLaunch() {
        lock.withLock {
            if let state = launchState { end("Launch to Home", state) }
            launchState = nil
        }
    }

    static func beginResume() {
        lock.withLock {
            if let state = resumeState { end("Resume to audio", state) }
            resumeState = begin("Resume to audio")
        }
    }

    static func endResume() {
        lock.withLock {
            if let state = resumeState { end("Resume to audio", state) }
            resumeState = nil
        }
    }
}

/// A small ring buffer of recent sync and download errors, plus MetricKit
/// summaries, for the diagnostics export. Never holds tokens, addresses or
/// user names: callers pass messages, and `redact` strips URLs anyway.
final class DiagnosticsLog: NSObject, @unchecked Sendable, MXMetricManagerSubscriber {
    static let shared = DiagnosticsLog()

    private let lock = NSLock()
    private var entries: [(Date, String)] = []
    private var metricSummaries: [String] = []
    private let capacity = 100

    func record(_ message: String) {
        let clean = Self.redact(message)
        lock.withLock {
            entries.append((Date(), clean))
            if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        }
    }

    var recentEntries: [(Date, String)] { lock.withLock { entries } }
    var metrics: [String] { lock.withLock { metricSummaries } }

    func startMetricKit() {
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        let lines = payloads.map { payload -> String in
            var parts = ["Metrics \(payload.timeStampBegin.formatted(.iso8601))–\(payload.timeStampEnd.formatted(.iso8601))"]
            if let launch = payload.applicationLaunchMetrics {
                let first = launch.histogrammedTimeToFirstDraw.bucketEnumerator.allObjects.count
                parts.append("launch histogram buckets: \(first)")
            }
            if let hangs = payload.applicationResponsivenessMetrics {
                parts.append("hang buckets: \(hangs.histogrammedApplicationHangTime.bucketEnumerator.allObjects.count)")
            }
            return parts.joined(separator: "; ")
        }
        lock.withLock { metricSummaries.append(contentsOf: lines) }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let lines = payloads.map { payload in
            "Diagnostics: \(payload.hangDiagnostics?.count ?? 0) hangs, \(payload.crashDiagnostics?.count ?? 0) crashes"
        }
        lock.withLock { metricSummaries.append(contentsOf: lines) }
    }

    /// Replaces anything that looks like a URL, an email address or a
    /// bearer token.
    static func redact(_ text: String) -> String {
        var result = text
        let patterns = [
            #"[a-zA-Z][a-zA-Z0-9+.-]*://[^\s"']+"#,
            #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            #"(?i)bearer\s+[A-Za-z0-9._~+/=-]+"#,
            #"eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#,
        ]
        for pattern in patterns {
            result = result.replacingOccurrences(of: pattern, with: "<redacted>", options: .regularExpression)
        }
        return result
    }
}
