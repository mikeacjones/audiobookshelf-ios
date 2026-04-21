import Foundation

/// Reads live-server credentials for UI smoke tests. Order of resolution:
/// 1. Env vars `ABS_UITEST_URL/USER/PASS` (for CI-ish runs)
/// 2. A gitignored file at `/tmp/abs-uitest.env` in KEY=VALUE format
/// 3. Nothing — callers should skip the test
enum UITestCreds {
    struct Value {
        let url: String
        let user: String
        let pass: String
    }

    static func load() -> Value? {
        let env = ProcessInfo.processInfo.environment
        if let url = env["ABS_UITEST_URL"],
           let user = env["ABS_UITEST_USER"],
           let pass = env["ABS_UITEST_PASS"] {
            return Value(url: url, user: user, pass: pass)
        }
        let path = "/tmp/abs-uitest.env"
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var map: [String: String] = [:]
        for line in contents.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            map[String(parts[0])] = String(parts[1])
        }
        guard let url = map["ABS_UITEST_URL"],
              let user = map["ABS_UITEST_USER"],
              let pass = map["ABS_UITEST_PASS"] else { return nil }
        return Value(url: url, user: user, pass: pass)
    }
}
