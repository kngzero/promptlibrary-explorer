import AppKit
import ArtOfficialFormats
import XCTest
@testable import PromptLibraryExplorer

// File pages (Views/FilePages): which files open as a page, the .plib reader
// (image, video and hidden-prompt runs) and the Story shot labels. All pure.

final class FilePageTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = try AOFixtures.makeTempDir()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func write(_ json: [String: Any], name: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        return url
    }

    func testWhichFilesOpenAsAPage() {
        for name in ["a.aoe", "a.plib", "a.mlmboard", "a.stry", "a.mlseq", "A.PLIB"] {
            XCTAssertTrue(FilePage.canOpen(URL(fileURLWithPath: "/tmp/\(name)")), name)
        }
        for name in ["a.png", "a.mp4", "a.json", "folder"] {
            XCTAssertFalse(FilePage.canOpen(URL(fileURLWithPath: "/tmp/\(name)")), name)
        }
    }

    func testImagePlibReadsOutputsReferencesAndSettings() throws {
        let png = "data:image/png;base64," + AOFixtures.png(width: 40, height: 20).base64EncodedString()
        let ref = AOFixtures.png(width: 10, height: 30).base64EncodedString()
        let url = try write([
            "prompt": "A white orchid from @image1",
            "images": [png, png],
            "referenceImages": [ref, "https://example.com/remote.png"],
            "generationInfo": [
                "model": "gemini-3.1-flash-image-preview", "aspectRatio": "16:9", "numberOfImages": 2,
                "timestamp": "2026-12-02T18:18:00.000Z", "resolution": "2K",
            ],
        ], name: "orchid.plib")

        let document = try XCTUnwrap(PlibDocument.load(from: url))
        XCTAssertEqual(document.mediaKind, .image)
        XCTAssertEqual(document.outputs.count, 2)
        XCTAssertEqual(document.outputs.first?.pixelSize, CGSize(width: 40, height: 20))
        XCTAssertEqual(document.references.count, 1, "remote references are skipped, never fetched")
        XCTAssertEqual(document.references.first?.pixelSize, CGSize(width: 10, height: 30))
        XCTAssertEqual(document.prompt, "A white orchid from @image1")
        let labels = document.settingsRows.map(\.label)
        XCTAssertTrue(labels.contains("Aspect"))
        XCTAssertTrue(labels.contains("Resolution"))
        XCTAssertTrue(labels.contains("Outputs"))
        XCTAssertTrue(labels.contains("Generated"))
        XCTAssertFalse(document.rawJSON.contains(AOFixtures.png(width: 40, height: 20).base64EncodedString()),
                       "embedded media is shortened in the raw JSON")
    }

    func testVideoPlibWritesAPlayableFileAndReadsVideoSettings() throws {
        // An "ftyp" header is enough for the kind and the temporary file.
        var bytes = Data([0, 0, 0, 24]) + Data("ftypmp42".utf8)
        bytes.append(Data(repeating: 0, count: 64))
        let url = try write([
            "prompt": "An orchid drifting",
            "mediaType": "video",
            "durationSeconds": 5,
            "images": ["data:video/mp4;base64," + bytes.base64EncodedString()],
            "generationInfo": [
                "model": "seedance", "aspectRatio": "16:9", "numberOfImages": 1, "timestamp": "",
                "video": ["model": "seedance-2-5", "duration": 5, "resolution": "1080p", "aspectRatio": "16:9",
                          "generateAudio": false, "outputFormat": "mp4"],
            ],
        ], name: "drift.plib")

        let document = try XCTUnwrap(PlibDocument.load(from: url))
        XCTAssertEqual(document.mediaKind, .video)
        let output = try XCTUnwrap(document.outputs.first)
        XCTAssertNil(output.image)
        let file = try XCTUnwrap(output.fileURL)
        XCTAssertEqual(file.pathExtension, "mp4")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let rows = Dictionary(uniqueKeysWithValues: document.settingsRows.map { ($0.label, $0.value) })
        XCTAssertEqual(rows["Duration"], "5 s")
        XCTAssertEqual(rows["Resolution"], "1080p")
        XCTAssertEqual(rows["Audio"], "Off")
        XCTAssertEqual(rows["Mode"], "Text")
        XCTAssertTrue(document.subtitle.hasPrefix("Video"))
    }

    func testHiddenPromptPlibShowsNoPromptWords() throws {
        let url = try write([
            "prompt": "secret words",
            "isBlind": true,
            "blindPresetId": 12,
            "images": [AOFixtures.png().base64EncodedString()],
            "generationInfo": ["model": "N/A", "aspectRatio": "1:1", "numberOfImages": 1, "timestamp": ""],
        ], name: "blind.plib")

        let document = try XCTUnwrap(PlibDocument.load(from: url))
        XCTAssertTrue(document.isBlind)
        XCTAssertEqual(document.prompt, "")
        XCTAssertNil(document.modelName, "N/A is no model")
    }

    func testUnreadablePlibIsNil() throws {
        let url = dir.appendingPathComponent("broken.plib")
        try Data("not json".utf8).write(to: url)
        XCTAssertNil(PlibDocument.load(from: url))
    }

    func testStoryShotLabelsAndClock() {
        let scene = StoryScene(id: "s", index: 0, name: "", number: 1, location: "", intExt: "", dayNight: "",
                               estDurationSec: 0, notes: "", isUnassigned: false, shots: [])
        let shot = StoryShot(id: "a", index: 0, name: "", types: [], description: "", detailedNotes: "", tags: [],
                             estDurationSec: 6, status: "", thumb: nil, videoRef: nil, takes: [])
        XCTAssertEqual(StoryPageModel.shotLabel(StoryboardStep(scene: scene, sceneNumber: 1, shotNumber: 1, shot: shot)), "1A")
        XCTAssertEqual(StoryPageModel.shotLabel(StoryboardStep(scene: scene, sceneNumber: 2, shotNumber: 3, shot: shot)), "2C")
        XCTAssertEqual(StoryPageModel.clock(42), "0:42")
        XCTAssertEqual(StoryPageModel.clock(125), "2:05")
    }
}
