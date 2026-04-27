import Foundation

/// Reads live-server credentials for UI smoke tests. Order of resolution:
/// 1. Env vars `SPOKENSHELF_UITEST_URL/USER/PASS` (for CI-ish runs)
/// 2. A gitignored file at `/tmp/spokenshelf-uitest.env` in KEY=VALUE format
/// 3. Nothing — callers should skip the test
enum UITestCreds {
    struct Value {
        let url: String
        let user: String
        let pass: String
    }

    static func load() -> Value? {
        let env = ProcessInfo.processInfo.environment
        if let url = env["SPOKENSHELF_UITEST_URL"],
           let user = env["SPOKENSHELF_UITEST_USER"],
           let pass = env["SPOKENSHELF_UITEST_PASS"] {
            return Value(url: url, user: user, pass: pass)
        }
        let path = "/tmp/spokenshelf-uitest.env"
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        var map: [String: String] = [:]
        for line in contents.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            map[String(parts[0])] = String(parts[1])
        }
        guard let url = map["SPOKENSHELF_UITEST_URL"],
              let user = map["SPOKENSHELF_UITEST_USER"],
              let pass = map["SPOKENSHELF_UITEST_PASS"] else { return nil }
        return Value(url: url, user: user, pass: pass)
    }
}
