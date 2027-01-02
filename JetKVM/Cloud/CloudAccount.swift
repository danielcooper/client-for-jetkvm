import Foundation
import Observation

@Observable
@MainActor
final class CloudAccount {
    var devices: [CloudDevice] = []
    var email: String?
    var isBusy = false
    var isLoggingIn = false
    var hasSession = false
    var errorMessage: String?
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private var didRestore = false
    #if os(macOS)
    private let browserLogin = CloudBrowserLogin()
    #endif

    func restore() {
        guard !isBusy, !didRestore else { return }
        didRestore = true
        refresh()
    }

    func refresh() {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        let current = generation
        task = Task {
            defer { if current == generation { isBusy = false } }
            do {
                guard let session = try CloudSessionStore.load() else { return }
                hasSession = true
                try await load(session, generation: current)
            } catch {
                guard current == generation, !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                if case CloudError.expiredSession = error {
                    devices = []
                    email = nil
                    hasSession = false
                    try? CloudSessionStore.remove()
                }
            }
        }
    }

    func login() {
        guard !isBusy else { return }
        #if os(macOS)
        isBusy = true
        isLoggingIn = true
        errorMessage = nil
        let current = generation
        task = Task {
            defer {
                if current == generation { isBusy = false; isLoggingIn = false }
            }
            do {
                let session = try await browserLogin.login()
                // Verify again in the native networking stack before accepting credentials.
                try await load(session, generation: current)
                try Task.checkCancellation()
                guard current == generation else { return }
                try CloudSessionStore.save(session)
                hasSession = true
            } catch {
                guard current == generation, !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
        #else
        errorMessage = "Browser-assisted cloud login currently requires macOS."
        #endif
    }

    func cancelLogin() {
        generation = UUID()
        task?.cancel()
        #if os(macOS)
        browserLogin.cancel()
        #endif
        isBusy = false
        isLoggingIn = false
    }

    func forgetSession() {
        cancelLogin()
        do {
            try CloudSessionStore.remove()
            hasSession = false
            email = nil
            devices = []
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func invalidateSession() {
        cancelLogin()
        devices = []
        email = nil
        hasSession = false
        errorMessage = CloudError.expiredSession.localizedDescription
        // Preserve visibility of a Keychain failure rather than silently claiming removal.
        do { try CloudSessionStore.remove() }
        catch { errorMessage = error.localizedDescription }
    }

    private func load(_ session: CloudSession, generation current: UUID) async throws {
        let api = CloudAPI()
        let user = try await api.user(session: session)
        let list = try await api.devices(session: session)
        try Task.checkCancellation()
        guard current == generation else { throw CancellationError() }
        email = user.email
        devices = list
    }
}
