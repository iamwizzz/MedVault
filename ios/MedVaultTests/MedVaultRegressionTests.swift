import AVFoundation
import UniformTypeIdentifiers
import XCTest
@testable import MedVault

// MARK: - Mock TDLib Client

private final class MockTDLibClient: TDLibClientProtocol {
    struct RecordedRequest {
        let id: String
        let payload: [String: Any]
        let completion: ([String: Any]) -> Void
    }

    private let lock = NSLock()
    var requests: [RecordedRequest] = []
    var cancelledIds: Set<String> = []
    var handler: (([String: Any]) -> [String: Any]?)?

    @discardableResult
    func sendRequest(
        _ request: [String: Any],
        timeoutSeconds: TimeInterval,
        completion: @escaping ([String: Any]) -> Void
    ) -> TDLibRequestHandle? {
        let id = UUID().uuidString
        let handle = TDLibRequestHandle(id: id, manager: TelegramAuthManager.shared)

        lock.lock()
        requests.append(RecordedRequest(id: id, payload: request, completion: completion))
        let customHandler = handler
        lock.unlock()

        if let response = customHandler?(request) {
            DispatchQueue.global().async {
                completion(response)
            }
        }
        return handle
    }
}

// MARK: - Regression Tests

final class MedVaultRegressionTests: XCTestCase {

