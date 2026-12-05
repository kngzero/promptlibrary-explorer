import ArtOfficialFormats
import CryptoKit
import Foundation
import Security

// MARK: - Art Official account: read-only Supabase REST client
//
// Talks to the shared Art Official Supabase project behind app.artofficial.world
// (the same project Prompt Library and Stack use). Read-only by design: it signs
// in, reads the user's own profile, folders and generations, signs private
// download URLs and downloads files. It never inserts, updates or deletes rows
// or storage objects.
//
// Every library read pins `user_id`. RLS alone is not enough: admin accounts
// carry read-all policies, so an unfiltered query returns other users' rows.
//
// Every request goes through `PromptHTTPTransport`, so tests use a mock.

enum ArtOfficialConfig {
    static let supabaseURL = URL(string: "https://exafiyjevtpcvsaeexla.supabase.co")!
    /// The public anon key the web app ships. Not a secret: RLS does the gating.
    static let anonKey = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImV4YWZpeWpldnRwY3ZzYWVleGxhIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NjE2MjI4MjAsImV4cCI6MjA3NzE5ODgyMH0.0G-p5duaa2FppBp88yWRUvZJnOnD0g3t5H03ji2wo1c"
    /// Already on Supabase's redirect allow-list (the Android build uses it).
    /// `ASWebAuthenticationSession` catches it directly, so the app doesn't
    /// register the scheme and can't clash with other Art Official apps.
    static let callbackScheme = "artofficial"
    static let callbackURL = "artofficial://auth-callback"
    static let webAppURL = URL(string: "https://app.artofficial.world")!
    static let privacyURL = URL(string: "https://app.artofficial.world/privacy")!
    static let termsURL = URL(string: "https://app.artofficial.world/terms")!
    /// Where a password-reset email's link lands: the web app, which finishes the
    /// reset there (the same redirect the web uses, so it's already allowed).
    static let passwordResetRedirect = "https://app.artofficial.world/auth-callback"
    static let outputsBucket = "generation-outputs"
    /// Downscaled copies of the reference images a generation was made with.
    static let referencesBucket = "generation-references"
}

// MARK: - Models

struct ArtOfficialSession: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userID: String
    var email: String?

    /// Refresh a minute early so a request never goes out with a token that expires in flight.
    func needsRefresh(now: Date = Date()) -> Bool {
        expiresAt.addingTimeInterval(-60) <= now
    }
}

/// The web's plans. Internal ids (profiles.tier) differ from the names people see:
/// free = Spark, pro = Creator, ultra = Visionary, god = Omnipotent. `infinity` is
/// an internal staff tier with no public name; it shows as Omnipotent.
enum ArtOfficialPlan: String, CaseIterable, Sendable {
    case spark = "free"
    case creator = "pro"
    case visionary = "ultra"
    case omnipotent = "god"

    init(tier: String?) {
        switch (tier ?? "").lowercased() {
        case "pro": self = .creator
        case "ultra": self = .visionary
        case "god", "infinity": self = .omnipotent
        default: self = .spark
        }
    }

    var name: String {
        switch self {
        case .spark: return "Spark"
        case .creator: return "Creator"
        case .visionary: return "Visionary"
        case .omnipotent: return "Omnipotent"
        }
    }

    /// "the Creator plan and up", for messages about what a plan unlocks.
    var andUp: String { self == .omnipotent ? "the Omnipotent plan" : "the \(name) plan and up" }
}

struct ArtOfficialProfile: Decodable, Equatable, Sendable {
    let email: String?
    let displayName: String?
    let credits: Double?
    let tier: String?
    let currentPeriodEnd: String?
    /// Set while a plan is gifted (beta testers): the plan drops to Spark at this time.
    var giftExpiresAt: String? = nil

    enum CodingKeys: String, CodingKey {
        case email
        case displayName = "display_name"
        case credits
        case tier
        case currentPeriodEnd = "current_period_end"
        case giftExpiresAt = "gift_expires_at"
    }

    static let columns = "email,display_name,credits,tier,current_period_end,gift_expires_at"

    var plan: ArtOfficialPlan { ArtOfficialPlan(tier: tier) }

    /// The plan's public name (Spark, Creator, Visionary, Omnipotent), never the internal id.
    var tierTitle: String { plan.name }

