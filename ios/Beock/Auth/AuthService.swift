import AuthenticationServices
import BeockKit
import Foundation
import SwiftData
import UIKit

struct AccountUser: Codable, Equatable {
    var id: String
    var email: String?
    var name: String?
    /// Signs in with Apple. Deleting the account then needs Apple to confirm, so the server can
    /// revoke the Sign in with Apple grant.
    var apple: Bool?
    /// When the account was created (epoch ms). Older servers don't send it.
    var createdAt: Double?
}

/// Account session: sign in (Apple or email), sign out, delete, and the MCP connection URL.
/// The session token lives in the Keychain via `AppSettings.sessionToken` and also authorizes sync.
@MainActor
@Observable
final class AuthService {
    private let settings: AppSettings
    private let container: ModelContainer
    private let sync: SyncService
    private let session: URLSession
    private static let userKey = "account.user"
    private static let pendingWipeKey = "account.pendingWipe"
    private static let countingSinceKey = "account.countingSince"

    /// Where adherence and the weekly review start counting: when the account was created, or,
    /// from a server that doesn't say, when this iPhone first signed in. Weeks before it aren't
    /// scored, since nothing could be logged in the app then.
    static var countingSince: Date? {
        UserDefaults.standard.object(forKey: countingSinceKey) as? Date
    }

    private(set) var user: AccountUser?
    private(set) var isWorking = false
    var errorMessage: String?

    /// MCP connector URL for Claude. The server only returns it once, so it's kept in the Keychain.
    private(set) var mcpURL: String? = Keychain.get("mcpURL").map { AppSettings.movedToCurrentServer($0) }
    /// The server has a link this device never saw; only rotating gets a usable one.
    private(set) var mcpLinkExistsElsewhere = false
    private(set) var mcpError: String?
    private(set) var isLoadingMCP = false

    var isSignedIn: Bool { !settings.sessionToken.isEmpty }

    init(settings: AppSettings, container: ModelContainer, sync: SyncService, session: URLSession = .shared) {
        self.settings = settings
        self.container = container
        self.sync = sync
        self.session = session
        if let data = UserDefaults.standard.data(forKey: Self.userKey) {
            user = try? JSONDecoder().decode(AccountUser.self, from: data)
            if let user { Self.recordCountingSince(for: user) }
        }
        // The app quit between sign out and the wipe: finish it before any view reads the store.
        finishSignOut()
    }

    // MARK: Sign in

