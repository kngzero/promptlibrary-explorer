import AppKit
import AuthenticationServices
import Foundation

/// The signed-in Art Official account (Settings ▸ Art Official).
///
/// The session is restored from the Keychain at launch without touching the
/// network; the first request refreshes it if it has expired. Network calls
/// happen only when the user opens the account page or the Online Library, or
/// runs an action — never in the background.
@MainActor @Observable
final class ArtOfficialAccount {
    static let shared = ArtOfficialAccount()

    private(set) var session: ArtOfficialSession?
    private(set) var profile: ArtOfficialProfile?
    private(set) var profileRefreshedAt: Date?
    private(set) var isWorking = false
    var lastError: String?
    /// A non-error note for the sign-in form (e.g. "check your email").
    var lastNotice: String?

    var isSignedIn: Bool { session != nil }

    var displayEmail: String? { profile?.email ?? session?.email }

    @ObservationIgnored let api: ArtOfficialAPI
    @ObservationIgnored private let store: ArtOfficialSessionStore
    @ObservationIgnored private var refreshTask: Task<ArtOfficialSession, Error>?
    @ObservationIgnored private var webAuthSession: ASWebAuthenticationSession?
    @ObservationIgnored private let presentationAnchor = WebAuthPresentationAnchor()

    init(api: ArtOfficialAPI = ArtOfficialAPI(), store: ArtOfficialSessionStore = ArtOfficialKeychainStore()) {
        self.api = api
        self.store = store
        session = store.load()
    }

    // MARK: Sign in / out

    func signIn(email: String, password: String) async {
        await perform {
            let session = try await self.api.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            self.adopt(session)
            try await self.loadProfile()
        }
    }

    /// Google sign-in in a browser sheet (PKCE). The callback is caught by the
    /// auth session itself, so `artofficial://` never has to be registered.
    func signInWithGoogle() async {
        await perform {
            let pkce = ArtOfficialPKCE.make()
            let callback = try await self.runWebAuthentication(url: self.api.authorizeURL(provider: "google", pkce: pkce))
            let code = try ArtOfficialPKCE.code(fromCallback: callback)
            let session = try await self.api.exchange(code: code, verifier: pkce.verifier)
            self.adopt(session)
            try await self.loadProfile()
        }
    }

    func requestPasswordReset(email: String) async {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        await perform {
            try await self.api.requestPasswordReset(email: address)
            self.lastNotice = "If an account exists for \(address), a reset link is on its way. Open it, set a new password on app.artofficial.world, then log in here."
        }
    }

    func signOut() async {
        let current = session
        clearLocalSession()
        if let current { await api.signOut(current) }
    }

    func refreshProfile() async {
        guard isSignedIn else { return }
        await perform { try await self.loadProfile() }
    }

    // MARK: Authenticated requests

    /// A session with a live access token, refreshed first when it's about to expire.
    /// Concurrent callers share one refresh, since a refresh token is single-use.
    func validSession() async throws -> ArtOfficialSession {
        guard let session else { throw ArtOfficialError.notSignedIn }
        guard session.needsRefresh() else { return session }
        return try await refreshSession(session)
    }

    /// Runs `body` with a valid session, retrying once after a refresh if the server rejects the token.
    func withSession<T: Sendable>(_ body: (ArtOfficialSession) async throws -> T) async throws -> T {
        let session = try await validSession()
        do {
            return try await body(session)
        } catch ArtOfficialError.sessionExpired {
            return try await body(try await refreshSession(session))
        }
    }

    private func refreshSession(_ stale: ArtOfficialSession) async throws -> ArtOfficialSession {
        if let refreshTask { return try await refreshTask.value }
        let api = api
        let task = Task { try await api.refresh(stale) }
        refreshTask = task
        defer { refreshTask = nil }
        do {
            let fresh = try await task.value
            adopt(fresh)
            return fresh
        } catch let error as ArtOfficialError {
            // A rejected refresh token means the session is gone; keep the app usable signed out.
            if case .http(let status, _) = error, (400..<500).contains(status) {
                clearLocalSession()
                throw ArtOfficialError.sessionExpired
            }
            if error == .sessionExpired { clearLocalSession() }
            throw error
        }
    }

    // MARK: Private

    private func loadProfile() async throws {
        profile = try await withSession { try await self.api.profile($0) }
        profileRefreshedAt = Date()
    }

    private func adopt(_ session: ArtOfficialSession) {
        self.session = session
        store.save(session)
    }

    private func clearLocalSession() {
        session = nil
        profile = nil
        profileRefreshedAt = nil
        store.delete()
    }

    private func perform(_ work: @escaping () async throws -> Void) async {
        isWorking = true
        lastError = nil
        lastNotice = nil
        defer { isWorking = false }
        do {
            try await work()
        } catch ArtOfficialError.cancelled {
            // The user closed the sign-in sheet.
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func runWebAuthentication(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let authSession = ASWebAuthenticationSession(url: url, callbackURLScheme: ArtOfficialConfig.callbackScheme) { [weak self] callback, error in
                Task { @MainActor in self?.webAuthSession = nil }
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
                    continuation.resume(throwing: ArtOfficialError.cancelled)
                } else {
                    continuation.resume(throwing: ArtOfficialError.invalidCallback(error?.localizedDescription ?? "the browser closed without signing in"))
                }
            }
            authSession.presentationContextProvider = presentationAnchor
            webAuthSession = authSession
            if !authSession.start() {
                webAuthSession = nil
                continuation.resume(throwing: ArtOfficialError.invalidCallback("the sign-in window couldn't open"))
            }
        }
    }
}

private final class WebAuthPresentationAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible } ?? NSWindow()
        }
    }
}
