import ArtOfficialFormats
import XCTest
@testable import PromptLibraryExplorer

// Art Official account + Online Library: request shapes (mocked transport — no
// network), the read-only guarantee, session refresh, PKCE, blind-prompt
// privacy, and saving downloads into a folder without overwriting.

private final class MockTransport: PromptHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    let handler: @Sendable (URLRequest) throws -> (Int, Data)

    init(handler: @escaping @Sendable (URLRequest) throws -> (Int, Data)) { self.handler = handler }

    var requests: [URLRequest] { lock.withLock { _requests } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { _requests.append(request) }
        let (status, data) = try handler(request)
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private final class MemorySessionStore: ArtOfficialSessionStore, @unchecked Sendable {
    var stored: ArtOfficialSession?
    init(_ session: ArtOfficialSession? = nil) { stored = session }
    func load() -> ArtOfficialSession? { stored }
    func save(_ session: ArtOfficialSession) { stored = session }
    func delete() { stored = nil }
}

private let tokenJSON = Data("""
{"access_token":"new-access","token_type":"bearer","expires_in":3600,"expires_at":2000000000,"refresh_token":"new-refresh","user":{"id":"user-1","email":"me@example.com"}}
""".utf8)

private func session(expiresAt: Date = Date().addingTimeInterval(3600)) -> ArtOfficialSession {
    ArtOfficialSession(accessToken: "access", refreshToken: "refresh", expiresAt: expiresAt, userID: "user-1", email: "me@example.com")
}

private func generation(
    id: String = "gen-1", prompt: String? = "a red fox in snow", name: String? = nil, isBlind: Bool = false,
    paths: [String] = ["user-1/gen-1/1.png"], folderID: String? = nil, references: [String]? = nil,
    presetID: String? = nil, modelTier: String = "pro"
) -> ArtOfficialGeneration {
    let object: [String: Any?] = [
        "id": id, "prompt": prompt, "name": name, "is_blind": isBlind, "model_tier": modelTier, "preset_id": presetID,
        "resolution": "2K", "aspect_ratio": "1:1", "output_paths": paths, "reference_paths": references, "folder_id": folderID,
        "is_favorite": false, "is_hidden": false, "created_at": "2026-07-02T01:46:09.784539+00:00", "media_type": "image",
    ]
    let data = try! JSONSerialization.data(withJSONObject: object.mapValues { $0 ?? NSNull() })
    return try! JSONDecoder().decode(ArtOfficialGeneration.self, from: data)
}

final class ArtOfficialAPITests: XCTestCase {
    func testPasswordSignInRequestAndSessionDecoding() async throws {
        let transport = MockTransport { _ in (200, tokenJSON) }
        let api = ArtOfficialAPI(transport: transport)

        let session = try await api.signIn(email: "me@example.com", password: "pw")

        XCTAssertEqual(session.accessToken, "new-access")
        XCTAssertEqual(session.refreshToken, "new-refresh")
        XCTAssertEqual(session.userID, "user-1")
        XCTAssertEqual(session.expiresAt, Date(timeIntervalSince1970: 2_000_000_000))
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/auth/v1/token")
        XCTAssertEqual(request.url?.query, "grant_type=password")
        XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), ArtOfficialConfig.anonKey)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: String])
        XCTAssertEqual(body, ["email": "me@example.com", "password": "pw"])
    }

    func testSignInErrorUsesGoTrueMessage() async {
        let transport = MockTransport { _ in (400, Data(#"{"code":400,"error_code":"invalid_credentials","msg":"Invalid login credentials"}"#.utf8)) }
        do {
            _ = try await ArtOfficialAPI(transport: transport).signIn(email: "a@b.c", password: "x")
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual((error as? LocalizedError)?.errorDescription, "Invalid login credentials")
        }
    }

    func testGenerationsQueryAlwaysPinsTheUser() {
        func items(_ filter: OnlineLibraryFilter, hidden: Bool) -> [String: String] {
            Dictionary(uniqueKeysWithValues: ArtOfficialAPI.generationsQuery(userID: "user-1", filter: filter, includeHidden: hidden, offset: 60, limit: 60).map { ($0.name, $0.value ?? "") })
        }
        let all = items(.all, hidden: false)
        XCTAssertEqual(all["user_id"], "eq.user-1")
        XCTAssertEqual(all["output_paths"], "not.is.null")
        XCTAssertEqual(all["is_hidden"], "not.is.true")
        XCTAssertEqual(all["order"], "created_at.desc,id.asc")
        XCTAssertEqual(all["offset"], "60")
        XCTAssertNil(all["folder_id"])

        XCTAssertNil(items(.all, hidden: true)["is_hidden"])
        XCTAssertEqual(items(.favorites, hidden: false)["is_favorite"], "is.true")
        XCTAssertEqual(items(.unsorted, hidden: false)["folder_id"], "is.null")
        XCTAssertEqual(items(.folder("f-9"), hidden: true)["folder_id"], "eq.f-9")
        XCTAssertEqual(items(.folder("f-9"), hidden: true)["user_id"], "eq.user-1")
        XCTAssertEqual(items(.hidden, hidden: false)["is_hidden"], "is.true")
        XCTAssertNil(items(.hidden, hidden: false)["folder_id"])
    }

    /// The integration is read-only: only GETs against tables, and POSTs only to
    /// auth and URL signing — never PATCH, PUT or DELETE, and never a table write.
    func testLibraryReadsNeverWrite() async throws {
        let transport = MockTransport { request in
            switch request.url?.path ?? "" {
            case "/rest/v1/profiles": return (200, Data(#"[{"email":"me@example.com","credits":42,"tier":"pro"}]"#.utf8))
            case "/rest/v1/folders": return (200, Data(#"[{"id":"f1","name":"Portraits"}]"#.utf8))
            case "/rest/v1/generations": return (200, Data("[]".utf8))
            default: return (200, Data(#"[{"path":"user-1/gen-1/1.png","signedURL":"/object/sign/generation-outputs/user-1/gen-1/1.png?token=t","error":null}]"#.utf8))
            }
        }
        let api = ArtOfficialAPI(transport: transport)
        let s = session()

        let profile = try await api.profile(s)
        _ = try await api.folders(s)
        _ = try await api.generations(s, filter: .all, includeHidden: false, offset: 0, limit: 60)
        _ = try await api.signedURLs(s, paths: ["user-1/gen-1/1.png"])

        XCTAssertEqual(profile.creditsText, "42")
        XCTAssertEqual(profile.tierTitle, "Creator")
        for request in transport.requests {
            let path = request.url?.path ?? ""
            switch request.httpMethod {
            case "GET": XCTAssertTrue(path.hasPrefix("/rest/v1/"), path)
            case "POST": XCTAssertTrue(path.hasPrefix("/storage/v1/object/sign/"), path)
            default: XCTFail("unexpected \(request.httpMethod ?? "") \(path)")
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer access")
        }
        let profileQuery = try XCTUnwrap(transport.requests.first?.url?.query)
        XCTAssertTrue(profileQuery.contains("id=eq.user-1"), profileQuery)
    }

    func testSignedURLsBecomeAbsoluteAndSkipFailures() throws {
        let data = Data("""
        [{"path":"a.png","signedURL":"/object/sign/generation-outputs/a.png?token=1","error":null},
         {"path":"b_thumb.webp","signedURL":null,"error":"Either the object does not exist"}]
        """.utf8)
        let urls = try ArtOfficialAPI.decodeSignedURLs(data, baseURL: ArtOfficialConfig.supabaseURL)
        XCTAssertEqual(urls["a.png"]?.absoluteString, "https://exafiyjevtpcvsaeexla.supabase.co/storage/v1/object/sign/generation-outputs/a.png?token=1")
        XCTAssertNil(urls["b_thumb.webp"])
    }

    func testPasswordResetRequest() async throws {
        let transport = MockTransport { _ in (200, Data("{}".utf8)) }
        try await ArtOfficialAPI(transport: transport).requestPasswordReset(email: "me@example.com")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/auth/v1/recover")
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first { $0.name == "redirect_to" }?.value, "https://app.artofficial.world/auth-callback")
        XCTAssertEqual(try JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: String], ["email": "me@example.com"])
    }

    func testSVGPathParserPlacesTheBrandMark() {
        // The arch (x 199.67–559.67) and circle (599.67–999.67), y 399.67–799.67.
        let mark = SVGPathParser.path("M799.67,399.67c-110.46,0-200,89.54-200,200s89.54,200,200,200,200-89.54,200-200-89.54-200-200-200ZM379.67,399.67c-99.41,0-180,80.59-180,180v220h360v-220c0-99.41-80.59-180-180-180Z")
        let box = mark.boundingRect
        XCTAssertEqual(box.minX, 199.67, accuracy: 0.5)
        XCTAssertEqual(box.maxX, 999.67, accuracy: 0.5)
        XCTAssertEqual(box.minY, 399.67, accuracy: 0.5)
        XCTAssertEqual(box.maxY, 799.67, accuracy: 0.5)
        XCTAssertTrue(mark.contains(CGPoint(x: 379, y: 700)))   // inside the arch
        XCTAssertTrue(mark.contains(CGPoint(x: 800, y: 600)))   // inside the circle
        XCTAssertFalse(mark.contains(CGPoint(x: 580, y: 600)))  // the gap between them
        // Run-together numbers ("1.43.35", ".81-.62") split like a browser does.
        let g = SVGPathParser.path("M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z")
        XCTAssertEqual(g.boundingRect.minX, 1, accuracy: 0.05)
        XCTAssertEqual(g.boundingRect.maxX, 5.84, accuracy: 0.05)
    }

    func testThumbnailPath() {
        XCTAssertEqual(ArtOfficialAPI.thumbnailPath(for: "u/j/1.png"), "u/j/1_thumb.webp")
        XCTAssertEqual(ArtOfficialAPI.thumbnailPath(for: "u/j/2.jpeg"), "u/j/2_thumb.webp")
    }

    func testPostgresTimestampsParse() throws {
        let date = try XCTUnwrap(ArtOfficialDates.parse("2026-07-02T01:46:09.784539+00:00"))
        XCTAssertEqual(date.timeIntervalSince1970, 1_782_956_769.784, accuracy: 0.001)
        XCTAssertNotNil(ArtOfficialDates.parse("2026-07-02T01:46:09+00:00"))
        XCTAssertNotNil(ArtOfficialDates.parse("2026-07-02 01:46:09.5+00:00"))
    }

    func testPKCEMatchesRFC7636Vector() {
        let pkce = ArtOfficialPKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        XCTAssertEqual(pkce.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        XCTAssertGreaterThanOrEqual(ArtOfficialPKCE.make().verifier.count, 43)
    }

    func testAuthorizeURLAndCallbackParsing() throws {
        let pkce = ArtOfficialPKCE(verifier: "v")
        let url = ArtOfficialAPI().authorizeURL(provider: "google", pkce: pkce)
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(url.path, "/auth/v1/authorize")
        XCTAssertEqual(query["redirect_to"], "artofficial://auth-callback")
        XCTAssertEqual(query["code_challenge"], pkce.challenge)
        XCTAssertEqual(query["code_challenge_method"], "s256")

        XCTAssertEqual(try ArtOfficialPKCE.code(fromCallback: URL(string: "artofficial://auth-callback?code=abc")!), "abc")
        XCTAssertThrowsError(try ArtOfficialPKCE.code(fromCallback: URL(string: "artofficial://auth-callback#error=access_denied&error_description=Denied")!)) { error in
            XCTAssertEqual(error as? ArtOfficialError, .invalidCallback("Denied"))
        }
    }

    func testBlindGenerationsKeepTheirPromptHidden() {
        let blind = generation(prompt: "secret preset text", isBlind: true)
        XCTAssertNil(blind.visiblePrompt)
        XCTAssertEqual(blind.title, "Blind Prompt")
        XCTAssertEqual(generation(prompt: "secret", name: "Studio Rig", isBlind: true).title, "Studio Rig")
        XCTAssertEqual(generation().visiblePrompt, "a red fox in snow")
    }
}

@MainActor
final class ArtOfficialAccountTests: XCTestCase {
    func testRestoresFromStoreAndRefreshesAnExpiredSession() async throws {
        let transport = MockTransport { _ in (200, tokenJSON) }
        let store = MemorySessionStore(session(expiresAt: Date().addingTimeInterval(-10)))
        let account = ArtOfficialAccount(api: ArtOfficialAPI(transport: transport), store: store)
        XCTAssertTrue(account.isSignedIn)
        XCTAssertTrue(transport.requests.isEmpty, "restoring a session must not touch the network")

        let fresh = try await account.validSession()

        XCTAssertEqual(fresh.accessToken, "new-access")
        XCTAssertEqual(store.stored?.refreshToken, "new-refresh")
        XCTAssertEqual(transport.requests.first?.url?.query, "grant_type=refresh_token")
    }

    func testRejectedRefreshSignsOutLocally() async {
        let transport = MockTransport { _ in (400, Data(#"{"msg":"Invalid Refresh Token"}"#.utf8)) }
        let store = MemorySessionStore(session(expiresAt: Date().addingTimeInterval(-10)))
        let account = ArtOfficialAccount(api: ArtOfficialAPI(transport: transport), store: store)

        do {
            _ = try await account.validSession()
            XCTFail("expected sessionExpired")
        } catch {
            XCTAssertEqual(error as? ArtOfficialError, .sessionExpired)
        }
        XCTAssertFalse(account.isSignedIn)
        XCTAssertNil(store.stored)
    }
}

final class OnlineLibrarySaverTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("OnlineLibrary-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testSavesIntoWebFolderWithPromptAndNeverOverwrites() throws {
        let gen = generation(paths: ["user-1/gen-1/1.png", "user-1/gen-1/2.png"], folderID: "f1")
        let cache = folder.appendingPathComponent("cache")
        let original = try OnlineLibrarySaver.storeOriginal(PNGFixture.basePNG(), for: "user-1/gen-1/1.png", in: cache)
        let destination = folder.appendingPathComponent("library")

        let first = try OnlineLibrarySaver.save(from: original, storagePath: "user-1/gen-1/1.png", generation: gen, folders: ["f1": "Port/raits"], destination: destination)
        let again = try OnlineLibrarySaver.save(from: original, storagePath: "user-1/gen-1/1.png", generation: gen, folders: ["f1": "Port/raits"], destination: destination)

        XCTAssertEqual(first.deletingLastPathComponent().lastPathComponent, "Port raits")
        // Creation time + a short hash of the storage path; the prompt never becomes the name.
        let expectedBase = OnlineLibrarySaver.stamp(for: gen) + " " + OnlineLibrarySaver.shortHash("user-1/gen-1/1.png")
        XCTAssertEqual(first.lastPathComponent, expectedBase + ".png")
        XCTAssertNotNil(first.lastPathComponent.range(of: #"^\d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2} [0-9a-f]{8}\.png$"#, options: .regularExpression))
        XCTAssertEqual(again.lastPathComponent, expectedBase + " 2.png")
        XCTAssertNotEqual(first, again)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(ImageMetadataWriter.existingMetadata(at: first)?.prompt, "a red fox in snow")
        XCTAssertEqual(ImageMetadataWriter.existingMetadata(at: first)?.model, "Nano Banana Pro")
        // Embedding the prompt in the saved copy leaves the cached original untouched.
        XCTAssertEqual(try Data(contentsOf: original), PNGFixture.basePNG())
    }

    func testBlindDownloadsCarryNoPromptAndUnknownFoldersAreUnsorted() throws {
        let gen = generation(prompt: "secret preset text", isBlind: true, folderID: "gone")
        let original = try OnlineLibrarySaver.storeOriginal(PNGFixture.basePNG(), for: "user-1/gen-1/1.png", in: folder.appendingPathComponent("cache"))
        let url = try OnlineLibrarySaver.save(from: original, storagePath: "user-1/gen-1/1.png", generation: gen, folders: [:], destination: folder.appendingPathComponent("library"))

        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Unsorted")
        XCTAssertNil(ImageMetadataWriter.existingMetadata(at: url)?.prompt.nilIfEmpty)
        let bytes = try Data(contentsOf: url)
        XCTAssertNil(bytes.range(of: Data("secret".utf8)))
    }

    func testOriginalsAreCachedOncePerStoragePath() throws {
        let cache = folder.appendingPathComponent("cache")
        XCTAssertNil(OnlineLibrarySaver.cachedOriginal(for: "u/j/1.png", in: cache))

        let stored = try OnlineLibrarySaver.storeOriginal(Data("one".utf8), for: "u/j/1.png", in: cache)

        XCTAssertEqual(OnlineLibrarySaver.cachedOriginal(for: "u/j/1.png", in: cache), stored)
        XCTAssertEqual(stored.pathExtension, "png")
        XCTAssertNil(OnlineLibrarySaver.cachedOriginal(for: "u/j/2.png", in: cache))
        XCTAssertNotEqual(OnlineLibrarySaver.thumbnailCacheURL(for: "u/j/1.png", in: cache).deletingLastPathComponent(), stored.deletingLastPathComponent())
    }

    func testDistinctOutputsGetDistinctNames() {
        let gen = generation(paths: ["u/j/1.png", "u/j/2.png"])
        XCTAssertNotEqual(OnlineLibrarySaver.fileName(for: gen, storagePath: "u/j/1.png"), OnlineLibrarySaver.fileName(for: gen, storagePath: "u/j/2.png"))
        XCTAssertEqual(OnlineLibrarySaver.fileName(for: gen, storagePath: "u/j/1.png"), OnlineLibrarySaver.fileName(for: gen, storagePath: "u/j/1.png"))
        XCTAssertTrue(OnlineLibrarySaver.fileName(for: gen, storagePath: "u/j/1.webp").hasSuffix(".webp"))
    }

    func testReferencesGoInAReferencesFolderNamedForTheGeneration() throws {
        let gen = generation(folderID: "f1", references: ["user-1/abc.jpg"])
        let source = try OnlineLibrarySaver.storeOriginal(Data("jpg".utf8), for: "generation-references/user-1/abc.jpg", in: folder.appendingPathComponent("cache"))
        let url = try OnlineLibrarySaver.saveReference(from: source, number: 1, generation: gen, folders: ["f1": "Portraits"], destination: folder.appendingPathComponent("library"))
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "References")
        XCTAssertEqual(url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent, "Portraits")
        XCTAssertEqual(url.lastPathComponent, OnlineLibrarySaver.generationBaseName(for: gen) + " ref 1.jpg")
    }

    func testPlibRoundTripsThroughTheAppsParser() async throws {
        let cache = folder.appendingPathComponent("cache")
        let image = try OnlineLibrarySaver.storeOriginal(PNGFixture.basePNG(), for: "user-1/gen-1/1.png", in: cache)
        let reference = try OnlineLibrarySaver.storeOriginal(PNGFixture.basePNG(), for: "generation-references/user-1/r.png", in: cache)
        let gen = generation(references: ["user-1/r.png"])

        let url = try OnlineLibrarySaver.writePlib(for: gen, images: [image], references: [reference], folders: [:], destination: folder.appendingPathComponent("library"))

        XCTAssertEqual(url.pathExtension, "plib")
        let parsed = await PlibParser.shared.parse(at: url)
        let entry = try XCTUnwrap(parsed)
        XCTAssertEqual(entry.prompt, "a red fox in snow")
        XCTAssertEqual(entry.images.count, 1)
        XCTAssertEqual(entry.referenceImages.count, 1)
        XCTAssertEqual(entry.generationInfo.model, "gemini-3-pro-image")
        XCTAssertEqual(entry.generationInfo.displayModel, "Nano Banana Pro")
    }

    func testBlindPlibCarriesNoPromptText() throws {
        let image = try OnlineLibrarySaver.storeOriginal(PNGFixture.basePNG(), for: "user-1/gen-1/1.png", in: folder.appendingPathComponent("cache"))
        let gen = generation(prompt: "secret preset text", name: "Studio Rig", isBlind: true, presetID: "preset-7")
        let json = try OnlineLibrarySaver.plibJSON(for: gen, images: [image], references: [])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertNil(object["prompt"])
        // As on the web: no blindPrompt at all, just the preset that keeps it.
        XCTAssertNil(object["blindPrompt"])
        XCTAssertEqual(object["blindPresetId"] as? String, "preset-7")
        XCTAssertEqual(object["isBlind"] as? Bool, true)
        XCTAssertNil(String(data: json, encoding: .utf8)?.range(of: "secret"))
    }

    func testPlibPlanRuleMatchesTheWebApp() throws {
        func profile(_ tier: String?) throws -> ArtOfficialProfile {
            let object: [String: Any] = tier.map { ["tier": $0] } ?? [:]
            return try JSONDecoder().decode(ArtOfficialProfile.self, from: JSONSerialization.data(withJSONObject: object))
        }
        XCTAssertFalse(try profile(nil).canDownloadPlib(blind: false))
        XCTAssertFalse(try profile("free").canDownloadPlib(blind: false))
        XCTAssertTrue(try profile("pro").canDownloadPlib(blind: false))
        XCTAssertFalse(try profile("pro").canDownloadPlib(blind: true))
        XCTAssertTrue(try profile("ultra").canDownloadPlib(blind: true))
        XCTAssertTrue(try profile("infinity").canDownloadPlib(blind: true))
    }

    func testManifestRoundTrip() throws {
        var manifest = OnlineLibrarySaver.Manifest()
        manifest.files["user-1/gen-1/1.png"] = "Unsorted/x.png"
        try OnlineLibrarySaver.saveManifest(manifest, in: folder)
        XCTAssertEqual(OnlineLibrarySaver.loadManifest(in: folder), manifest)
        XCTAssertEqual(OnlineLibrarySaver.loadManifest(in: folder.appendingPathComponent("missing")), OnlineLibrarySaver.Manifest())
    }

    func testSanitize() {
        XCTAssertEqual(OnlineLibrarySaver.sanitize("..hidden: a/b\nc"), "hidden a b c")
        XCTAssertEqual(OnlineLibrarySaver.sanitize(String(repeating: "x", count: 100)).count, 60)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - v2 beta: models, plans, media and search, v1 import

final class ExplorerV2BetaTests: XCTestCase {
    func testModelNamesMatchTheWebsite() {
        XCTAssertEqual(ArtOfficialModels.displayName(for: "standard"), "Nano Banana 2 Lite")
        XCTAssertEqual(ArtOfficialModels.displayName(for: "pro"), "Nano Banana Pro")
        XCTAssertEqual(ArtOfficialModels.displayName(for: "gemini-3-pro-image-preview"), "Nano Banana Pro")
        XCTAssertEqual(ArtOfficialModels.displayName(for: "seedream_5_5"), "Seedream 5.5")
        XCTAssertEqual(ArtOfficialModels.displayName(for: "seedance_video"), "Seedance 2.0")
        XCTAssertEqual(ArtOfficialModels.displayName(for: "seed_audio_1_5"), "Seed Audio 1.5")
        XCTAssertEqual(ArtOfficialModels.displayName(for: "some-new-model"), "some-new-model")
        XCTAssertNil(ArtOfficialModels.displayName(for: "  "))
    }

    func testRetiredModelsPointAtTheirReplacement() {
        XCTAssertEqual(ArtOfficialModels.displayName(for: "standard_v2"), "Nano Banana 2.1")
        XCTAssertEqual(ArtOfficialModels.normalizedTier(for: "standard_v2"), "standard_v2_1")
        XCTAssertEqual(ArtOfficialModels.retirementNote(for: "standard_v2"), "Made with Nano Banana 2, now Nano Banana 2.1")
        XCTAssertNil(ArtOfficialModels.retirementNote(for: "standard_v2_1"))
        XCTAssertEqual(ArtOfficialModels.model(for: "seedance_2_5")?.provider, .byteDance)
        XCTAssertEqual(ArtOfficialModels.model(for: "pro")?.provider, .google)
    }

    private func profile(_ object: [String: Any]) throws -> ArtOfficialProfile {
        try JSONDecoder().decode(ArtOfficialProfile.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func testPlanNamesAreThePublicOnes() throws {
        XCTAssertEqual(try profile([:]).tierTitle, "Spark")
        XCTAssertEqual(try profile(["tier": "free"]).tierTitle, "Spark")
        XCTAssertEqual(try profile(["tier": "pro"]).tierTitle, "Creator")
        XCTAssertEqual(try profile(["tier": "ultra"]).tierTitle, "Visionary")
        XCTAssertEqual(try profile(["tier": "god"]).tierTitle, "Omnipotent")
        XCTAssertEqual(try profile(["tier": "infinity"]).tierTitle, "Omnipotent")
    }

    func testGiftedPlansHaveNoRenewal() throws {
        let gifted = try profile(["tier": "ultra", "gift_expires_at": "2027-01-31T00:00:00+00:00", "current_period_end": "2026-12-18T00:00:00+00:00"])
        XCTAssertTrue(gifted.isGifted)
        XCTAssertNotNil(gifted.giftExpiryDate)
        XCTAssertNil(gifted.renewalDate)

        let paid = try profile(["tier": "ultra", "current_period_end": "2026-12-18T00:00:00+00:00"])
        XCTAssertFalse(paid.isGifted)
        XCTAssertNotNil(paid.renewalDate)

        // A gift date left on a Spark account means nothing.
        XCTAssertFalse(try profile(["tier": "free", "gift_expires_at": "2027-01-31T00:00:00+00:00"]).isGifted)
    }

    func testShortCredits() throws {
        XCTAssertEqual(try profile(["credits": 12_500]).creditsShortText, "12.5K")
        XCTAssertEqual(try profile(["credits": 250_000]).creditsShortText, "250K")
        XCTAssertEqual(try profile([:]).creditsText, "—")
    }

    func testMediaAndSearchFilters() {
        func items(media: OnlineLibraryMedia, search: String) -> [String: String] {
            Dictionary(uniqueKeysWithValues: ArtOfficialAPI.generationsQuery(userID: "user-1", filter: .all, includeHidden: false, media: media, search: search, offset: 0, limit: 60).map { ($0.name, $0.value ?? "") })
        }
        XCTAssertNil(items(media: .all, search: "")["media_type"])
        XCTAssertNil(items(media: .all, search: "  ")["prompt"])
        XCTAssertEqual(items(media: .video, search: "")["media_type"], "eq.video")
        XCTAssertEqual(items(media: .audio, search: "")["media_type"], "eq.audio")
        XCTAssertEqual(items(media: .image, search: " red fox ")["prompt"], "ilike.*red fox*")
        XCTAssertEqual(items(media: .all, search: "50%*off")["prompt"], "ilike.*50off*")
        XCTAssertEqual(items(media: .audio, search: "fox")["user_id"], "eq.user-1")
    }

    func testDisplayModelUsesTheWebsiteName() {
        XCTAssertEqual(generation(modelTier: "standard_v2").modelName, "Nano Banana 2.1")
        XCTAssertEqual(generation(modelTier: "seedream_5_pro").modelProvider, .byteDance)
    }

    func testV1ImportMessage() {
        var counts = CurationCounts()
        XCTAssertEqual(V1ImportService.message(for: counts), "Explorer v1 had no collections, tags or ratings to bring in.")
        counts.collections = 2
        counts.favorites = 1
        let message = V1ImportService.message(for: counts)
        XCTAssertTrue(message.hasPrefix("Brought in 2 collections"), message)
        XCTAssertTrue(message.contains("1 favorite"), message)
        XCTAssertTrue(message.hasSuffix("Explorer v1 is unchanged."), message)
    }

    @MainActor
    func testV1ImportFindsNothingWithoutV1Data() {
        XCTAssertThrowsError(try V1ImportService.makeV1Bundle(v1Defaults: [:], v1Directory: nil))
    }

    func testContentRangeTotals() {
        XCTAssertEqual(ArtOfficialAPI.total(fromContentRange: "0-0/1284"), 1284)
        XCTAssertEqual(ArtOfficialAPI.total(fromContentRange: "*/0"), 0)
        XCTAssertNil(ArtOfficialAPI.total(fromContentRange: "0-0/*"))
        XCTAssertNil(ArtOfficialAPI.total(fromContentRange: nil))
    }

    func testMediaSwitchIsAViewOntoTheFileTypeFilter() {
        var config = FilterConfig()
        XCTAssertEqual(config.media, .all)
        config.setMedia(.videos)
        XCTAssertEqual(config.media, .videos)
        XCTAssertFalse(config.hides(.video))
        XCTAssertTrue(config.hides(.png))
        XCTAssertTrue(config.hides(.unsupported), "unsupported files stay hidden")
        config.setMedia(.images)
        XCTAssertEqual(config.media, .images)
        XCTAssertFalse(config.hides(.plib), ".plib counts as an image")
        XCTAssertTrue(config.hides(.audio))
        config.setHidden(true, for: .gif)
        XCTAssertNil(config.media, "a custom mix matches no segment")
        config.setMedia(.all)
        XCTAssertEqual(config.hiddenFileTypes, [.unsupported])
    }

    @MainActor
    func testArtOfficialHandoffLink() throws {
        XCTAssertNil(MetadataPanelView.artOfficialHandoffURL(prompt: "   "))
        let url = try XCTUnwrap(MetadataPanelView.artOfficialHandoffURL(prompt: " a fox & a hen? "))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(url.host, "app.artofficial.world")
        XCTAssertEqual(items.first { $0.name == "from" }?.value, "explorer")
        XCTAssertEqual(items.first { $0.name == "prompt" }?.value, "a fox & a hen?")
        let long = try XCTUnwrap(MetadataPanelView.artOfficialHandoffURL(prompt: String(repeating: "x", count: 7000)))
        let kept = URLComponents(url: long, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "prompt" }?.value
        XCTAssertEqual(kept?.count, 6000, "the web app keeps 6,000 characters")
    }
}