    func handleApple(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let identityToken = String(data: tokenData, encoding: .utf8)
            else {
                errorMessage = "Apple sign in failed."
                return
            }
            // Apple only sends the name on the first sign in, so pass it along then.
            var body = ["identityToken": identityToken]
            if let components = credential.fullName {
                let name = PersonNameComponentsFormatter.localizedString(from: components, style: .default)
                if !name.isEmpty { body["name"] = name }
            }
            await authenticate("api/auth/apple", body: body)
        case let .failure(error):
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            errorMessage = "Apple sign in failed."
        }
    }

    func login(email: String, password: String) async {
        await authenticate("api/auth/login", body: ["email": email.trimmed, "password": password])
    }

    func register(email: String, password: String, name: String?) async {
        guard password.count >= 8 else {
            errorMessage = "Password needs 8 or more characters."
            return
        }
        var body = ["email": email.trimmed, "password": password]
        if let name = name?.trimmed, !name.isEmpty { body["name"] = name }
        await authenticate("api/auth/register", body: body)
    }

    private func authenticate(_ path: String, body: [String: String]) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            let response: AuthResponse = try await send(path, method: "POST", body: body, authorized: false)
            finishSignOut()
            prepareStoreForAccount()
            store(user: response.user)
            settings.sessionToken = response.token
            await sync.syncNow(context: container.mainContext, settings: settings)
        } catch {
            errorMessage = Self.message(for: error)
        }
    }

    /// Refresh name and email. A 401 means the session was revoked on the server.
    func refreshUser() async {
        guard isSignedIn else { return }
        do {
            let response: MeResponse = try await send("api/auth/me")
            store(user: response.user)
        } catch AuthError.server(401, _) {
            errorMessage = "Session expired. Sign in again."
        } catch {}
    }

    // MARK: Sign out and delete

    /// Push what's left, end the session, and wipe everything local. If something couldn't be pushed,
    /// nothing happens and it is returned, so the user can be asked; `losingChanges` signs out anyway.
    @discardableResult
    func signOut(losingChanges: Bool = false) async -> UnsyncedChanges? {
        // A sync already running would make this one a no-op.
        while sync.isSyncing { try? await Task.sleep(for: .milliseconds(100)) }
        await sync.syncNow(context: container.mainContext, settings: settings)
        if !losingChanges, let unsynced = try? UnsyncedChanges(in: container.mainContext), !unsynced.isEmpty {
            return unsynced
        }
        let _: Empty? = try? await send("api/auth/logout", method: "POST")
        clearLocalAccount()
        return nil
    }

    /// Deletes the account and its server data, then wipes everything local. Apple accounts are
    /// confirmed with Apple first; cancelling that sheet cancels the deletion.
    func deleteAccount() async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            // Users cached before the server sent `apple`: ask the server which kind of account this is.
            if user?.apple == nil {
                let response: MeResponse = try await send("api/auth/me")
                store(user: response.user)
            }
            var body: [String: String]?
            if user?.apple == true {
                guard let code = try await AppleReauthorization().authorizationCode() else { return false }
                body = ["authorizationCode": code]
            }
            let _: Empty = try await send("api/account", method: "DELETE", body: body)
            clearLocalAccount()
            return true
        } catch {
            errorMessage = Self.message(for: error)
            return false
        }
    }

    /// Clears the token and sync cursor. The store itself is wiped by `finishSignOut()` once the
    /// signed-in views are gone, so nothing on screen is holding a deleted row.
    private func clearLocalAccount() {
        LiveActivityController.endAll()
        UserDefaults.standard.set(true, forKey: Self.pendingWipeKey)
        UserDefaults.standard.removeObject(forKey: Self.userKey)
        UserDefaults.standard.removeObject(forKey: Self.countingSinceKey)
        user = nil
        mcpURL = nil
        mcpLinkExistsElsewhere = false
        mcpError = nil
        Keychain.set("", for: "mcpURL")
        errorMessage = nil
        sync.reset()
        settings.sessionToken = ""
    }

    /// Wipes the SwiftData store after sign out or account deletion. Called by LoginView and at launch.
    func finishSignOut() {
        guard !isSignedIn, UserDefaults.standard.bool(forKey: Self.pendingWipeKey) else { return }
        LocalStore.wipe(container.mainContext)
        sync.reset()
        UserDefaults.standard.removeObject(forKey: Self.pendingWipeKey)
    }

    /// Before the first sync of a new session: pull from scratch, and push any rows that predate
    /// accounts (the store is wiped on sign out, so anything here belongs to this user).
    private func prepareStoreForAccount() {
        sync.reset()
        LocalStore.markAllForSync(container.mainContext)
    }

    private func store(user: AccountUser) {
        self.user = user
        if let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: Self.userKey)
        }
        Self.recordCountingSince(for: user)
    }

    /// The server's creation date wins; otherwise the first sign-in here is kept.
    private static func recordCountingSince(for user: AccountUser) {
        let created = user.createdAt.map { Date(timeIntervalSince1970: $0 / 1000) }
        UserDefaults.standard.set(created ?? countingSince ?? .now, forKey: countingSinceKey)
    }

    // MARK: MCP

    func loadMCP() async {
        await mcp("api/mcp-token", method: "GET")
    }

    func rotateMCP() async {
        await mcp("api/mcp-token/rotate", method: "POST")
    }

    private func mcp(_ path: String, method: String) async {
        guard isSignedIn, !isLoadingMCP else { return }
        isLoadingMCP = true
        defer { isLoadingMCP = false }
        do {
            let response: MCPResponse = try await send(path, method: method)
            if let url = response.url, !url.isEmpty {
                mcpURL = url
                mcpLinkExistsElsewhere = false
                Keychain.set(url, for: "mcpURL")
            } else if mcpURL == nil {
                mcpLinkExistsElsewhere = true
            }
            mcpError = nil
        } catch {
            mcpError = Self.message(for: error)
        }
    }

    // MARK: HTTP

    private struct AuthResponse: Decodable { var token: String; var user: AccountUser }
    private struct MeResponse: Decodable { var user: AccountUser }
    private struct MCPResponse: Decodable { var token: String?; var url: String? }
    private struct ErrorResponse: Decodable { var error: String }
    private struct Empty: Decodable {}

    enum AuthError: LocalizedError {
        case server(Int, String?)
        case noServer

        var errorDescription: String? {
            switch self {
            case let .server(_, message): message ?? "Something went wrong."
            case .noServer: "Set a server URL."
            }
        }
    }

    private func send<Response: Decodable>(
        _ path: String,
        method: String = "GET",
        body: [String: String]? = nil,
        authorized: Bool = true
    ) async throws -> Response {
        guard let base = settings.baseURL, let url = URL(string: path, relativeTo: base) else { throw AuthError.noServer }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if authorized { request.setValue("Bearer \(settings.sessionToken)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONEncoder().encode(body) }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw AuthError.server(status, try? JSONDecoder().decode(ErrorResponse.self, from: data).error)
        }
        if Response.self == Empty.self { return Empty() as! Response }
        return try JSONDecoder().decode(Response.self, from: data)
    }

    private static func message(for error: Error) -> String {
        switch error {
        case let AuthError.server(status, message):
            if let message, !message.isEmpty { return message }
            switch status {
            case 401: return "Wrong email or password."
            case 409: return "That email already has an account."
            case 429: return "Too many attempts. Try again in a few minutes."
            default: return "Server error (\(status))."
            }
        case is URLError: return "Can't reach the server."
        default: return error.localizedDescription
        }
    }
}

/// Runs Sign in with Apple outside a SwiftUI button to get a fresh authorization code.
/// Returns nil if the user cancels.
@MainActor
private final class AppleReauthorization: NSObject, ASAuthorizationControllerDelegate,
    ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<String?, Error>?
    /// Held until Apple answers; the controller isn't guaranteed to keep itself alive.
    private var controller: ASAuthorizationController?

    func authorizationCode() async throws -> String? {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let controller = ASAuthorizationController(authorizationRequests: [ASAuthorizationAppleIDProvider().createRequest()])
            controller.delegate = self
            controller.presentationContextProvider = self
            self.controller = controller
            controller.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        let credential = authorization.credential as? ASAuthorizationAppleIDCredential
        let code = credential?.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        if let code {
            finish(.success(code))
        } else {
            finish(.failure(AuthService.AuthError.server(0, "Apple didn't confirm. Try again.")))
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        if (error as? ASAuthorizationError)?.code == .canceled {
            finish(.success(nil))
        } else {
            finish(.failure(AuthService.AuthError.server(0, "Apple didn't confirm. Try again.")))
        }
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }

    private func finish(_ result: Result<String?, Error>) {
        continuation?.resume(with: result)
        continuation = nil
        controller = nil
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