    /// When a gifted plan ends; nil for paid and Spark accounts.
    var giftExpiryDate: Date? {
        guard plan != .spark else { return nil }
        return giftExpiresAt.flatMap(ArtOfficialDates.parse)
    }

    var isGifted: Bool { giftExpiryDate != nil }

    /// Full credits with grouping, as the web shows them: "12,480".
    var creditsText: String {
        guard let credits else { return "—" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = credits.rounded() == credits ? 0 : 1
        return formatter.string(from: NSNumber(value: credits)) ?? String(Int(credits))
    }

    /// Short credits for tight spots: "12.5K".
    var creditsShortText: String {
        guard let credits else { return "—" }
        guard credits >= 10_000 else { return creditsText }
        let thousands = credits / 1000
        return (thousands >= 100 ? String(format: "%.0f", thousands) : String(format: "%.1f", thousands)) + "K"
    }

    /// Renewal date of a paid plan (none while gifted: the gift ends instead).
    var renewalDate: Date? {
        guard !isGifted else { return nil }
        return currentPeriodEnd.flatMap(ArtOfficialDates.parse)
    }

    /// The web app's rule for .plib downloads: Creator and up, and Visionary and up for blind generations.
    func canDownloadPlib(blind: Bool) -> Bool {
        let allowed = blind ? ["ultra", "god", "infinity"] : ["pro", "ultra", "god", "infinity"]
        return allowed.contains(tier ?? "")
    }
}

struct ArtOfficialFolder: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
}

struct ArtOfficialGeneration: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let prompt: String?
    let name: String?
    let isBlind: Bool?
    let modelTier: String?
    let resolution: String?
    let aspectRatio: String?
    let outputPaths: [String]?
    let referencePaths: [String]?
    let folderID: String?
    let isFavorite: Bool?
    let isHidden: Bool?
    let createdAt: String
    let mediaType: String?
    var presetID: String? = nil
    var numberOfImages: Int? = nil
    /// Credits the run cost, as charged.
    var actualCost: Double? = nil
    /// Video and audio length in seconds.
    var durationSeconds: Double? = nil
    /// Video: whether sound was generated.
    var generateAudio: Bool? = nil
    /// Video: a draft (a quick low-cost pass that can be made final).
    var videoDraft: Bool? = nil
    /// Read in a second, optional request (`ArtOfficialAPI.generationExtras`) so the
    /// main listing still works if either column is missing on the server.
    /// Audio: 'text', 'reference' or 'separate'.
    var audioTask: String? = nil
    /// Video: the draft this final was made from.
    var draftOf: String? = nil

    enum CodingKeys: String, CodingKey {
        case id, prompt, name, resolution
        case isBlind = "is_blind"
        case modelTier = "model_tier"
        case aspectRatio = "aspect_ratio"
        case outputPaths = "output_paths"
        case referencePaths = "reference_paths"
        case folderID = "folder_id"
        case isFavorite = "is_favorite"
        case isHidden = "is_hidden"
        case createdAt = "created_at"
        case mediaType = "media_type"
        case presetID = "preset_id"
        case numberOfImages = "number_of_images"
        case actualCost = "actual_cost"
        case durationSeconds = "duration_seconds"
        case generateAudio = "generate_audio"
        case videoDraft = "video_draft"
        case audioTask = "audio_task"
        case draftOf = "draft_of"
    }

    /// The columns the web's own library reads (generationHistory.ts COLUMNS), minus
    /// the blind and studio prompt columns Explorer never shows.
    static let columns = "id,prompt,name,is_blind,preset_id,model_tier,number_of_images,resolution,aspect_ratio,actual_cost,output_paths,reference_paths,folder_id,is_favorite,is_hidden,created_at,media_type,duration_seconds,generate_audio,video_draft"

    var isVideo: Bool { mediaType == "video" }
    var isAudio: Bool { mediaType == "audio" }
    var kind: ArtOfficialModels.Kind { isVideo ? .video : isAudio ? .audio : .image }

    /// The model as the web names it ("Seedance 2.5"), or nil when the row has none.
    var modelName: String? {
        ArtOfficialModels.displayName(for: modelTier ?? (isAudio ? "seed_audio_1_5" : isVideo ? "seedance_2_0" : nil))
    }

    var modelProvider: ArtOfficialModels.Provider? {
        ArtOfficialModels.liveModel(for: modelTier ?? (isAudio ? "seed_audio_1_5" : isVideo ? "seedance_2_0" : nil))?.provider
    }

    /// The model id the web writes into a .plib's `generationInfo.model` (the provider
    /// model id for images, the tier for video and audio).
    var plibModelID: String {
        let tier = modelTier ?? (isAudio ? "seed_audio_1_5" : isVideo ? "seedance_2_0" : "standard")
        guard kind == .image else { return ArtOfficialModels.normalizedTier(for: tier) ?? tier }
        return ArtOfficialModels.liveModel(for: tier)?.providerModelID ?? tier
    }

    /// Audio task as the web's menu names it.
    var audioTaskName: String? {
        switch audioTask {
        case "text": return "Text to audio"
        case "reference": return "Voice reference"
        case "separate": return "Split tracks"
        default: return nil
        }
    }

    /// "0:08", "1:32".
    var durationText: String? {
        guard let seconds = durationSeconds, seconds > 0 else { return nil }
        let total = Int(seconds.rounded())
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }

    var date: Date? { ArtOfficialDates.parse(createdAt) }

    /// The prompt as it may be shown or embedded. Blind generations keep their
    /// prompt hidden, matching the web app, so this is nil for them.
    var visiblePrompt: String? {
        guard isBlind != true else { return nil }
        let trimmed = (prompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Short label for tiles and file names.
    var title: String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        if isBlind == true { return "Blind Prompt" }
        if let prompt = visiblePrompt { return String(prompt.prefix(60)) }
        return isVideo ? "Video" : isAudio ? "Audio" : "Generation"
    }
}

