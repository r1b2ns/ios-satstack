import Foundation

/// Utility for logging HTTP requests as curl commands using `os.Logger`.
enum PrintProtocol {

    /// Logs the request as a curl command at `info` level.
    ///
    /// Secrets are never logged: sensitive header values are masked and
    /// token fields in JSON bodies are reduced to a short prefix.
    static func log(_ request: URLRequest) {
        #if DEBUG
        request.curl()
        #endif
    }

    /// Header names (lowercased) whose values must never appear in logs.
    fileprivate static let sensitiveHeaderNames: Set<String> = ["x-api-key", "authorization", "cookie"]

    /// Returns `body` as a log-safe string: every JSON field whose name contains
    /// "token" is reduced to a short prefix. Non-JSON bodies are summarised by size.
    fileprivate static func redactedBody(_ body: Data) -> String {
        guard var object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return "<\(body.count) bytes>"
        }
        for (key, value) in object where key.lowercased().contains("token") {
            object[key] = (value as? String).map { Log.redacted($0) } ?? "<redacted>"
        }
        guard
            let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
            let string = String(data: data, encoding: .utf8)
        else {
            return "<\(body.count) bytes>"
        }
        return string
    }

    /// Logs response data for a given scope and URL at `info` level.
    static func logDebugData(scope: String, url: String?, data: Data?) {
        Log.print.info("🔬 DEBUG MODE ON FOR: \(scope)")
        Log.print.info("📡 URL: \(url ?? "No URL passed")")
        Log.print.info("\(data?.debugString ?? "No Data passed")")
    }
}

// MARK: - URLRequest curl logging

private extension URLRequest {
    func curl() {
        guard let url = self.url else {
            Log.print.warning("⚠️ URLRequest has no URL")
            return
        }

        var baseCommand = #"curl "\#(url.absoluteString)""#
        if self.httpMethod == "HEAD" {
            baseCommand += " --head"
        }

        var command = [baseCommand]
        if let method = self.httpMethod, method != "GET" && method != "HEAD" {
            command.append("-X \(method)")
        }

        if let headers = self.allHTTPHeaderFields {
            for (key, value) in headers {
                let isSensitive = PrintProtocol.sensitiveHeaderNames.contains(key.lowercased())
                command.append("-H '\(key): \(isSensitive ? "<redacted>" : value)'")
            }
        }

        if let data = self.httpBody {
            command.append("-d '\(PrintProtocol.redactedBody(data))'")
        }

        let curlCommand = command.joined(separator: " \\\n\t")
        Log.print.info("📡 \(curlCommand)")
    }
}

// MARK: - Data debug helpers

private extension Data {
    var debugString: String {
        String(data: self, encoding: .utf8)?.replacingOccurrences(of: "\\/", with: "/") ?? "Unable to decode data"
    }
}
