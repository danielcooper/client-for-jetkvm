#if os(macOS)
import Foundation

/// Runs only the app-owned helper. No debug port, HTTP credential endpoint or shared browser profile.
@MainActor
final class CloudBrowserLogin {
    private var process: Process?

    func cancel() { process?.terminate() }

    func login() async throws -> CloudSession {
        guard process == nil else { throw LoginError.alreadyRunning }
        let preferences = UserDefaults.standard
        let bundledNode = Bundle.main.url(forResource: "node", withExtension: nil, subdirectory: "BrowserHelper/runtime")
        let node = bundledNode?.path ?? preferences.string(forKey: "cloudBrowserNodePath") ?? "/opt/homebrew/bin/node"
        let helperDirectory = preferences.string(forKey: "cloudBrowserHelperDirectory")
        let bundled = Bundle.main.url(forResource: "login", withExtension: "mjs", subdirectory: "BrowserHelper")
        let script = bundled ?? helperDirectory.map { URL(fileURLWithPath: $0).appendingPathComponent("login.mjs") }
        guard let script, FileManager.default.fileExists(atPath: script.path),
              FileManager.default.isExecutableFile(atPath: node) else { throw LoginError.helperMissing }

        let child = Process()
        child.executableURL = URL(fileURLWithPath: node)
        child.arguments = [script.path]
        child.currentDirectoryURL = script.deletingLastPathComponent()
        var environment = ProcessInfo.processInfo.environment
        // Do not inherit Node injection hooks into a credential-bearing helper.
        environment.removeValue(forKey: "NODE_OPTIONS")
        environment.removeValue(forKey: "NODE_PATH")
        child.environment = environment
        let output = Pipe()
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        let input = Pipe()
        child.standardInput = input
        process = child
        defer { process = nil }

        let data: Data = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                child.terminationHandler = { process in
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    guard data.count <= 40_000 else {
                        continuation.resume(throwing: LoginError.incomplete)
                        return
                    }
                    continuation.resume(returning: data)
                }
                do {
                    try child.run()
                    input.fileHandleForWriting.closeFile()
                    if Task.isCancelled { child.terminate() }
                } catch {
                    child.terminationHandler = nil
                    continuation.resume(throwing: LoginError.helperMissing)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
        try Task.checkCancellation()
        struct Result: Decodable { let version: Int; let cookieHeader: String?; let error: String? }
        guard let result = try? JSONDecoder().decode(Result.self, from: data), result.version == 1 else {
            throw LoginError.incomplete
        }
        if let code = result.error { throw LoginError.helper(code) }
        guard let cookieHeader = result.cookieHeader else { throw LoginError.incomplete }
        return try CloudSession(cookieHeader: cookieHeader)
    }

    private enum LoginError: LocalizedError {
        case alreadyRunning, helperMissing, incomplete
        case helper(String)
        var errorDescription: String? {
            switch self {
            case .helper(let code):
                switch code {
                case "browser_license": "CloakBrowser license/session limit reached. Close the previous CloakBrowser session, then retry. A crashed session may take several minutes to release."
                case "dependency_missing": "Browser dependency missing. Run npm ci --prefix BrowserHelper --ignore-scripts in the project directory."
                case "browser_launch_failed": "CloakBrowser could not start. Check its installation and license."
                case "navigation_failed": "Could not open JetKVM Cloud. Check the network and retry."
                default: "Login was cancelled, the browser closed, or the five-minute login deadline expired."
                }
            case .alreadyRunning: "Cloud login is already running."
            case .helperMissing: "Browser login helper is not configured. See docs/CLOUD_DEVELOPMENT.md."
            case .incomplete: "Browser login did not finish. It may have been cancelled, timed out, or the browser could not start."
            }
        }
    }
}
#endif