/// Which media the Online Library lists. Mirrors the web's All / Images / Videos / Audio switch.
enum OnlineLibraryMedia: String, CaseIterable, Hashable, Sendable {
    case all, image, video, audio

    var title: String {
        switch self {
        case .all: return "All"
        case .image: return "Images"
        case .video: return "Videos"
        case .audio: return "Audio"
        }
    }
}

enum ArtOfficialDates {
    /// Postgres timestamps carry up to six fractional digits, which
    /// `ISO8601DateFormatter` won't parse, so the fraction is cut to milliseconds first.
    static func parse(_ string: String) -> Date? {
        var text = string.replacingOccurrences(of: " ", with: "T")
        if let dot = text.firstIndex(of: ".") {
            let digitsEnd = text[text.index(after: dot)...].firstIndex { !$0.isNumber } ?? text.endIndex
            let digits = text[text.index(after: dot)..<digitsEnd]
            text.replaceSubrange(text.index(after: dot)..<digitsEnd, with: String((digits + "000").prefix(3)))
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = text.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

/// Which part of the online library to list. Mirrors the web app's Media filters.
enum OnlineLibraryFilter: Hashable, Sendable {
    case all
    case favorites
    case unsorted
    /// Generations hidden on the web. Every other source leaves them out.
    case hidden
    case folder(String)
}

enum ArtOfficialError: LocalizedError, Equatable {
    case notSignedIn
    case sessionExpired
    case http(status: Int, message: String)
    case unreachable(String)
    case badResponse(String)
    case invalidCallback(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Sign in to your Art Official account first."
        case .sessionExpired:
            return "Your Art Official session expired. Sign in again."
        case let .http(status, message):
            return message.isEmpty ? "Art Official answered with HTTP \(status)." : message
        case let .unreachable(detail):
            return "Couldn't reach Art Official (\(detail))."
        case let .badResponse(detail):
            return "Unexpected response from Art Official: \(detail)"
        case let .invalidCallback(detail):
            return "Sign-in didn't complete: \(detail)"
        case .cancelled:
            return "Cancelled."
        }
    }
}

// MARK: - PKCE

struct ArtOfficialPKCE: Equatable, Sendable {
    let verifier: String
    let challenge: String

    static func make() -> ArtOfficialPKCE {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return ArtOfficialPKCE(verifier: base64URL(Data(bytes)))
    }

    init(verifier: String) {
        self.verifier = verifier
        challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The `code` from `artofficial://auth-callback?code=…`, or the provider's error.
    static func code(fromCallback url: URL) throws -> String {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        // Supabase puts errors in the query, or in the fragment for implicit-style redirects.
        var items = components?.queryItems ?? []
        if let fragment = components?.fragment, let parsed = URLComponents(string: "?" + fragment)?.queryItems {
            items += parsed
        }
        if let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty { return code }
        let detail = items.first { $0.name == "error_description" }?.value
            ?? items.first { $0.name == "error" }?.value
            ?? "no authorization code was returned"
        throw ArtOfficialError.invalidCallback(detail)
    }
}

// MARK: - Client

struct ArtOfficialAPI: Sendable {
    var baseURL: URL = ArtOfficialConfig.supabaseURL
    var anonKey: String = ArtOfficialConfig.anonKey
    var transport: PromptHTTPTransport = URLSessionPromptTransport()

    // MARK: Auth

    func signIn(email: String, password: String) async throws -> ArtOfficialSession {
        try await token(grantType: "password", body: ["email": email, "password": password])
    }

    func refresh(_ session: ArtOfficialSession) async throws -> ArtOfficialSession {
        try await token(grantType: "refresh_token", body: ["refresh_token": session.refreshToken])
    }

    func exchange(code: String, verifier: String) async throws -> ArtOfficialSession {
        try await token(grantType: "pkce", body: ["auth_code": code, "code_verifier": verifier])
    }

    /// Asks Supabase to email a password-reset link (an auth request, not a data write).
    /// Supabase answers the same whether or not the address has an account.
    func requestPasswordReset(email: String) async throws {
        var request = try request("POST", "/auth/v1/recover", query: [URLQueryItem(name: "redirect_to", value: ArtOfficialConfig.passwordResetRedirect)], bearer: anonKey, timeout: 30)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["email": email])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try await send(request)
    }

    /// Revokes this device's refresh token. An auth action, not a data write; failures are ignored.
    func signOut(_ session: ArtOfficialSession) async {
        guard var request = try? request("POST", "/auth/v1/logout", query: [URLQueryItem(name: "scope", value: "local")], bearer: session.accessToken, timeout: 15) else { return }
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        _ = try? await transport.send(request)
    }

    /// Browser sign-in URL for an OAuth provider (Google), PKCE flow.
    func authorizeURL(provider: String, pkce: ArtOfficialPKCE) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent("auth/v1/authorize"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "provider", value: provider),
            URLQueryItem(name: "redirect_to", value: ArtOfficialConfig.callbackURL),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "s256"),
        ]
        return components.url!
    }

    private func token(grantType: String, body: [String: String]) async throws -> ArtOfficialSession {
        var request = try request("POST", "/auth/v1/token", query: [URLQueryItem(name: "grant_type", value: grantType)], bearer: anonKey, timeout: 30)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let data = try await send(request)
        return try Self.decodeSession(data)
    }

    static func decodeSession(_ data: Data, now: Date = Date()) throws -> ArtOfficialSession {
        struct TokenResponse: Decodable {
            struct User: Decodable { let id: String; let email: String? }
            let access_token: String
            let refresh_token: String
            let expires_in: Double?
            let expires_at: Double?
            let user: User
        }
        guard let response = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw ArtOfficialError.badResponse("sign-in response couldn't be read")
        }
        let expiresAt = response.expires_at.map { Date(timeIntervalSince1970: $0) }
            ?? now.addingTimeInterval(response.expires_in ?? 3600)
        return ArtOfficialSession(
            accessToken: response.access_token,
            refreshToken: response.refresh_token,
            expiresAt: expiresAt,
            userID: response.user.id,
            email: response.user.email
        )
    }

    // MARK: Reads (always pinned to the session's user)

    func profile(_ session: ArtOfficialSession) async throws -> ArtOfficialProfile {
        let rows: [ArtOfficialProfile] = try await get("/rest/v1/profiles", query: [
            URLQueryItem(name: "select", value: ArtOfficialProfile.columns),
            URLQueryItem(name: "id", value: "eq.\(session.userID)"),
        ], session: session)
        guard let profile = rows.first else { throw ArtOfficialError.badResponse("no profile for this account") }
        return profile
    }

    func folders(_ session: ArtOfficialSession) async throws -> [ArtOfficialFolder] {
        try await get("/rest/v1/folders", query: [
            URLQueryItem(name: "select", value: "id,name"),
            URLQueryItem(name: "user_id", value: "eq.\(session.userID)"),
            URLQueryItem(name: "order", value: "name.asc"),
        ], session: session)
    }

    /// Newest-first page of the user's finished generations (rows with outputs).
    func generations(_ session: ArtOfficialSession, filter: OnlineLibraryFilter, includeHidden: Bool, media: OnlineLibraryMedia = .all, search: String = "", offset: Int, limit: Int) async throws -> [ArtOfficialGeneration] {
        let rows: [ArtOfficialGeneration] = try await get("/rest/v1/generations", query: Self.generationsQuery(userID: session.userID, filter: filter, includeHidden: includeHidden, media: media, search: search, offset: offset, limit: limit), session: session)
        return await withExtras(rows, session: session)
    }

    /// How many generations match, from PostgREST's `Content-Range` total
    /// (`Prefer: count=exact`, one row fetched). Nil when the server sends none.
    func generationCount(_ session: ArtOfficialSession, filter: OnlineLibraryFilter, includeHidden: Bool, media: OnlineLibraryMedia = .all, search: String = "") async throws -> Int? {
        var query = Self.generationsQuery(userID: session.userID, filter: filter, includeHidden: includeHidden, media: media, search: search, offset: 0, limit: 1)
        if let select = query.firstIndex(where: { $0.name == "select" }) { query[select] = URLQueryItem(name: "select", value: "id") }
        var request = try request("GET", "/rest/v1/generations", query: query, bearer: session.accessToken, timeout: 30)
        request.setValue("count=exact", forHTTPHeaderField: "Prefer")
        let (_, response) = try await sendReturningResponse(request)
        return Self.total(fromContentRange: response.value(forHTTPHeaderField: "Content-Range"))
    }

    /// "0-0/1284" → 1284, "*/0" → 0; nil for "0-0/*" or no header.
    static func total(fromContentRange header: String?) -> Int? {
        guard let header, let slash = header.lastIndex(of: "/") else { return nil }
        return Int(header[header.index(after: slash)...].trimmingCharacters(in: .whitespaces))
    }

    /// Fills `audioTask` (audio rows) and `draftOf` (video rows) from separate reads,
    /// the way the web reads audio_task: if a column is missing on the server, that
    /// read fails alone and the listing still comes back.
    func withExtras(_ rows: [ArtOfficialGeneration], session: ArtOfficialSession) async -> [ArtOfficialGeneration] {
        var rows = rows
        let audioIDs = rows.filter(\.isAudio).map(\.id)
        let videoIDs = rows.filter(\.isVideo).map(\.id)
        struct Extra: Decodable, Sendable { let id: String; let audio_task: String?; let draft_of: String? }
        @Sendable func read(_ column: String, _ ids: [String]) async -> [String: Extra] {
            guard !ids.isEmpty else { return [:] }
            let extras: [Extra]? = try? await get("/rest/v1/generations", query: [
                URLQueryItem(name: "select", value: "id,\(column)"),
                URLQueryItem(name: "user_id", value: "eq.\(session.userID)"),
                URLQueryItem(name: "id", value: "in.(\(ids.joined(separator: ",")))"),
            ], session: session)
            return Dictionary((extras ?? []).map { ($0.id, $0) }) { first, _ in first }
        }
        async let tasks = read("audio_task", audioIDs)
        async let drafts = read("draft_of", videoIDs)
        let (taskMap, draftMap) = await (tasks, drafts)
        for index in rows.indices {
            if let extra = taskMap[rows[index].id] { rows[index].audioTask = extra.audio_task }
            if let extra = draftMap[rows[index].id] { rows[index].draftOf = extra.draft_of }
        }
        return rows
    }

    static func generationsQuery(userID: String, filter: OnlineLibraryFilter, includeHidden: Bool, media: OnlineLibraryMedia = .all, search: String = "", offset: Int, limit: Int) -> [URLQueryItem] {
        var query = [
            URLQueryItem(name: "select", value: ArtOfficialGeneration.columns),
            URLQueryItem(name: "user_id", value: "eq.\(userID)"),
            URLQueryItem(name: "output_paths", value: "not.is.null"),
            // id breaks created_at ties so paging never skips or repeats a row.
            URLQueryItem(name: "order", value: "created_at.desc,id.asc"),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "offset", value: String(offset)),
        ]
        if filter == .hidden {
            query.append(URLQueryItem(name: "is_hidden", value: "is.true"))
        } else if !includeHidden {
            query.append(URLQueryItem(name: "is_hidden", value: "not.is.true"))
        }
        switch filter {
        case .all, .hidden: break
        case .favorites: query.append(URLQueryItem(name: "is_favorite", value: "is.true"))
        case .unsorted: query.append(URLQueryItem(name: "folder_id", value: "is.null"))
        case let .folder(id): query.append(URLQueryItem(name: "folder_id", value: "eq.\(id)"))
        }
        if media != .all {
            query.append(URLQueryItem(name: "media_type", value: "eq.\(media.rawValue)"))
        }
        // The web searches the prompt column the same way (ilike, both ends open).
        // PostgREST reads * as the wildcard; the user's own * and % are dropped.
        let words = search.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "%", with: "")
        if !words.isEmpty {
            query.append(URLQueryItem(name: "prompt", value: "ilike.*\(words)*"))
        }
        return query
    }

    /// Short-lived download URLs for private objects. Paths that can't be signed
    /// (e.g. an older generation with no `_thumb.webp`) are simply absent.
    func signedURLs(_ session: ArtOfficialSession, paths: [String], bucket: String = ArtOfficialConfig.outputsBucket, expiresIn: Int = 3600) async throws -> [String: URL] {
        guard !paths.isEmpty else { return [:] }
        var request = try request("POST", "/storage/v1/object/sign/\(bucket)", bearer: session.accessToken, timeout: 30)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["expiresIn": expiresIn, "paths": paths])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try Self.decodeSignedURLs(try await send(request), baseURL: baseURL)
    }

    static func decodeSignedURLs(_ data: Data, baseURL: URL) throws -> [String: URL] {
        guard let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw ArtOfficialError.badResponse("signed URL list couldn't be read")
        }
        var result: [String: URL] = [:]
        for item in items {
            guard let path = item["path"] as? String,
                  let signed = (item["signedURL"] as? String) ?? (item["signedUrl"] as? String)
            else { continue }
            let absolute = signed.hasPrefix("http") ? signed : baseURL.absoluteString + "/storage/v1" + (signed.hasPrefix("/") ? signed : "/" + signed)
            if let url = URL(string: absolute) { result[path] = url }
        }
        return result
    }

    func download(_ url: URL, timeout: TimeInterval = 300) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        return try await send(request)
    }

    /// Grid thumbnail the generation worker stores beside each output.
    static func thumbnailPath(for path: String) -> String {
        (path as NSString).deletingPathExtension + "_thumb.webp"
    }

    // MARK: Plumbing

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem], session: ArtOfficialSession) async throws -> T {
        let request = try request("GET", path, query: query, bearer: session.accessToken, timeout: 30)
        let data = try await send(request)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ArtOfficialError.badResponse("\(path) couldn't be read")
        }
    }

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = [], bearer: String, timeout: TimeInterval) throws -> URLRequest {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw ArtOfficialError.badResponse("bad request path \(path)") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        try await sendReturningResponse(request).0
    }

    private func sendReturningResponse(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch is CancellationError {
            throw ArtOfficialError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw ArtOfficialError.cancelled
        } catch let error as ArtOfficialError {
            throw error
        } catch {
            throw ArtOfficialError.unreachable(error.localizedDescription)
        }
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401 { throw ArtOfficialError.sessionExpired }
            throw ArtOfficialError.http(status: response.statusCode, message: Self.errorMessage(from: data))
        }
        return (data, response)
    }

    /// GoTrue (`msg`, `error_description`) and PostgREST (`message`) error bodies.
    static func errorMessage(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["msg", "error_description", "message"] {
                if let message = object[key] as? String, !message.isEmpty { return String(message.prefix(300)) }
            }
        }
        return GeneratorHTTP.errorMessage(from: data)
    }
}

// MARK: - Session storage

protocol ArtOfficialSessionStore: Sendable {
    func load() -> ArtOfficialSession?
    func save(_ session: ArtOfficialSession)
    func delete()
}

/// The session lives in the login Keychain only — never in UserDefaults.
struct ArtOfficialKeychainStore: ArtOfficialSessionStore {
    var service = AppIdentity.keychainService
    var account = "session"

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func load() -> ArtOfficialSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(ArtOfficialSession.self, from: data)
    }

    func save(_ session: ArtOfficialSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        if SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary) == errSecItemNotFound {
            SecItemAdd(baseQuery.merging(attributes) { $1 } as CFDictionary, nil)
        }
    }

    func delete() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
