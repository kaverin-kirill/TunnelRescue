import Foundation

/// Freeze only runtime peer endpoints; source configurations and keys are untouched.
nonisolated enum RecoveryEndpointConfig {
    static func replacing(in text: String, endpoints: [String: String]) -> String {
        var result: [String] = [], section: [String] = []
        func value(_ line: String, key: String) -> String? {
            let clean = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let parts = clean.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == key else { return nil }
            return parts[1].trimmingCharacters(in: .whitespaces)
        }
        func flush() {
            guard section.first?.split(separator: "#", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces).lowercased() == "[peer]",
                  let key = section.compactMap({ value($0, key: "publickey") }).first,
                  let endpoint = endpoints[key] else { result += section; section = []; return }
            var replaced = false
            for line in section {
                if value(line, key: "endpoint") != nil { result.append("Endpoint = \(endpoint)"); replaced = true }
                else { result.append(line) }
            }
            if !replaced { result.append("Endpoint = \(endpoint)") }
            section = []
        }
        for line in text.components(separatedBy: .newlines) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("[") { flush() }
            section.append(line)
        }
        flush()
        return result.joined(separator: "\n")
    }
}
