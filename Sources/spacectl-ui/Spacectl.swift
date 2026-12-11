import Foundation

enum SpacectlError: LocalizedError {
    case notFound
    case failed(status: Int32, stderr: String)

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "spacectl was not found. Install it (brew install spacelift-io/spacelift/spacectl) and authenticate in Settings (⌘,)."
        case .failed(let status, let stderr):
            let msg = Spacectl.cleanErrorMessage(stderr)
            return msg.isEmpty ? "spacectl exited with status \(status)" : msg
        }
    }
}

struct SpacectlCLIInfo: Equatable {
    let path: String
    let version: String
}

struct SpacectlProfile: Decodable, Equatable {
    var current: Bool?
    var alias: String?
    var endpoint: String?
    var type: String?
}

/// Thin wrapper that shells out to spacectl. All data access goes through here so it can be
/// swapped for direct GraphQL calls later.
enum Spacectl {
    // GUI apps do not inherit the shell PATH, so probe PATH (when launched from a terminal) plus standard locations.
    private static let candidates = [
        "/opt/homebrew/bin/spacectl",
        "/usr/local/bin/spacectl",
        NSHomeDirectory() + "/.local/bin/spacectl",
        NSHomeDirectory() + "/go/bin/spacectl",
    ]

    static func locate() -> String? {
        var paths: [String] = []
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            for dir in envPath.split(separator: ":").map(String.init) where !dir.isEmpty {
                paths.append((dir as NSString).appendingPathComponent("spacectl"))
            }
        }
        paths.append(contentsOf: candidates)
        var seen = Set<String>()
        for path in paths where seen.insert(path).inserted {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    static func detectCLI() async -> SpacectlCLIInfo? {
        guard let path = locate() else { return nil }
        let version: String
        if let (out, err) = try? await execute(["version"]) {
            let combined = String(decoding: out, as: UTF8.self) + "\n" + String(decoding: err, as: UTF8.self)
            version = parseVersion(from: combined) ?? "installed"
        } else {
            version = "installed"
        }
        return SpacectlCLIInfo(path: path, version: version)
    }

    private static func parseVersion(from output: String) -> String? {
        for line in output.components(separatedBy: .newlines) {
            let lower = line.lowercased()
            if let range = lower.range(of: "spacectl version") {
                let rest = line[range.upperBound...]
                    .trimmingCharacters(in: CharacterSet(charactersIn: ": \t"))
                if let token = rest.split(whereSeparator: { $0 == "," || $0.isWhitespace }).first, !token.isEmpty {
                    return String(token)
                }
            }
        }
        return nil
    }

    /// Strips spacectl's generic instance-type warning when a real error message follows it.
    static func cleanErrorMessage(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let filtered = lines.filter { !$0.contains("Warning: Unable to determine Spacelift instance type") }
        return (filtered.isEmpty ? lines : filtered).joined(separator: "\n")
    }

    static func run(_ arguments: [String]) async throws -> Data { try await execute(arguments).out }

    /// Runs spacectl and returns both streams; some commands print the new run's ID on stderr.
    static func execute(_ arguments: [String]) async throws -> (out: Data, err: Data) {
        guard let path = locate() else { throw SpacectlError.notFound }
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            var env = ProcessInfo.processInfo.environment
            env["NO_COLOR"] = "1"
            process.environment = env
            process.standardInput = FileHandle.nullDevice

            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            try process.run()

            // Drain stderr concurrently so a chatty failure cannot fill the pipe and deadlock us.
            let errTask = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }
            let outData = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let errData = await errTask.value

            guard process.terminationStatus == 0 else {
                throw SpacectlError.failed(status: process.terminationStatus,
                                           stderr: String(decoding: errData, as: UTF8.self))
            }
            return (outData, errData)
        }.value
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }

    /// spacectl prints JSON `null`, not `[]`, when a list is empty (for example a stack that never ran).
    private static func decodeList<T: Decodable>(_ type: T.Type, from data: Data) throws -> [T] {
        try JSONDecoder().decode([T]?.self, from: data) ?? []
    }

    // MARK: Profiles & authentication

    enum SessionCheckResult {
        case authenticated
        case unauthenticated(String)
        case indeterminate
    }

    static func profiles() async -> [SpacectlProfile] {
        guard let data = try? await run(["profile", "list", "-o", "json"]),
              let list = try? decodeList(SpacectlProfile.self, from: data) else { return [] }
        return list.map { p in
            var copy = p
            if let ep = copy.endpoint { copy.endpoint = trimSlash(ep) }
            return copy
        }
    }

    static func currentProfile() async -> SpacectlProfile? {
        await profiles().first(where: { $0.current == true })
    }

    /// Base URL of the active Spacelift account (from `SPACELIFT_API_KEY_ENDPOINT` or the current `spacectl` profile).
    static func currentEndpoint() async -> String? {
        if let env = ProcessInfo.processInfo.environment["SPACELIFT_API_KEY_ENDPOINT"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !env.isEmpty {
            return trimSlash(env)
        }
        guard let endpoint = await currentProfile()?.endpoint, !endpoint.isEmpty else { return nil }
        return trimSlash(endpoint)
    }

    /// Normalizes a user-entered domain or URL into a clean `https://...` Spacelift origin.
    static func normalizeEndpoint(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty, !s.contains(where: \.isWhitespace) else { return nil }
        if !s.contains("://") { s = "https://" + s }
        guard var components = URLComponents(string: s),
              let scheme = components.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = components.host?.lowercased(),
              !host.isEmpty,
              (host.contains(".") || host == "localhost") else { return nil }
        components.scheme = scheme
        components.host = host
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url.map { trimSlash($0.absoluteString) }
    }

    /// Reuses an existing profile alias for that endpoint when available, otherwise derives it from the first DNS label.
    static func deriveAlias(for endpoint: String, profiles: [SpacectlProfile] = []) -> String {
        let target = trimSlash(endpoint).lowercased()
        if let existing = profiles.first(where: {
            guard let ep = $0.endpoint else { return false }
            return trimSlash(ep).lowercased() == target
        })?.alias?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty {
            return existing
        }
        if let host = URL(string: endpoint)?.host?.lowercased(),
           let firstLabel = host.split(separator: ".").first {
            let cleaned = String(firstLabel.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
            if !cleaned.isEmpty { return cleaned }
        }
        return "default"
    }

    /// Authenticates via `spacectl profile login <alias> --endpoint <endpoint> --method browser`, terminating the CLI on cancel.
    static func loginWithBrowser(alias: String, endpoint: String) async throws {
        guard let path = locate() else { throw SpacectlError.notFound }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["profile", "login", alias, "--endpoint", endpoint, "--method", "browser"]
        var env = ProcessInfo.processInfo.environment
        env["NO_COLOR"] = "1"
        process.environment = env
        process.standardInput = FileHandle.nullDevice

        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()

        try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                let errTask = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }
                _ = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let errData = await errTask.value
                try Task.checkCancellation()
                guard process.terminationStatus == 0 else {
                    throw SpacectlError.failed(status: process.terminationStatus,
                                               stderr: String(decoding: errData, as: UTF8.self))
                }
            }.value
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    static func isNetworkError(_ raw: String) -> Bool {
        let msg = cleanErrorMessage(raw).lowercased()
        let markers = [
            "no such host",
            "dial tcp",
            "connection refused",
            "network is unreachable",
            "i/o timeout",
            "tls handshake timeout",
            "context deadline exceeded",
            "server misbehaving",
            "temporary failure in name resolution",
            "connection reset by peer",
        ]
        return markers.contains { msg.contains($0) }
    }

    static func isMissingSessionError(_ raw: String) -> Bool {
        let msg = cleanErrorMessage(raw).lowercased()
        let markers = [
            "could not build the session",
            "no current profile is set",
            "please login first",
        ]
        return markers.contains { msg.contains($0) }
    }

    /// Verifies session validity via `spacectl whoami` so permission errors on a single resource are not misread as expired auth.
    static func verifySession() async -> SessionCheckResult {
        do {
            _ = try await execute(["whoami"])
            return .authenticated
        } catch SpacectlError.notFound {
            return .indeterminate
        } catch let SpacectlError.failed(_, stderr) {
            if isNetworkError(stderr) { return .indeterminate }
            let msg = cleanErrorMessage(stderr)
            return .unauthenticated(msg.isEmpty ? "Session expired or unauthorized." : msg)
        } catch {
            return .indeterminate
        }
    }

    // MARK: Queries

    private struct WorkerPoolEntry: Decodable {
        var id: String
        var name: String
        var busyWorkers: Int?
        var registeredWorkers: Int?
        var pendingRuns: Int?
    }

    private struct PublicWorkerPoolResponse: Decodable {
        struct DataBody: Decodable { var publicWorkerPool: Pool? }
        struct Pool: Decodable {
            var parallelism: Int?
            var busyWorkers: Int?
            var pendingRuns: Int?
        }
        var data: DataBody?
    }

    /// Status of the account's default worker pool (`workerpool list`), or the public pool when no private pools exist.
    static func defaultWorkerPoolStatus() async throws -> WorkerPoolStatus {
        let data = try await run(["workerpool", "list", "-o", "json"])
        let pools = try decodeList(WorkerPoolEntry.self, from: data)
        if let chosen = pickDefaultPool(from: pools) {
            return WorkerPoolStatus(
                id: chosen.id,
                name: chosen.name,
                busyWorkers: chosen.busyWorkers ?? 0,
                registeredWorkers: chosen.registeredWorkers ?? 0,
                pendingRuns: chosen.pendingRuns ?? 0,
                isPublic: false
            )
        }
        let pubData = try await run(["api", "query { publicWorkerPool { parallelism busyWorkers pendingRuns } }"])
        let pub = try decode(PublicWorkerPoolResponse.self, from: pubData).data?.publicWorkerPool
        return WorkerPoolStatus(
            id: nil,
            name: "Public",
            busyWorkers: pub?.busyWorkers ?? 0,
            registeredWorkers: pub?.parallelism ?? 0,
            pendingRuns: pub?.pendingRuns ?? 0,
            isPublic: true
        )
    }

    private static func pickDefaultPool(from pools: [WorkerPoolEntry]) -> WorkerPoolEntry? {
        guard !pools.isEmpty else { return nil }
        let defaults = pools.filter { $0.name.localizedCaseInsensitiveContains("default") }
        let candidates = defaults.isEmpty ? pools : defaults
        return candidates.sorted { ($0.registeredWorkers ?? 0) > ($1.registeredWorkers ?? 0) }.first
    }

    private static func trimSlash(_ s: String) -> String {
        s.hasSuffix("/") ? String(s.dropLast()) : s
    }

    /// Server-side search: listing every stack without a filter is far too slow for an interactive UI.
    static func searchStacks(_ query: String, limit: Int = 200) async throws -> [Stack] {
        let data = try await run(["stack", "list", "-o", "json", "--search", query, "--limit", String(limit)])
        return try decodeList(Stack.self, from: data).sorted { $0.id < $1.id }
    }

    static func stackDetail(id: String) async throws -> Stack {
        let data = try await run(["stack", "show", "--id", id, "-o", "json"])
        return try decode(Stack.self, from: data)
    }

    /// Tracked runs plus proposed and drift-detection runs, newest first. Without `--preview-runs`
    /// spacectl returns tracked runs only, and the preview list is a separate, non-overlapping set.
    static func runs(stackID: String, max: Int = 10) async throws -> [Run] {
        async let tracked = runList(stackID: stackID, max: max, preview: false)
        async let preview = runList(stackID: stackID, max: max, preview: true)
        let t = try await tracked
        let p = (try? await preview) ?? []   // keep the tracked list usable if the preview call fails
        var seen = Set<String>()
        return (t + p).filter { seen.insert($0.id).inserted }
            .sorted { ($0.createdAt ?? 0) > ($1.createdAt ?? 0) }
    }

    static func runList(stackID: String, max: Int, preview: Bool) async throws -> [Run] {
        var args = ["stack", "run", "list", "--id", stackID, "--max-results", String(max), "-o", "json"]
        if preview { args.append("--preview-runs") }
        var runs = try decodeList(Run.self, from: try await run(args))
        for i in runs.indices { runs[i].isPreview = preview }
        return runs
    }

    static func changes(stackID: String, runID: String) async throws -> [ChangeRow] {
        let data = try await run(["stack", "changes", "--id", stackID, "--run", runID])
        return try decodeList(ChangeSet.self, from: data)
            .flatMap { $0.Resources ?? [] }
            .map { ChangeRow(type: $0.Metadata?.type ?? "-", address: $0.Address, previous: $0.PreviousAddress ?? "") }
    }

    static func environment(stackID: String) async throws -> [EnvRow] {
        let data = try await run(["stack", "environment", "list", "--id", stackID, "-o", "json"])
        return try decodeList(EnvVar.self, from: data).map { v in
            // Spacelift never returns write-only values; show the same placeholders the CLI table does.
            let shown: String
            if v.writeOnly == true { shown = "*****" }
            else if (v.value ?? "").isEmpty && v.runtime == true { shown = "<computed>" }
            else { shown = v.value ?? "" }
            return EnvRow(name: v.name, type: (v.type ?? "-").replacingOccurrences(of: "_", with: " ").capitalized,
                          value: shown, context: v.context ?? "")
        }
    }

    static func outputs(stackID: String) async throws -> [StackOutput] {
        let data = try await run(["stack", "outputs", "--id", stackID, "-o", "json"])
        return try decodeList(StackOutput.self, from: data)
    }

    // MARK: Actions (change Spacelift state; only reachable when the user enabled actions)

    /// States after which a run needs nothing more from the machine, including those waiting for a human.
    static let settledStates: Set<String> = ["FINISHED", "FAILED", "DISCARDED", "CANCELED", "STOPPED", "SKIPPED",
                                             "UNCONFIRMED", "PENDING_REVIEW"]

    /// Starts a tracked run at the branch head, like the web UI's Trigger. It is never confirmed or force-applied
    /// from here: a stack with autodeploy applies on its own, any other waits for a person to confirm.
    @discardableResult
    static func deploy(stackID: String) async throws -> String? {
        try await startRun(stackID: stackID, preview: false)
    }

    /// Starts a proposed run (a preview) at the branch head: it plans and never applies.
    @discardableResult
    static func preview(stackID: String) async throws -> String? {
        try await startRun(stackID: stackID, preview: true)
    }

    private static func startRun(stackID: String, preview: Bool) async throws -> String? {
        let before = try? await runList(stackID: stackID, max: 1, preview: preview).first?.id
        let (out, err) = try await execute(["stack", preview ? "preview" : "deploy", "--id", stackID])
        if let id = runID(in: String(decoding: out, as: UTF8.self) + "\n" + String(decoding: err, as: UTF8.self)) { return id }
        // The output carried no ID: fall back to the newest run of that kind, if it appeared just now.
        let after = try? await runList(stackID: stackID, max: 1, preview: preview).first?.id
        return after != before ? after : nil
    }

    static func retry(stackID: String, runID: String) async throws {
        _ = try await execute(["stack", "retry", "--id", stackID, "--run", runID])
    }

    static func confirm(stackID: String, runID: String) async throws {
        _ = try await execute(["stack", "confirm", "--id", stackID, "--run", runID])
    }

    static func discard(stackID: String, runID: String) async throws {
        _ = try await execute(["stack", "discard", "--id", stackID, "--run", runID])
    }

    static func replan(stackID: String, runID: String) async throws {
        _ = try await execute(["stack", "replan", "--id", stackID, "--run", runID])
    }

    static func promote(stackID: String, runID: String) async throws {
        _ = try await execute(["stack", "promote", "--id", stackID, "--run", runID])
    }

    static func approve(stackID: String, runID: String, note: String = "") async throws {
        var args = ["stack", "approve", "--id", stackID, "--run", runID]
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { args += ["--note", trimmed] }
        _ = try await execute(args)
    }

    static func reject(stackID: String, runID: String, note: String = "") async throws {
        var args = ["stack", "reject", "--id", stackID, "--run", runID]
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { args += ["--note", trimmed] }
        _ = try await execute(args)
    }

    static func runState(stackID: String, runID: String, preview: Bool = false) async throws -> String? {
        try await runList(stackID: stackID, max: 10, preview: preview).first { $0.id == runID }?.state
    }

    /// Run IDs are 26-character ULIDs; stack slugs are lowercase, so they cannot match.
    private static func runID(in text: String) -> String? {
        let regex = try! NSRegularExpression(pattern: "\\b[0-9A-HJKMNP-TV-Z]{26}\\b")
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range).flatMap { Range($0.range, in: text).map { String(text[$0]) } }
    }
}