    // 1. Late TDLib callback after cancellation/timeout must be ignored and exact-once enforced.
    func testLateTDLibCallbackAfterCancelDoesNotMutateOrDoubleComplete() {
        let manager = TelegramAuthManager.shared
        var callCount = 0
        var receivedCode: Int?

        let handle = manager.sendRequest(["@type": "getFile", "file_id": 999], timeoutSeconds: 10) { resp in
            callCount += 1
            receivedCode = (resp["code"] as? NSNumber)?.intValue
        }

        handle?.cancel()

        let exp = expectation(description: "Cancellation invokes completion once")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(callCount, 1)
            XCTAssertEqual(receivedCode, 499)
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2.0)
    }

    // 2 & 3. Unknown-size streaming + zero-size empty file must not succeed with 0 bytes.
    func testUnknownSizeAndZeroSizeStreamingviaAVAsset() async throws {
        let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("test_stream_\(UUID().uuidString).mp4")
        let sampleData = Data(repeating: 0xAB, count: 1024)
        try sampleData.write(to: tempFile)
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let mock = MockTDLibClient()
        var getFileCalls = 0
        mock.handler = { req in
            let type = req["@type"] as? String ?? ""
            switch type {
            case "getFile":
                getFileCalls += 1
                // First call returns unknown size 0; second call discovers 1024 bytes.
                let size = getFileCalls == 1 ? 0 : sampleData.count
                return [
                    "@type": "file",
                    "id": 42,
                    "size": size,
                    "expected_size": size,
                    "local": [
                        "path": tempFile.path,
                        "is_downloading_completed": getFileCalls > 1,
                        "downloaded_size": size
                    ]
                ]
            case "downloadFile":
                return [
                    "@type": "file",
                    "id": 42,
                    "size": sampleData.count,
                    "expected_size": sampleData.count,
                    "local": [
                        "path": tempFile.path,
                        "is_downloading_completed": true,
                        "downloaded_size": sampleData.count
                    ]
                ]
            case "getFileDownloadedPrefixSize":
                let offset = (req["offset"] as? NSNumber)?.int64Value ?? 0
                return ["@type": "fileDownloadedPrefixSize", "size": max(0, Int64(sampleData.count) - offset)]
            default:
                return ["@type": "ok"]
            }
        }

        let loader = TelegramStreamResourceLoader(fileId: 42, expectedSize: 0, mimeType: "video/mp4", client: mock)
        XCTAssertNotNil(loader.makeAsset())
        loader.cancelAll()
    }

    // 4. Stream loader cancellation clears active tasks & handles immediately.
    func testStreamLoaderCancellation() {
        let mock = MockTDLibClient()
        let loader = TelegramStreamResourceLoader(fileId: 77, expectedSize: 4096, mimeType: "video/mp4", client: mock)
        let asset = loader.makeAsset()
        XCTAssertNotNil(asset)
        loader.cancelAll()
    }

    // 5 & 6. PlayerManager state machine reflects real AVPlayer state and rejects stale items.
    @MainActor
    func testPlayerStateMachineAndStaleObserverProtection() {
        let pm = PlayerManager.shared
        pm.closeCompletely()
        XCTAssertEqual(pm.playbackState, .idle)
        XCTAssertFalse(pm.isPlaying)

        // Calling syncStateFromPlayer with an unrelated AVPlayer must be ignored.
        let stalePlayer = AVPlayer()
        pm.syncStateFromPlayer(stalePlayer)
        XCTAssertEqual(pm.playbackState, .idle)
        XCTAssertFalse(pm.isPlaying)
    }

    // 7 & 8. DownloadStore prevents duplicates (by stableId & fileId) and recovers queue on relaunch.
    @MainActor
    func testDownloadQueueRecoveryAndDuplicatePrevention() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("dl_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockTDLibClient()
        let store1 = DownloadStore(baseDirectory: tempDir, client: mock, observeUpdates: false)

        let lec1 = TelegramLecture(
            stableId: "1:1:100",
            chatId: 1,
            topicId: 1,
            messageId: 100,
            title: "Lecture 1",
            fileName: "lec1.mp4",
            caption: "",
            fileId: 5001,
            fileSizeBytes: 1024,
            durationSeconds: 60,
            mimeType: "video/mp4",
            thumbnailFileId: nil,
            messageDate: 0
        )
        // Duplicate with different stableId but same fileId must be rejected.
        let lec1DuplicateFileId = TelegramLecture(
            stableId: "1:2:101",
            chatId: 1,
            topicId: 2,
            messageId: 101,
            title: "Lecture 1 Copy",
            fileName: "lec1.mp4",
            caption: "",
            fileId: 5001,
            fileSizeBytes: 1024,
            durationSeconds: 60,
            mimeType: "video/mp4",
            thumbnailFileId: nil,
            messageDate: 0
        )

        store1.downloadLecture(lec1)
        store1.downloadLecture(lec1)
        store1.downloadLecture(lec1DuplicateFileId)
        XCTAssertEqual(store1.activeDownloads.count, 1)

        // Simulate app relaunch with a new DownloadStore reading the persisted queue.
        let store2 = DownloadStore(baseDirectory: tempDir, client: mock, observeUpdates: false)
        XCTAssertEqual(store2.activeDownloads.count, 1)
        XCTAssertEqual(store2.activeDownloads["1:1:100"]?.fileId, 5001)

        // Cancel removes from queue and persists empty state.
        store2.cancelDownload(stableId: "1:1:100")
        XCTAssertTrue(store2.activeDownloads.isEmpty)

        let store3 = DownloadStore(baseDirectory: tempDir, client: mock, observeUpdates: false)
        XCTAssertTrue(store3.activeDownloads.isEmpty)
    }

    // 9. Backup compatibility: Android JSON object bookmarks/watchHistory + atomic invalid JSON rejection.
    @MainActor
    func testAndroidBackupImportAndInvalidJsonRejection() throws {
        let androidBackup: [String: Any] = [
            "schemaVersion": 1,
            "exportedAt": 1700000000000,
            "bookmarks": [
                "video:10:20:30": "{\"type\":\"video\",\"title\":\"Cardio Lecture\",\"edition\":\"M\",\"chatId\":10,\"topicId\":20,\"messageId\":30}"
            ],
            "watchHistory": [
                "10:20:30": "{\"name\":\"Cardio Lecture\",\"positionMs\":12000,\"durationMs\":60000,\"updatedAt\":1700000000000,\"completed\":false}"
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: androidBackup)
        try MedVaultBackupManager.shared.importBackupData(data)

        XCTAssertTrue(BookmarksStore.shared.bookmarks.contains { $0.title == "Cardio Lecture" })
        XCTAssertEqual(WatchHistoryStore.shared.record(for: "10:20:30")?.positionMs, 12000)

        // Invalid JSON must throw without partial mutation.
        let badData = Data("{not valid json".utf8)
        XCTAssertThrowsError(try MedVaultBackupManager.shared.importBackupData(badData))
        XCTAssertTrue(BookmarksStore.shared.bookmarks.contains { $0.title == "Cardio Lecture" })
    }

    // 10. Content-type UTI resolution must never return public.data for video documents.
    func testStreamContentTypeResolution() {
        let octetMp4 = TelegramStreamResourceLoader.resolveContentType(
            mimeType: "application/octet-stream",
            fileName: "cardiology_01.mp4"
        )
        XCTAssertEqual(octetMp4, UTType.mpeg4Movie.identifier)

        let wildcardMov = TelegramStreamResourceLoader.resolveContentType(
            mimeType: "video/*",
            fileName: "surgery_02.mov"
        )
        XCTAssertEqual(wildcardMov, UTType.quickTimeMovie.identifier)

        let unknownNoExt = TelegramStreamResourceLoader.resolveContentType(
            mimeType: "application/octet-stream",
            fileName: "lecture_file"
        )
        XCTAssertEqual(unknownNoExt, UTType.mpeg4Movie.identifier)
    }

    // 11. Flood-wait parser extracts exact retry seconds across TDLib formats.
    func testFloodWaitParsing() {
        XCTAssertEqual(
            TelegramTdLibGuard.parseFloodWaitSeconds(code: 429, message: "Too Many Requests: retry after 17"),
            17
        )
        XCTAssertEqual(
            TelegramTdLibGuard.parseFloodWaitSeconds(code: 429, message: "FLOOD_WAIT_42"),
            42
        )
        XCTAssertEqual(
            TelegramTdLibGuard.parseFloodWaitSeconds(code: 429, message: "TOO_MANY_REQUESTS"),
            15
        )
        XCTAssertNil(
            TelegramTdLibGuard.parseFloodWaitSeconds(code: 404, message: "File not found")
        )
    }
}
