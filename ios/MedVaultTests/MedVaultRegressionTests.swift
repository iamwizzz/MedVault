import AVFoundation
import PDFKit
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import MedVault

// MARK: - Behavioral Mock TDLib Client

private final class MockTDLibClient: TDLibClientProtocol {
    struct RecordedRequest {
        let id: String
        let payload: [String: Any]
        let completion: ([String: Any]) -> Void
    }

    private let lock = NSLock()
    private(set) var requests: [RecordedRequest] = []
    private(set) var cancelledRequestIds: Set<String> = []
    private(set) var cancelDownloadFileIds: [Int] = []
    var handler: (([String: Any]) -> [String: Any]?)?
    var autoDispatch: Bool = true

    @discardableResult
    func sendRequest(
        _ request: [String: Any],
        timeoutSeconds: TimeInterval,
        completion: @escaping ([String: Any]) -> Void
    ) -> TDLibRequestHandle? {
        let id = UUID().uuidString
        let reqType = request["@type"] as? String ?? ""

        let doneLock = NSLock()
        var completed = false
        let exactOnce: ([String: Any]) -> Void = { resp in
            doneLock.lock()
            guard !completed else {
                doneLock.unlock()
                return
            }
            completed = true
            doneLock.unlock()
            completion(resp)
        }

        let handle = TDLibRequestHandle(id: id) { [weak self] in
            self?.lock.lock()
            self?.cancelledRequestIds.insert(id)
            self?.lock.unlock()
            exactOnce(["@type": "error", "code": 499, "message": "Request cancelled."])
        }

        lock.lock()
        requests.append(RecordedRequest(id: id, payload: request, completion: exactOnce))
        if reqType == "cancelDownloadFile",
           let fid = (request["file_id"] as? NSNumber)?.intValue {
            cancelDownloadFileIds.append(fid)
        }
        let customHandler = handler
        let shouldDispatch = autoDispatch
        lock.unlock()

        if shouldDispatch, let response = customHandler?(request) {
            DispatchQueue.global(qos: .userInitiated).async {
                exactOnce(response)
            }
        }
        return handle
    }

    func countRequests(ofType type: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return requests.filter { ($0.payload["@type"] as? String) == type }.count
    }

    func lastRequest(ofType type: String) -> RecordedRequest? {
        lock.lock()
        defer { lock.unlock() }
        return requests.last { ($0.payload["@type"] as? String) == type }
    }

    func requests(ofType type: String) -> [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requests.filter { ($0.payload["@type"] as? String) == type }
    }

    func wasCancelled(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledRequestIds.contains(id)
    }
}

// MARK: - Real StreamDataSink Double

private final class MockStreamDataSink: StreamDataSink {
    private let lock = NSLock()
    let hasContentInfoRequest: Bool
    let hasDataRequest: Bool
    let requestedOffset: Int64
    let requestedLength: Int64
    let requestsAllDataToEndOfResource: Bool

    private var _currentOffset: Int64
    private var _isCancelled = false
    private var _isFinished = false
    private(set) var receivedData = Data()
    private(set) var chunkSizes: [Int] = []
    private(set) var contentType: String?
    private(set) var contentLength: Int64?
    private(set) var byteRangeSupported: Bool?
    private(set) var finishCount = 0
    private(set) var finishError: Error?

    init(
        requestedOffset: Int64 = 0,
        requestedLength: Int64 = 0,
        requestsAllDataToEndOfResource: Bool = false,
        hasContentInfoRequest: Bool = true,
        hasDataRequest: Bool = true
    ) {
        self.requestedOffset = requestedOffset
        self.requestedLength = requestedLength
        self.requestsAllDataToEndOfResource = requestsAllDataToEndOfResource
        self._currentOffset = requestedOffset
        self.hasContentInfoRequest = hasContentInfoRequest
        self.hasDataRequest = hasDataRequest
    }

    var currentOffset: Int64 {
        lock.lock(); defer { lock.unlock() }
        return _currentOffset
    }

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return _isCancelled
    }

    var isFinished: Bool {
        lock.lock(); defer { lock.unlock() }
        return _isFinished
    }

    func cancel() {
        lock.lock()
        _isCancelled = true
        lock.unlock()
    }

    func setContentInfo(contentType: String, isByteRangeAccessSupported: Bool, contentLength: Int64?) {
        lock.lock()
        self.contentType = contentType
        self.byteRangeSupported = isByteRangeAccessSupported
        if let contentLength {
            self.contentLength = contentLength
        }
        lock.unlock()
    }

    func respond(with data: Data) {
        lock.lock()
        guard !_isCancelled && !_isFinished else {
            lock.unlock()
            return
        }
        receivedData.append(data)
        chunkSizes.append(data.count)
        _currentOffset += Int64(data.count)
        lock.unlock()
    }

    func finishLoading(with error: Error?) {
        lock.lock()
        finishCount += 1
        finishError = error
        _isFinished = true
        lock.unlock()
    }
}

// MARK: - Helpers

private func makePatternData(count: Int) -> Data {
    var bytes = [UInt8](repeating: 0, count: count)
    for i in 0..<count {
        bytes[i] = UInt8((i * 31 + 17) & 0xFF)
    }
    return Data(bytes)
}

private func makeTempFile(data: Data, ext: String = "mp4") throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("medvault_test_\(UUID().uuidString).\(ext)")
    try data.write(to: url)
    return url
}

private func makeLecture(stableId: String = "1:1:100", fileId: Int = 5001, size: Int64 = 1024) -> TelegramLecture {
    TelegramLecture(
        stableId: stableId,
        chatId: 1,
        topicId: 1,
        messageId: 100,
        title: "Lecture \(stableId)",
        fileName: "lec.mp4",
        caption: "",
        fileId: fileId,
        fileSizeBytes: size,
        durationSeconds: 60,
        mimeType: "video/mp4",
        thumbnailFileId: nil,
        messageDate: 0
    )
}

// MARK: - Regression Tests

final class MedVaultRegressionTests: XCTestCase {

    // MARK: 1. Auth & Cancellation

    func testInFlightRequestCancelReturns499ExactlyOnceAndRejectsLateCallback() throws {
        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let lock = NSLock()
        var callCount = 0
        var receivedCode: Int?

        let handle = mock.sendRequest(["@type": "getFile", "file_id": 999], timeoutSeconds: 10) { resp in
            lock.lock()
            callCount += 1
            receivedCode = (resp["code"] as? NSNumber)?.intValue
            lock.unlock()
        }
        let recorded = try XCTUnwrap(mock.requests(ofType: "getFile").first)
        handle?.cancel()
        handle?.cancel() // Repeated cancellation must be harmless.
        recorded.completion(["@type": "file", "id": 999, "size": 123]) // Late TDLib response.

        lock.lock()
        XCTAssertEqual(callCount, 1)
        XCTAssertEqual(receivedCode, 499)
        lock.unlock()
        XCTAssertTrue(mock.wasCancelled(recorded.id))
    }

    func testClosedClientRequestReturns503ExactlyOnce() {
        let manager = TelegramAuthManager.shared
        var callCount = 0
        var receivedCode: Int?

        let handle = manager.sendRequest(["@type": "getFile", "file_id": 999], timeoutSeconds: 10) { resp in
            callCount += 1
            receivedCode = (resp["code"] as? NSNumber)?.intValue
        }

        let firstExp = expectation(description: "Closed client returns 503")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            XCTAssertEqual(callCount, 1)
            XCTAssertEqual(receivedCode, 503)
            // Cancelling after completion must be harmless and never double-complete.
            handle?.cancel()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                XCTAssertEqual(callCount, 1)
                XCTAssertEqual(receivedCode, 503)
                firstExp.fulfill()
            }
        }
        wait(for: [firstExp], timeout: 2.0)
    }

    // MARK: 2. Streaming Byte-Range, EOF, Unknown/Zero Size, Bounded Memory & Coordination

    func testStreamExactByteRangeDelivery() async throws {
        let sample = makePatternData(count: 8192)
        let tempURL = try makeTempFile(data: sample)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            switch req["@type"] as? String {
            case "getFile", "downloadFile":
                return [
                    "@type": "file",
                    "id": 101,
                    "size": sample.count,
                    "expected_size": sample.count,
                    "local": ["path": tempURL.path, "downloaded_size": sample.count, "is_downloading_completed": true]
                ]
            case "getFileDownloadedPrefixSize":
                let off = (req["offset"] as? NSNumber)?.int64Value ?? 0
                return ["@type": "fileDownloadedPrefixSize", "size": max(0, Int64(sample.count) - off)]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(fileId: 101, expectedSize: Int64(sample.count), mimeType: "video/mp4", client: mock, coordinator: coordinator)
        let sink = MockStreamDataSink(requestedOffset: 512, requestedLength: 1500)

        await loader.handle(sink: sink)

        XCTAssertNil(sink.finishError)
        XCTAssertEqual(sink.finishCount, 1)
        XCTAssertEqual(sink.contentLength, Int64(sample.count))
        XCTAssertEqual(sink.byteRangeSupported, true)
        XCTAssertEqual(sink.receivedData, sample.subdata(in: 512..<2012))

        loader.cancelAll()
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 101), 0)
    }

    func testStreamMultipleNonOverlappingRanges() async throws {
        let sample = makePatternData(count: 8192)
        let tempURL = try makeTempFile(data: sample)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            switch req["@type"] as? String {
            case "getFile", "downloadFile":
                return [
                    "@type": "file",
                    "id": 102,
                    "size": sample.count,
                    "expected_size": sample.count,
                    "local": ["path": tempURL.path, "downloaded_size": sample.count, "is_downloading_completed": true]
                ]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(fileId: 102, expectedSize: Int64(sample.count), mimeType: "video/mp4", client: mock, coordinator: coordinator)

        let sinkA = MockStreamDataSink(requestedOffset: 0, requestedLength: 1024)
        let sinkB = MockStreamDataSink(requestedOffset: 4096, requestedLength: 2048)

        await loader.handle(sink: sinkA, requestKey: ObjectIdentifier(sinkA))
        await loader.handle(sink: sinkB, requestKey: ObjectIdentifier(sinkB))

        XCTAssertNil(sinkA.finishError)
        XCTAssertNil(sinkB.finishError)
        XCTAssertEqual(sinkA.receivedData, sample.subdata(in: 0..<1024))
        XCTAssertEqual(sinkB.receivedData, sample.subdata(in: 4096..<6144))

        loader.cancelAll()
    }

    func testStreamOverlappingRangesSuppressDuplicateDownloadRPCs() async throws {
        let sample = makePatternData(count: 4096)
        let tempURL = try makeTempFile(data: sample)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            switch req["@type"] as? String {
            case "getFile":
                return [
                    "@type": "file",
                    "id": 103,
                    "size": sample.count,
                    "expected_size": sample.count,
                    "local": ["path": tempURL.path, "downloaded_size": 0, "is_downloading_completed": false]
                ]
            case "downloadFile":
                // Partial response — bytes become available via getFileDownloadedPrefixSize.
                return [
                    "@type": "file",
                    "id": 103,
                    "size": sample.count,
                    "expected_size": sample.count,
                    "local": ["path": tempURL.path, "downloaded_size": sample.count, "is_downloading_completed": false]
                ]
            case "getFileDownloadedPrefixSize":
                let off = (req["offset"] as? NSNumber)?.int64Value ?? 0
                return ["@type": "fileDownloadedPrefixSize", "size": max(0, Int64(sample.count) - off)]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(fileId: 103, expectedSize: Int64(sample.count), mimeType: "video/mp4", client: mock, coordinator: coordinator)

        let sinkA = MockStreamDataSink(requestedOffset: 0, requestedLength: 4096)
        let sinkB = MockStreamDataSink(requestedOffset: 1024, requestedLength: 2048)

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await loader.handle(sink: sinkA, requestKey: ObjectIdentifier(sinkA)) }
            group.addTask { await loader.handle(sink: sinkB, requestKey: ObjectIdentifier(sinkB)) }
        }

        XCTAssertNil(sinkA.finishError)
        XCTAssertNil(sinkB.finishError)
        XCTAssertEqual(sinkA.receivedData, sample)
        XCTAssertEqual(sinkB.receivedData, sample.subdata(in: 1024..<3072))
        XCTAssertLessThanOrEqual(mock.countRequests(ofType: "downloadFile"), 2)

        loader.cancelAll()
    }

    func testStreamEOFClampingAndBeyondEOFError() async throws {
        let sample = makePatternData(count: 8192)
        let tempURL = try makeTempFile(data: sample)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            switch req["@type"] as? String {
            case "getFile", "downloadFile":
                return [
                    "@type": "file",
                    "id": 104,
                    "size": sample.count,
                    "expected_size": sample.count,
                    "local": ["path": tempURL.path, "downloaded_size": sample.count, "is_downloading_completed": true]
                ]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(fileId: 104, expectedSize: Int64(sample.count), mimeType: "video/mp4", client: mock, coordinator: coordinator)

        let clampedSink = MockStreamDataSink(requestedOffset: 7000, requestedLength: 3000)
        await loader.handle(sink: clampedSink, requestKey: ObjectIdentifier(clampedSink))
        XCTAssertNil(clampedSink.finishError)
        XCTAssertEqual(clampedSink.receivedData, sample.subdata(in: 7000..<8192))

        let beyondSink = MockStreamDataSink(requestedOffset: 9000, requestedLength: 500)
        await loader.handle(sink: beyondSink, requestKey: ObjectIdentifier(beyondSink))
        XCTAssertNotNil(beyondSink.finishError)
        XCTAssertTrue(beyondSink.receivedData.isEmpty)

        loader.cancelAll()
    }

    func testStreamUnknownFileSizeDiscoveredProgressively() async throws {
        let sample = makePatternData(count: 4096)
        let tempURL = try makeTempFile(data: sample)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let mock = MockTDLibClient()
        var getFileCalls = 0
        mock.handler = { req in
            switch req["@type"] as? String {
            case "getFile":
                getFileCalls += 1
                let discovered = getFileCalls == 1 ? 0 : sample.count
                return [
                    "@type": "file",
                    "id": 105,
                    "size": discovered,
                    "expected_size": discovered,
                    "local": [
                        "path": tempURL.path,
                        "downloaded_size": discovered,
                        "is_downloading_completed": getFileCalls > 1
                    ]
                ]
            case "downloadFile":
                return [
                    "@type": "file",
                    "id": 105,
                    "size": sample.count,
                    "expected_size": sample.count,
                    "local": ["path": tempURL.path, "downloaded_size": sample.count, "is_downloading_completed": true]
                ]
            case "getFileDownloadedPrefixSize":
                return ["@type": "fileDownloadedPrefixSize", "size": 0]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(fileId: 105, expectedSize: 0, mimeType: "video/mp4", client: mock, coordinator: coordinator)
        let sink = MockStreamDataSink(requestedOffset: 0, requestedLength: 0, requestsAllDataToEndOfResource: true)

        await loader.handle(sink: sink)

        XCTAssertNil(sink.finishError)
        XCTAssertEqual(sink.contentLength, Int64(sample.count))
        XCTAssertEqual(sink.receivedData, sample)
        loader.cancelAll()
    }

    func testStreamZeroSizeFileFailsInsteadOfReturningEmptySuccess() async throws {
        let emptyURL = try makeTempFile(data: Data())
        defer { try? FileManager.default.removeItem(at: emptyURL) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            switch req["@type"] as? String {
            case "getFile", "downloadFile":
                return [
                    "@type": "file",
                    "id": 106,
                    "size": 0,
                    "expected_size": 0,
                    "local": ["path": emptyURL.path, "downloaded_size": 0, "is_downloading_completed": true]
                ]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(fileId: 106, expectedSize: 0, mimeType: "video/mp4", client: mock, coordinator: coordinator)
        let sink = MockStreamDataSink(requestedOffset: 0, requestedLength: 0, requestsAllDataToEndOfResource: true)

        await loader.handle(sink: sink)

        XCTAssertNotNil(sink.finishError)
        XCTAssertEqual(sink.finishCount, 1)
        XCTAssertTrue(sink.receivedData.isEmpty)
        loader.cancelAll()
    }

    func testStreamFailedTDLibRequestSurfacesError() async {
        let mock = MockTDLibClient()
        mock.handler = { _ in
            ["@type": "error", "code": 404, "message": "File not found"]
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(fileId: 107, expectedSize: 0, mimeType: "video/mp4", client: mock, coordinator: coordinator)
        let sink = MockStreamDataSink(requestedOffset: 0, requestedLength: 1024)

        await loader.handle(sink: sink)

        XCTAssertNotNil(sink.finishError)
        XCTAssertEqual(sink.finishCount, 1)
        loader.cancelAll()
    }

    func testStreamCancellationAndReplacementIsolation() async throws {
        let sample = makePatternData(count: 2048)
        let tempURL = try makeTempFile(data: sample)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let mock = MockTDLibClient()
        mock.autoDispatch = false // Hold requests open until explicitly cancelled or replaced.

        let coordinator = TelegramTdLibGuard(client: mock)
        let loaderA = TelegramStreamResourceLoader(fileId: 108, expectedSize: 0, mimeType: "video/mp4", client: mock, coordinator: coordinator)
        let sinkA = MockStreamDataSink(requestedOffset: 0, requestedLength: 1024)
        let keyA = ObjectIdentifier(sinkA)

        let taskA = Task {
            await loaderA.handle(sink: sinkA, requestKey: keyA)
        }
        try await Task.sleep(nanoseconds: 50_000_000)

        // Replace with loaderB on the same fileId, then cancel loaderA.
        let loaderB = TelegramStreamResourceLoader(fileId: 108, expectedSize: Int64(sample.count), mimeType: "video/mp4", client: mock, coordinator: coordinator)
        loaderA.cancelAll(cancelIfUnused: true)
        await taskA.value

        // Cancelling loaderA while loaderB holds a consumer MUST NOT cancel the underlying TDLib file!
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 108), 1)
        XCTAssertTrue(mock.cancelDownloadFileIds.isEmpty)
        XCTAssertEqual(sinkA.finishCount, 0)

        // Release loaderB and verify clean coordinator teardown.
        loaderB.cancelAll(cancelIfUnused: true)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 108), 0)
    }

    func testStreamBoundedSliceMemoryForLargeFile() async throws {
        let totalBytes = 1_536_000 // 1.5 MB (> 5 slices of 256 KB)
        let sample = makePatternData(count: totalBytes)
        let tempURL = try makeTempFile(data: sample)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            switch req["@type"] as? String {
            case "getFile", "downloadFile":
                return [
                    "@type": "file",
                    "id": 109,
                    "size": totalBytes,
                    "expected_size": totalBytes,
                    "local": ["path": tempURL.path, "downloaded_size": totalBytes, "is_downloading_completed": true]
                ]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(fileId: 109, expectedSize: Int64(totalBytes), mimeType: "video/mp4", client: mock, coordinator: coordinator)
        let sink = MockStreamDataSink(requestedOffset: 0, requestedLength: 0, requestsAllDataToEndOfResource: true)

        await loader.handle(sink: sink)

        XCTAssertNil(sink.finishError)
        XCTAssertEqual(sink.receivedData, sample)
        XCTAssertTrue(sink.chunkSizes.allSatisfy { $0 <= Int(TelegramStreamResourceLoader.readSliceSize) })
        XCTAssertGreaterThanOrEqual(sink.chunkSizes.count, 6)
        loader.cancelAll()
    }

    // MARK: 3. Central TDLib Transfer Coordinator Tests

    func testCoordinatorSharedConsumersPromotePriorityAndPreserveTransfer() {
        let mock = MockTDLibClient()
        let coordinator = TelegramTdLibGuard(client: mock)

        let dlTicket = coordinator.registerConsumer(fileId: 201, role: .download, owner: "dl")
        coordinator.markTransferDispatched(fileId: 201, generation: dlTicket.generation)
        XCTAssertEqual(coordinator.activePriority(fileId: 201), TDLibTransferRole.download.rawValue)

        let streamTicket = coordinator.registerConsumer(fileId: 201, role: .stream, owner: "stream")
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 201), 2)
        XCTAssertEqual(coordinator.activePriority(fileId: 201), TDLibTransferRole.stream.rawValue)

        // Releasing stream keeps download alive with NO cancelDownloadFile!
        let cancelledOnFirst = coordinator.releaseConsumer(streamTicket, cancelIfUnused: true, client: mock)
        XCTAssertFalse(cancelledOnFirst)
        XCTAssertTrue(mock.cancelDownloadFileIds.isEmpty)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 201), 1)
        XCTAssertEqual(coordinator.activePriority(fileId: 201), TDLibTransferRole.download.rawValue)

        // Releasing final consumer sends cancelDownloadFile and drops record.
        let cancelledOnLast = coordinator.releaseConsumer(dlTicket, cancelIfUnused: true, client: mock)
        XCTAssertTrue(cancelledOnLast)
        XCTAssertEqual(mock.cancelDownloadFileIds, [201])
        XCTAssertEqual(coordinator.activeTransferCount(), 0)
    }

    func testCoordinatorCompletedTransferDoesNotSendCancelDownloadFile() {
        let mock = MockTDLibClient()
        let coordinator = TelegramTdLibGuard(client: mock)

        let ticket = coordinator.registerConsumer(fileId: 202, role: .pdf, owner: "pdf")
        coordinator.markTransferDispatched(fileId: 202, generation: ticket.generation)
        coordinator.recordTransferUpdate([
            "id": 202,
            "size": 500,
            "expected_size": 500,
            "local": ["path": "/tmp/fake.pdf", "downloaded_size": 500, "is_downloading_completed": true]
        ])

        let cancelled = coordinator.releaseConsumer(ticket, cancelIfUnused: true, client: mock)
        XCTAssertFalse(cancelled)
        XCTAssertTrue(mock.cancelDownloadFileIds.isEmpty)
    }

    func testCoordinatorFloodWaitBlocksAndResumesScheduling() {
        let mock = MockTDLibClient()
        let coordinator = TelegramTdLibGuard(client: mock)

        var dispatched = false
        let ticket = coordinator.registerConsumer(fileId: 203, role: .download, owner: "dl")

        coordinator.setFloodWait(seconds: 5)
        coordinator.scheduleTransferOperation(ticket: ticket, client: mock) { _ in
            dispatched = true
        }
        XCTAssertFalse(dispatched)
        XCTAssertEqual(coordinator.queuedOperationCount(), 1)

        // Clearing flood wait immediately pumps the queued operation.
        coordinator.setFloodWait(seconds: 0)
        XCTAssertTrue(dispatched)
        XCTAssertEqual(coordinator.queuedOperationCount(), 0)
        _ = coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: mock)
    }

    func testCoordinatorPriorityAndSlotReleaseOnFailure() {
        let mock = MockTDLibClient()
        let coordinator = TelegramTdLibGuard(client: mock, maxConcurrentDownloads: 1)

        var order: [Int] = []
        let t1 = coordinator.registerConsumer(fileId: 301, role: .download, owner: "dl1")
        let t2 = coordinator.registerConsumer(fileId: 302, role: .download, owner: "dl2")
        let s1 = coordinator.registerConsumer(fileId: 303, role: .stream, owner: "stream")

        coordinator.scheduleTransferOperation(ticket: t1, client: mock) { _ in order.append(301) }
        coordinator.scheduleTransferOperation(ticket: t2, client: mock) { _ in order.append(302) }
        // Stream has its own reserved foreground slot so downloads never block playback.
        coordinator.scheduleTransferOperation(ticket: s1, client: mock) { _ in order.append(303) }

        XCTAssertEqual(order, [301, 303])
        XCTAssertEqual(coordinator.queuedOperationCount(), 1)

        // Failing t1 releases the download slot and lets t2 progress.
        coordinator.recordTransferFailure(fileId: 301, generation: t1.generation, code: 500, message: "Server error")
        XCTAssertEqual(order, [301, 303, 302])
        XCTAssertEqual(coordinator.queuedOperationCount(), 0)

        _ = coordinator.releaseConsumer(t1, cancelIfUnused: false, client: mock)
        _ = coordinator.releaseConsumer(t2, cancelIfUnused: false, client: mock)
        _ = coordinator.releaseConsumer(s1, cancelIfUnused: false, client: mock)
    }

    // MARK: 4. DownloadStore State Machine & Generation Isolation

    @MainActor
    func testDownloadCancelThenImmediateRetryUsesNewGeneration() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("dl_retry_\(UUID().uuidString)", isDirectory: true)
        let sourceData = makePatternData(count: 1024)
        let sourceURL = try makeTempFile(data: sourceData)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: sourceURL)
        }

        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)
        let store = DownloadStore(baseDirectory: tempDir, client: mock, coordinator: coordinator, isClientReady: { true }, observeUpdates: false)

        let lec = makeLecture(stableId: "1:1:100", fileId: 6001, size: Int64(sourceData.count))
        store.downloadLecture(lec)
        try await Task.sleep(nanoseconds: 50_000_000)

        let firstReq = try XCTUnwrap(mock.requests(ofType: "downloadFile").first)
        store.cancelDownload(stableId: lec.stableId)
        XCTAssertTrue(store.activeDownloads.isEmpty)

        // Immediate retry registers a fresh generation.
        store.downloadLecture(lec)
        try await Task.sleep(nanoseconds: 50_000_000)

        // Stale completion from attempt 1 must NOT finalize attempt 2.
        firstReq.completion([
            "@type": "file",
            "id": 6001,
            "size": sourceData.count,
            "expected_size": sourceData.count,
            "local": ["path": sourceURL.path, "downloaded_size": sourceData.count, "is_downloading_completed": true]
        ])
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(store.downloadedLectures.isEmpty)

        // Completion from attempt 2 succeeds cleanly.
        let secondReq = try XCTUnwrap(mock.requests(ofType: "downloadFile").last)
        secondReq.completion([
            "@type": "file",
            "id": 6001,
            "size": sourceData.count,
            "expected_size": sourceData.count,
            "local": ["path": sourceURL.path, "downloaded_size": sourceData.count, "is_downloading_completed": true]
        ])
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(store.downloadedLectures.count, 1)
        XCTAssertTrue(store.activeDownloads.isEmpty)
    }

    @MainActor
    func testDownloadPauseThenResumeAndSharedStreamProtection() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("dl_pause_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)
        let store = DownloadStore(baseDirectory: tempDir, client: mock, coordinator: coordinator, isClientReady: { true }, observeUpdates: false)

        // Stream consumer holds the same fileId.
        let streamTicket = coordinator.registerConsumer(fileId: 6002, role: .stream, owner: "stream")

        let lec = makeLecture(stableId: "1:1:102", fileId: 6002, size: 2048)
        store.downloadLecture(lec)
        try await Task.sleep(nanoseconds: 50_000_000)

        store.pauseDownload(stableId: lec.stableId)
        XCTAssertEqual(store.activeDownloads[lec.stableId]?.status, .paused)
        // Must NOT send cancelDownloadFile because stream still owns fileId 6002!
        XCTAssertTrue(mock.cancelDownloadFileIds.isEmpty)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 6002), 1)

        // Resume re-dispatches cleanly.
        store.resumeDownload(stableId: lec.stableId)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(store.activeDownloads[lec.stableId]?.status, .downloading)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 6002), 2)

        _ = coordinator.releaseConsumer(streamTicket, cancelIfUnused: false, client: mock)
        store.cancelDownload(stableId: lec.stableId)
        XCTAssertEqual(mock.cancelDownloadFileIds, [6002])
    }

    @MainActor
    func testDownloadQueueRecoveryDuplicatePreventionAndCorruptQueueError() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("dl_test_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)
        let store1 = DownloadStore(baseDirectory: tempDir, client: mock, coordinator: coordinator, isClientReady: { false }, observeUpdates: false)

        let lec1 = makeLecture(stableId: "1:1:100", fileId: 5001)
        let lec1Dup = makeLecture(stableId: "1:2:101", fileId: 5001)

        store1.downloadLecture(lec1)
        store1.downloadLecture(lec1)
        store1.downloadLecture(lec1Dup)
        XCTAssertEqual(store1.activeDownloads.count, 1)

        // Relaunch recovery keeps the entry.
        let store2 = DownloadStore(baseDirectory: tempDir, client: mock, coordinator: coordinator, isClientReady: { false }, observeUpdates: false)
        XCTAssertEqual(store2.activeDownloads.count, 1)
        XCTAssertEqual(store2.activeDownloads["1:1:100"]?.fileId, 5001)

        // Late update after cancellation does nothing.
        store2.cancelDownload(stableId: "1:1:100")
        store2.processFileObject([
            "id": 5001,
            "size": 1024,
            "local": ["path": "/tmp/nonexistent.mp4", "downloaded_size": 1024, "is_downloading_completed": true]
        ])
        XCTAssertTrue(store2.activeDownloads.isEmpty)
        XCTAssertTrue(store2.downloadedLectures.isEmpty)

        // Corrupt download_queue.json surfaces lastPersistenceError instead of silently ignoring.
        try Data("{corrupt json".utf8).write(to: tempDir.appendingPathComponent("download_queue.json"))
        let storeCorrupt = DownloadStore(baseDirectory: tempDir, client: mock, coordinator: coordinator, isClientReady: { false }, observeUpdates: false)
        XCTAssertNotNil(storeCorrupt.lastPersistenceError)
    }

    // MARK: 5. PDF Transfer Lifecycle & Multi-Consumer Tests

    @MainActor
    func testPDFOpenCloseCancelsWhenSoleConsumerAndReopenIgnoresLateCallback() async throws {
        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)
        let pdf = PDFTransferController(client: mock, coordinator: coordinator)

        pdf.load(fileId: 7001)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 7001), 1)
        let firstReq = try XCTUnwrap(mock.requests(ofType: "downloadFile").first)

        // Dismiss cancels underlying transfer because PDF is the sole consumer.
        pdf.cancel()
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 7001), 0)
        XCTAssertEqual(mock.cancelDownloadFileIds, [7001])

        // Reopen same PDF; late error from session 1 must NOT mutate session 2.
        pdf.load(fileId: 7001)
        try await Task.sleep(nanoseconds: 50_000_000)
        firstReq.completion(["@type": "error", "code": 500, "message": "Stale error"])
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertNil(pdf.errorMessage)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 7001), 1)
        pdf.cancel()
    }

    @MainActor
    func testPDFClosePreservesTransferWhenDownloadConsumerRemains() async throws {
        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)
        let dlTicket = coordinator.registerConsumer(fileId: 7002, role: .download, owner: "dl")

        let pdf = PDFTransferController(client: mock, coordinator: coordinator)
        pdf.load(fileId: 7002)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 7002), 2)

        pdf.cancel()
        XCTAssertTrue(mock.cancelDownloadFileIds.isEmpty)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 7002), 1)

        _ = coordinator.releaseConsumer(dlTicket, cancelIfUnused: false, client: mock)
    }

    // MARK: 6. Player State Machine & Helpers

    @MainActor
    func testPlayerStateMachineAndStaleObserverProtection() {
        let pm = PlayerManager.shared
        pm.closeCompletely()
        XCTAssertEqual(pm.playbackState, .idle)
        XCTAssertFalse(pm.isPlaying)

        let stalePlayer = AVPlayer()
        pm.syncStateFromPlayer(stalePlayer)
        XCTAssertEqual(pm.playbackState, .idle)
        XCTAssertFalse(pm.isPlaying)
    }

    func testPlayerTimelineMathClampsTapAndDragCoordinates() {
        XCTAssertEqual(PlayerTimelineMath.seconds(atLocationX: 0, width: 100, duration: 120), 0, accuracy: 0.001)
        XCTAssertEqual(PlayerTimelineMath.seconds(atLocationX: 50, width: 100, duration: 120), 60, accuracy: 0.001)
        XCTAssertEqual(PlayerTimelineMath.seconds(atLocationX: 150, width: 100, duration: 120), 120, accuracy: 0.001)
        XCTAssertEqual(PlayerTimelineMath.seconds(atLocationX: -20, width: 100, duration: 120), 0, accuracy: 0.001)
        XCTAssertEqual(PlayerTimelineMath.seconds(atLocationX: 50, width: 0, duration: 120), 0, accuracy: 0.001)
        XCTAssertEqual(PlayerTimelineMath.fraction(forSeconds: 150, duration: 100), 1, accuracy: 0.001)
        XCTAssertEqual(PlayerTimelineMath.fraction(forSeconds: -5, duration: 100), 0, accuracy: 0.001)
    }

    func testStreamContentTypeResolution() {
        XCTAssertEqual(
            TelegramStreamResourceLoader.resolveContentType(mimeType: "application/octet-stream", fileName: "cardiology_01.mp4"),
            UTType.mpeg4Movie.identifier
        )
        XCTAssertEqual(
            TelegramStreamResourceLoader.resolveContentType(mimeType: "video/*", fileName: "surgery_02.mov"),
            UTType.quickTimeMovie.identifier
        )
        XCTAssertEqual(
            TelegramStreamResourceLoader.resolveContentType(mimeType: "application/octet-stream", fileName: "lecture_file"),
            UTType.mpeg4Movie.identifier
        )
    }

    func testFloodWaitParsing() {
        XCTAssertEqual(TelegramTdLibGuard.parseFloodWaitSeconds(code: 429, message: "Too Many Requests: retry after 17"), 17)
        XCTAssertEqual(TelegramTdLibGuard.parseFloodWaitSeconds(code: 429, message: "FLOOD_WAIT_42"), 42)
        XCTAssertEqual(TelegramTdLibGuard.parseFloodWaitSeconds(code: 429, message: "TOO_MANY_REQUESTS"), 15)
        XCTAssertNil(TelegramTdLibGuard.parseFloodWaitSeconds(code: 404, message: "File not found"))
    }

    // MARK: 7. Single-Dispatch 3-Consumer Sharing, Continuation, PDF Switch & 0-Byte Integrity

    @MainActor
    func testThreeConsumersShareOneTransferAndOneDownloadDispatch() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("dl_three_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)

        // 1. Stream consumer attaches and claims the single underlying downloadFile dispatch.
        let streamTicket = coordinator.registerConsumer(fileId: 9001, role: .stream, owner: "stream")
        let firstGen = streamTicket.generation
        XCTAssertTrue(coordinator.claimDownloadDispatch(ticket: streamTicket, offset: 0, limit: 1024 * 1024, priority: TelegramTdLibGuard.priorityStream))
        _ = mock.sendRequest(["@type": "downloadFile", "file_id": 9001, "offset": 0, "limit": 1024 * 1024, "priority": 32], timeoutSeconds: 10) { _ in }

        // 2. PDF consumer attaches to the same fileId — must NOT dispatch a second downloadFile.
        let pdf = PDFTransferController(client: mock, coordinator: coordinator)
        pdf.load(fileId: 9001)
        try await Task.sleep(nanoseconds: 50_000_000)

        // 3. Offline download consumer attaches to the same fileId — must NOT dispatch a third downloadFile.
        let store = DownloadStore(baseDirectory: tempDir, client: mock, coordinator: coordinator, isClientReady: { true }, observeUpdates: false)
        let lec = makeLecture(stableId: "9:9:9001", fileId: 9001, size: 2048)
        store.downloadLecture(lec)
        try await Task.sleep(nanoseconds: 50_000_000)

        // All three share ONE record and ONE underlying downloadFile dispatch.
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 9001), 3)
        XCTAssertEqual(mock.countRequests(ofType: "downloadFile"), 1)

        // Releasing PDF keeps transfer alive (no cancelDownloadFile).
        pdf.cancel()
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 9001), 2)
        XCTAssertTrue(mock.cancelDownloadFileIds.isEmpty)

        // Releasing download keeps transfer alive (no cancelDownloadFile).
        store.cancelDownload(stableId: lec.stableId)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 9001), 1)
        XCTAssertTrue(mock.cancelDownloadFileIds.isEmpty)

        // Releasing final consumer (stream) sends cancelDownloadFile exactly once.
        let cancelled = coordinator.releaseConsumer(streamTicket, cancelIfUnused: true, client: mock)
        XCTAssertTrue(cancelled)
        XCTAssertEqual(mock.cancelDownloadFileIds, [9001])
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 9001), 0)

        // Subsequent request gets a strictly newer generation (cannot attach to cancelled gen).
        let newTicket = coordinator.registerConsumer(fileId: 9001, role: .stream, owner: "stream-new")
        XCTAssertGreaterThan(newTicket.generation, firstGen)
        _ = coordinator.releaseConsumer(newTicket, cancelIfUnused: false, client: mock)
    }

    @MainActor
    func testPartialStreamDeparturePromotesRemainingDownloadConsumer() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("dl_promote_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)

        let streamTicket = coordinator.registerConsumer(fileId: 9002, role: .stream, owner: "stream")
        XCTAssertTrue(coordinator.claimDownloadDispatch(ticket: streamTicket, offset: 0, limit: 1024, priority: 32))
        _ = mock.sendRequest(["@type": "downloadFile", "file_id": 9002, "offset": 0, "limit": 1024, "priority": 32], timeoutSeconds: 10) { _ in }

        let store = DownloadStore(baseDirectory: tempDir, client: mock, coordinator: coordinator, isClientReady: { true }, observeUpdates: false)
        store.downloadLecture(makeLecture(stableId: "9:9:9002", fileId: 9002, size: 4096))
        try await Task.sleep(nanoseconds: 50_000_000)

        // Still only 1 dispatch while both are attached.
        XCTAssertEqual(mock.countRequests(ofType: "downloadFile"), 1)

        // Departing partial stream triggers full-file continuation for the remaining download.
        let cancelled = coordinator.releaseConsumer(streamTicket, cancelIfUnused: true, client: mock)
        XCTAssertFalse(cancelled)
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(mock.countRequests(ofType: "downloadFile"), 2)
        let lastReq = try XCTUnwrap(mock.lastRequest(ofType: "downloadFile"))
        XCTAssertEqual((lastReq.payload["offset"] as? NSNumber)?.int64Value, 0)
        XCTAssertEqual((lastReq.payload["limit"] as? NSNumber)?.int64Value, 0)
        store.cancelDownload(stableId: "9:9:9002")
    }

    @MainActor
    func testPDFSwitchClearsPreviousDocumentAndIgnoresStaleUpdate() async throws {
        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)
        let pdf = PDFTransferController(client: mock, coordinator: coordinator)

        // Create a minimal valid single-page PDF on disk.
        let pdfURL = FileManager.default.temporaryDirectory.appendingPathComponent("valid_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: pdfURL) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        try renderer.pdfData { ctx in
            ctx.beginPage()
        }.write(to: pdfURL)

        pdf.load(fileId: 0, localFilePath: pdfURL.path)
        XCTAssertNotNil(pdf.document)
        XCTAssertEqual(pdf.totalPages, 1)

        // Switching to a remote PDF must clear the old document immediately.
        pdf.load(fileId: 9003)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(pdf.document)
        XCTAssertEqual(pdf.totalPages, 0)
        XCTAssertEqual(pdf.resolvedPath, "")

        // A stale update for another fileId must not populate the new PDF.
        pdf.handleFileUpdate([
            "id": 9999,
            "size": 100,
            "local": ["path": pdfURL.path, "downloaded_size": 100, "is_downloading_completed": true]
        ], sessionId: UUID(), fileId: 9999)
        XCTAssertNil(pdf.document)
        pdf.cancel()
    }

    @MainActor
    func testDownloadLoadRejectsZeroByteTruncatedFile() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("dl_zero_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let emptyFile = tempDir.appendingPathComponent("truncated.mp4")
        try Data().write(to: emptyFile)

        let truncatedRecord: [String: Any] = [
            "lectures": [[
                "fileId": "1:1:777",
                "name": "Truncated Lecture",
                "localPath": emptyFile.path,
                "downloadId": 777,
                "downloadedAt": 1700000000000
            ]],
            "pdfs": []
        ]
        let metaData = try JSONSerialization.data(withJSONObject: truncatedRecord)
        try metaData.write(to: tempDir.appendingPathComponent("downloads.json"))

        let mock = MockTDLibClient()
        let coordinator = TelegramTdLibGuard(client: mock)
        let store = DownloadStore(baseDirectory: tempDir, client: mock, coordinator: coordinator, isClientReady: { false }, observeUpdates: false)
        XCTAssertTrue(store.downloadedLectures.isEmpty)
        XCTAssertNil(store.localLecturePath(for: "1:1:777"))
    }

    // MARK: - Playback Timeout, Stale File ID & Retry Regression Tests

    func testStreamDelayedResponseSucceedsAndDeliversFirstBytes() async throws {
        let payload = makePatternData(count: 16_384)
        let tempURL = try makeTempFile(data: payload)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(
            fileId: 6001,
            expectedSize: Int64(payload.count),
            mimeType: "video/mp4",
            fileName: "delayed.mp4",
            client: mock,
            coordinator: coordinator
        )
        let sink = MockStreamDataSink(requestedOffset: 0, requestedLength: 8_192)
        let handleTask = Task { await loader.handle(sink: sink) }

        // First satisfy getFile metadata (incomplete file) so downloadFile is dispatched.
        try await waitFor(timeout: 2.0) { mock.countRequests(ofType: "getFile") == 1 }
        try await Task.sleep(nanoseconds: 50_000_000)
        mock.lastRequest(ofType: "getFile")?.completion([
            "@type": "file",
            "id": 6001,
            "size": payload.count,
            "local": [
                "path": tempURL.path,
                "downloaded_size": 0,
                "is_downloading_completed": false
            ]
        ])

        // Deliver delayed downloadFile response (still partial so prefix RPC is exercised).
        try await waitFor(timeout: 2.0) { mock.countRequests(ofType: "downloadFile") == 1 }
        try await Task.sleep(nanoseconds: 120_000_000)
        mock.lastRequest(ofType: "downloadFile")?.completion([
            "@type": "file",
            "id": 6001,
            "size": payload.count,
            "local": [
                "path": tempURL.path,
                "downloaded_size": payload.count,
                "is_downloading_completed": false
            ]
        ])

        // Deliver delayed prefix response.
        try await waitFor(timeout: 2.0) { mock.countRequests(ofType: "getFileDownloadedPrefixSize") >= 1 }
        try await Task.sleep(nanoseconds: 80_000_000)
        mock.lastRequest(ofType: "getFileDownloadedPrefixSize")?.completion([
            "@type": "count",
            "count": payload.count,
            "size": payload.count
        ])

        await handleTask.value
        XCTAssertEqual(sink.finishCount, 1)
        XCTAssertNil(sink.finishError)
        XCTAssertEqual(sink.receivedData, payload.subdata(in: 0..<8_192))
        loader.cancelAll()
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 6001), 0)
    }

    func testStreamStaleFileIdRefreshesViaGetMessage() async throws {
        let payload = makePatternData(count: 16_384)
        let tempURL = try makeTempFile(data: payload)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            let type = req["@type"] as? String ?? ""
            switch type {
            case "getFile":
                let fid = (req["file_id"] as? NSNumber)?.intValue ?? 0
                if fid == 6100 {
                    return ["@type": "error", "code": 404, "message": "FILE_REFERENCE_EXPIRED"]
                }
                return [
                    "@type": "file",
                    "id": 6101,
                    "size": payload.count,
                    "local": [
                        "path": tempURL.path,
                        "downloaded_size": payload.count,
                        "is_downloading_completed": true
                    ]
                ]
            case "getMessage":
                return [
                    "@type": "message",
                    "content": [
                        "@type": "messageVideo",
                        "video": [
                            "video": [
                                "id": 6101,
                                "size": payload.count,
                                "local": [
                                    "path": tempURL.path,
                                    "downloaded_size": payload.count,
                                    "is_downloading_completed": true
                                ]
                            ]
                        ]
                    ]
                ]
            case "downloadFile":
                let fid = (req["file_id"] as? NSNumber)?.intValue ?? 0
                if fid == 6100 {
                    return ["@type": "error", "code": 404, "message": "FILE_REFERENCE_EXPIRED"]
                }
                return [
                    "@type": "file",
                    "id": 6101,
                    "size": payload.count,
                    "local": [
                        "path": tempURL.path,
                        "downloaded_size": payload.count,
                        "is_downloading_completed": true
                    ]
                ]
            case "getFileDownloadedPrefixSize":
                return ["@type": "count", "size": payload.count]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(
            fileId: 6100,
            expectedSize: Int64(payload.count),
            mimeType: "video/mp4",
            fileName: "stale.mp4",
            chatId: -100123,
            messageId: 777,
            client: mock,
            coordinator: coordinator
        )
        let sink = MockStreamDataSink(requestedOffset: 0, requestedLength: 4_096)
        await loader.handle(sink: sink)

        XCTAssertEqual(mock.countRequests(ofType: "getMessage"), 1)
        XCTAssertEqual(sink.finishCount, 1)
        XCTAssertNil(sink.finishError)
        XCTAssertEqual(sink.receivedData, payload.subdata(in: 0..<4_096))
        loader.cancelAll()
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 6100), 0)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 6101), 0)
    }

    func testStreamTimeoutErrorSurfacesCleanlyAndReleasesSlot() async throws {
        let mock = MockTDLibClient()
        mock.handler = { req in
            let type = req["@type"] as? String ?? ""
            switch type {
            case "getFile":
                return [
                    "@type": "file",
                    "id": 6150,
                    "size": 65_536,
                    "local": ["path": "", "downloaded_size": 0, "is_downloading_completed": false]
                ]
            case "downloadFile":
                return ["@type": "error", "code": 408, "message": "Request timed out."]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let loader = TelegramStreamResourceLoader(
            fileId: 6150,
            expectedSize: 65_536,
            mimeType: "video/mp4",
            fileName: "timeout.mp4",
            client: mock,
            coordinator: coordinator
        )
        let sink = MockStreamDataSink(requestedOffset: 0, requestedLength: 4_096)
        await loader.handle(sink: sink)

        XCTAssertEqual(sink.finishCount, 1)
        if case let TelegramLibraryError.tdlibError(code, _)? = sink.finishError {
            XCTAssertEqual(code, 408)
        } else {
            XCTFail("Expected TDLib 408 timeout error, got \(String(describing: sink.finishError))")
        }
        loader.cancelAll()
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 6150), 0)
    }

    func testStreamFailedWindowCanBeRetriedWithoutHanging() {
        let mock = MockTDLibClient()
        let coordinator = TelegramTdLibGuard(client: mock)
        let ticket = coordinator.registerConsumer(fileId: 6175, role: .stream, owner: "s1")

        XCTAssertTrue(coordinator.claimDownloadDispatch(ticket: ticket, offset: 0, limit: 262_144))
        // While active, duplicate claim is suppressed.
        XCTAssertFalse(coordinator.claimDownloadDispatch(ticket: ticket, offset: 0, limit: 262_144))
        // Releasing the failed window permits a clean retry on the exact same range.
        coordinator.releaseFailedDownloadRange(ticket: ticket, offset: 0, limit: 262_144)
        XCTAssertTrue(coordinator.claimDownloadDispatch(ticket: ticket, offset: 0, limit: 262_144))

        // Full-file download claims must never be cleared by sparse-range release.
        let fullTicket = coordinator.registerConsumer(fileId: 6176, role: .download, owner: "d1")
        XCTAssertTrue(coordinator.claimDownloadDispatch(ticket: fullTicket, offset: 0, limit: 0))
        coordinator.releaseFailedDownloadRange(ticket: fullTicket, offset: 0, limit: 262_144)
        XCTAssertFalse(coordinator.claimDownloadDispatch(ticket: fullTicket, offset: 0, limit: 262_144))

        _ = coordinator.releaseConsumer(ticket, cancelIfUnused: false, client: mock)
        _ = coordinator.releaseConsumer(fullTicket, cancelIfUnused: false, client: mock)
    }

    func testStreamRetryCreatesCleanSession() async throws {
        let payloadA = makePatternData(count: 8_192)
        let payloadB = Data(repeating: 0xAB, count: 8_192)
        let fileA = try makeTempFile(data: payloadA)
        let fileB = try makeTempFile(data: payloadB)
        defer {
            try? FileManager.default.removeItem(at: fileA)
            try? FileManager.default.removeItem(at: fileB)
        }

        let mock = MockTDLibClient()
        mock.autoDispatch = false
        let coordinator = TelegramTdLibGuard(client: mock)

        let loaderA = TelegramStreamResourceLoader(
            fileId: 6200,
            expectedSize: Int64(payloadA.count),
            mimeType: "video/mp4",
            fileName: "a.mp4",
            client: mock,
            coordinator: coordinator
        )
        let sinkA = MockStreamDataSink(requestedOffset: 0, requestedLength: 4_096)
        let taskA = Task { await loaderA.handle(sink: sinkA) }
        try await waitFor(timeout: 2.0) { mock.countRequests(ofType: "getFile") == 1 }
        mock.lastRequest(ofType: "getFile")?.completion([
            "@type": "file",
            "id": 6200,
            "size": payloadA.count,
            "local": ["path": fileA.path, "downloaded_size": 0, "is_downloading_completed": false]
        ])
        try await waitFor(timeout: 2.0) { mock.countRequests(ofType: "downloadFile") == 1 }
        let staleDownloadReq = mock.lastRequest(ofType: "downloadFile")

        // Retry / switch replaces loaderA with a clean loaderB.
        loaderA.cancelAll()
        sinkA.cancel()
        await taskA.value

        let loaderB = TelegramStreamResourceLoader(
            fileId: 6201,
            expectedSize: Int64(payloadB.count),
            mimeType: "video/mp4",
            fileName: "b.mp4",
            client: mock,
            coordinator: coordinator
        )
        let sinkB = MockStreamDataSink(requestedOffset: 0, requestedLength: 4_096)
        let taskB = Task { await loaderB.handle(sink: sinkB) }
        try await waitFor(timeout: 2.0) { mock.countRequests(ofType: "getFile") == 2 }
        mock.lastRequest(ofType: "getFile")?.completion([
            "@type": "file",
            "id": 6201,
            "size": payloadB.count,
            "local": ["path": fileB.path, "downloaded_size": 0, "is_downloading_completed": false]
        ])
        try await waitFor(timeout: 2.0) { mock.countRequests(ofType: "downloadFile") == 2 }

        // Fire stale callback for loaderA while loaderB is active.
        staleDownloadReq?.completion([
            "@type": "file",
            "id": 6200,
            "size": payloadA.count,
            "local": ["path": fileA.path, "downloaded_size": payloadA.count, "is_downloading_completed": true]
        ])

        mock.lastRequest(ofType: "downloadFile")?.completion([
            "@type": "file",
            "id": 6201,
            "size": payloadB.count,
            "local": ["path": fileB.path, "downloaded_size": payloadB.count, "is_downloading_completed": true]
        ])

        await taskB.value
        XCTAssertTrue(sinkA.receivedData.isEmpty)
        XCTAssertEqual(sinkB.finishCount, 1)
        XCTAssertNil(sinkB.finishError)
        XCTAssertEqual(sinkB.receivedData, payloadB.subdata(in: 0..<4_096))
        loaderB.cancelAll()
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 6200), 0)
        XCTAssertEqual(coordinator.activeConsumerCount(fileId: 6201), 0)
    }

    // MARK: - Complete Telegram Source Discovery Regression Tests

    @MainActor
    func testDiscoveryLoadsMainArchiveAndCustomFoldersWithPaginationOver100() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("disc_full_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mainIds = Array(Int64(1)...Int64(120))
        let archiveIds: [Int64] = [10] + Array(Int64(121)...Int64(135)) // overlaps ID 10
        let folder10Ids: [Int64] = [5, 10, 121]
        let folder20Ids: [Int64] = []
        let folder30Ids: [Int64] = [122, 136] // adds chat 136 only in updateChatFolders folder

        var loadPageCalls: [String: Int] = [:]
        let lock = NSLock()
        let mock = MockTDLibClient()
        mock.handler = { req in
            let type = req["@type"] as? String ?? ""
            switch type {
            case "getChatFolders":
                return [
                    "@type": "chatFolders",
                    "chat_folders": [
                        ["id": 10, "name": ["text": ["text": "Pathology"]]],
                        ["id": 20, "title": "Empty Folder"]
                    ]
                ]
            case "loadChats":
                let list = req["chat_list"] as? [String: Any]
                let key = Self.chatListKey(list)
                lock.lock()
                let page = loadPageCalls[key, default: 0]
                loadPageCalls[key] = page + 1
                lock.unlock()
                let pagesNeeded: Int
                switch key {
                case "main": pagesNeeded = 2 // >100 chats requires 2 pages before 404
                case "archive": pagesNeeded = 1
                case "folder:10", "folder:30": pagesNeeded = 1
                default: pagesNeeded = 0
                }
                if page < pagesNeeded {
                    return ["@type": "ok"]
                }
                return ["@type": "error", "code": 404, "message": "Not Found"]
            case "getChats":
                let list = req["chat_list"] as? [String: Any]
                let limit = (req["limit"] as? NSNumber)?.intValue ?? 100
                let key = Self.chatListKey(list)
                let all: [Int64]
                switch key {
                case "main": all = mainIds
                case "archive": all = archiveIds
                case "folder:10": all = folder10Ids
                case "folder:20": all = folder20Ids
                case "folder:30": all = folder30Ids
                default: all = []
                }
                return ["@type": "chats", "chat_ids": Array(all.prefix(limit))]
            case "getChat":
                let cid = (req["chat_id"] as? NSNumber)?.int64Value ?? 0
                return [
                    "@type": "chat",
                    "id": cid,
                    "title": "Group \(cid)",
                    "type": [
                        "@type": "chatTypeSupergroup",
                        "supergroup_id": cid + 10_000,
                        "is_channel": false
                    ]
                ]
            case "getSupergroup":
                let sgid = (req["supergroup_id"] as? NSNumber)?.int64Value ?? 0
                return [
                    "@type": "supergroup",
                    "id": sgid,
                    "is_forum": sgid % 2 == 0,
                    "usernames": ["editable_username": "grp_\(sgid - 10_000)"]
                ]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock, minMetadataSpacingMs: 0)
        let repo = TelegramLibraryRepository(
            baseDirectory: tempDir,
            client: mock,
            coordinator: coordinator,
            foldersProvider: { [TelegramChatFolderInfo(id: 30, title: "Pharmacology")] }
        )

        await repo.refreshSources(forceRefresh: true)
        XCTAssertNil(repo.lastError)
        XCTAssertEqual(repo.folders.map(\.id).sorted(), [10, 20, 30])
        XCTAssertEqual(repo.sources.count, 136)

        let chat10 = repo.sources.first { $0.chatId == 10 }
        XCTAssertEqual(chat10?.inArchive, true)
        XCTAssertEqual(chat10?.folderIds, [10])
        XCTAssertEqual(chat10?.folderNames, ["Pathology"])

        let chat121 = repo.sources.first { $0.chatId == 121 }
        XCTAssertEqual(chat121?.inArchive, true)
        XCTAssertEqual(chat121?.folderIds, [10])

        let chat136 = repo.sources.first { $0.chatId == 136 }
        XCTAssertEqual(chat136?.inArchive, false)
        XCTAssertEqual(chat136?.folderIds, [30])
        XCTAssertEqual(chat136?.folderNames, ["Pharmacology"])

        // Non-force refresh should reuse supergroupCache (no additional getSupergroup RPCs).
        let supergroupCallsAfterFirst = mock.countRequests(ofType: "getSupergroup")
        XCTAssertEqual(supergroupCallsAfterFirst, 136)
        await repo.refreshSources(forceRefresh: false)
        XCTAssertEqual(mock.countRequests(ofType: "getSupergroup"), supergroupCallsAfterFirst)
    }

    @MainActor
    func testDiscoveryHandlesFolderFailureAndSingleChatFailure() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("disc_err_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            let type = req["@type"] as? String ?? ""
            switch type {
            case "getChatFolders":
                return [
                    "@type": "chatFolders",
                    "chat_folders": [["id": 99, "title": "Broken Folder"]]
                ]
            case "loadChats":
                return ["@type": "error", "code": 404, "message": "Not Found"]
            case "getChats":
                let key = Self.chatListKey(req["chat_list"] as? [String: Any])
                if key == "main" {
                    return ["@type": "chats", "chat_ids": [1, 2, 3]]
                } else if key == "folder:99" {
                    return ["@type": "error", "code": 400, "message": "Folder unavailable"]
                }
                return ["@type": "chats", "chat_ids": []]
            case "getChat":
                let cid = (req["chat_id"] as? NSNumber)?.int64Value ?? 0
                if cid == 2 {
                    return ["@type": "error", "code": 404, "message": "Chat deleted"]
                }
                return [
                    "@type": "chat",
                    "id": cid,
                    "title": "Valid \(cid)",
                    "type": ["@type": "chatTypeSupergroup", "supergroup_id": cid + 20_000, "is_channel": false]
                ]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock, minMetadataSpacingMs: 0)
        let repo = TelegramLibraryRepository(baseDirectory: tempDir, client: mock, coordinator: coordinator)
        await repo.refreshSources(forceRefresh: true)

        XCTAssertEqual(repo.sources.map(\.chatId).sorted(), [1, 3])
        XCTAssertTrue(repo.lastError?.contains("Broken Folder") == true)
    }

    @MainActor
    func testDiscoveryFloodWaitPreservesPreviousSources() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("disc_fw_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        var shouldFlood = false
        let lock = NSLock()
        let mock = MockTDLibClient()
        mock.handler = { req in
            let type = req["@type"] as? String ?? ""
            lock.lock()
            let floodNow = shouldFlood
            lock.unlock()
            switch type {
            case "getChatFolders":
                return [
                    "@type": "chatFolders",
                    "chat_folders": [["id": 10, "title": "Medicine"]]
                ]
            case "loadChats":
                return ["@type": "error", "code": 404, "message": "Not Found"]
            case "getChats":
                let key = Self.chatListKey(req["chat_list"] as? [String: Any])
                if key == "main" {
                    return ["@type": "chats", "chat_ids": [101, 102]]
                }
                return ["@type": "chats", "chat_ids": []]
            case "getChat":
                let cid = (req["chat_id"] as? NSNumber)?.int64Value ?? 0
                if floodNow && cid == 102 {
                    return ["@type": "error", "code": 429, "message": "Too Many Requests: retry after 10"]
                }
                return [
                    "@type": "chat",
                    "id": cid,
                    "title": "Source \(cid)",
                    "type": ["@type": "chatTypeSupergroup", "supergroup_id": cid + 20_000, "is_channel": false]
                ]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock, minMetadataSpacingMs: 0)
        let repo = TelegramLibraryRepository(baseDirectory: tempDir, client: mock, coordinator: coordinator)

        await repo.refreshSources(forceRefresh: true)
        XCTAssertEqual(repo.sources.map(\.chatId).sorted(), [101, 102])
        XCTAssertEqual(repo.folders.map(\.id), [10])
        XCTAssertNil(repo.lastError)

        // Second refresh hits FLOOD_WAIT partway through inspecting chats.
        lock.lock()
        shouldFlood = true
        lock.unlock()
        await repo.refreshSources(forceRefresh: true)

        XCTAssertEqual(repo.sources.map(\.chatId).sorted(), [101, 102])
        XCTAssertEqual(repo.folders.map(\.id), [10])
        XCTAssertNotNil(repo.lastError)
        XCTAssertTrue(repo.lastError?.contains("10") == true)
        coordinator.setFloodWait(seconds: 0)
    }

    @MainActor
    func testDiscoveryFiltersOutChannelsAndPrivateChats() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("disc_filter_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            let type = req["@type"] as? String ?? ""
            switch type {
            case "getChatFolders":
                return ["@type": "chatFolders", "chat_folders": []]
            case "loadChats":
                return ["@type": "error", "code": 404, "message": "Not Found"]
            case "getChats":
                let key = Self.chatListKey(req["chat_list"] as? [String: Any])
                if key == "main" {
                    return ["@type": "chats", "chat_ids": [1, 2, 3, 4]]
                }
                return ["@type": "chats", "chat_ids": []]
            case "getChat":
                let cid = (req["chat_id"] as? NSNumber)?.int64Value ?? 0
                switch cid {
                case 1:
                    return ["@type": "chat", "id": 1, "title": "Forum SG", "type": ["@type": "chatTypeSupergroup", "supergroup_id": 11, "is_channel": false]]
                case 2:
                    return ["@type": "chat", "id": 2, "title": "Channel", "type": ["@type": "chatTypeSupergroup", "supergroup_id": 12, "is_channel": true]]
                case 3:
                    return ["@type": "chat", "id": 3, "title": "Basic Group", "type": ["@type": "chatTypeBasicGroup"]]
                default:
                    return ["@type": "chat", "id": 4, "title": "Private", "type": ["@type": "chatTypePrivate"]]
                }
            case "getSupergroup":
                return ["@type": "supergroup", "id": 11, "is_forum": true]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock, minMetadataSpacingMs: 0)
        let repo = TelegramLibraryRepository(baseDirectory: tempDir, client: mock, coordinator: coordinator)
        await repo.refreshSources(forceRefresh: true)

        // Only non-channel supergroups are selectable; basic groups and private chats are excluded.
        XCTAssertEqual(repo.sources.map(\.chatId).sorted(), [1])
        XCTAssertEqual(repo.sources.first { $0.chatId == 1 }?.isForum, true)
    }

    func testChatFolderInfoParsesBothModernAndLegacySchemas() {
        let modern = TelegramLibraryRepository.parseChatFolderInfo([
            "id": 7,
            "name": ["text": ["text": "Anatomy"]]
        ])
        XCTAssertEqual(modern?.id, 7)
        XCTAssertEqual(modern?.title, "Anatomy")

        let legacy = TelegramLibraryRepository.parseChatFolderInfo([
            "id": 8,
            "title": "Physiology"
        ])
        XCTAssertEqual(legacy?.id, 8)
        XCTAssertEqual(legacy?.title, "Physiology")

        let fallback = TelegramLibraryRepository.parseChatFolderInfo([
            "id": 9,
            "title": "   "
        ])
        XCTAssertEqual(fallback?.id, 9)
        XCTAssertEqual(fallback?.title, "Folder 9")

        XCTAssertNil(TelegramLibraryRepository.parseChatFolderInfo(["title": "No ID"]))
    }

    @MainActor
    func testPDFStaleFileIdRefreshesViaGetMessage() async throws {
        let pdfURL = FileManager.default.temporaryDirectory.appendingPathComponent("pdf_stale_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: pdfURL) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        let pdfData = renderer.pdfData { ctx in
            ctx.beginPage()
        }
        try pdfData.write(to: pdfURL)

        let mock = MockTDLibClient()
        mock.handler = { req in
            let type = req["@type"] as? String ?? ""
            switch type {
            case "downloadFile":
                let fid = (req["file_id"] as? NSNumber)?.intValue ?? 0
                if fid == 9500 {
                    return ["@type": "error", "code": 404, "message": "FILE_REFERENCE_EXPIRED"]
                }
                return [
                    "@type": "file",
                    "id": 9501,
                    "size": pdfData.count,
                    "local": ["path": pdfURL.path, "downloaded_size": pdfData.count, "is_downloading_completed": true]
                ]
            case "getMessage":
                return [
                    "@type": "message",
                    "content": [
                        "@type": "messageDocument",
                        "document": [
                            "document": ["id": 9501]
                        ]
                    ]
                ]
            default:
                return ["@type": "ok"]
            }
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let pdf = PDFTransferController(client: mock, coordinator: coordinator)
        pdf.load(fileId: 9500, chatId: -10055, messageId: 123)

        try await waitFor(timeout: 2.0) { pdf.document != nil }
        XCTAssertEqual(mock.countRequests(ofType: "getMessage"), 1)
        XCTAssertEqual(pdf.totalPages, 1)
        XCTAssertNil(pdf.errorMessage)
        pdf.cancel()
    }

    @MainActor
    func testPDFFloodWaitTriggersGlobalCooldown() async throws {
        let mock = MockTDLibClient()
        mock.handler = { req in
            if (req["@type"] as? String) == "downloadFile" {
                return ["@type": "error", "code": 429, "message": "Too Many Requests: retry after 12"]
            }
            return ["@type": "ok"]
        }

        let coordinator = TelegramTdLibGuard(client: mock)
        let pdf = PDFTransferController(client: mock, coordinator: coordinator)
        pdf.load(fileId: 9550)

        try await waitFor(timeout: 2.0) { pdf.errorMessage != nil }
        XCTAssertTrue(coordinator.isFloodWaiting())
        XCTAssertTrue(pdf.errorMessage?.contains("12") == true)
        coordinator.setFloodWait(seconds: 0)
        pdf.cancel()
    }

    @MainActor
    func testTopicsNonForum400FallsBackToGeneralTopic() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("topic_fb_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let mock = MockTDLibClient()
        mock.handler = { req in
            if (req["@type"] as? String) == "getForumTopics" {
                return ["@type": "error", "code": 400, "message": "Chat is not a forum"]
            }
            return ["@type": "ok"]
        }

        let coordinator = TelegramTdLibGuard(client: mock, minMetadataSpacingMs: 0)
        let repo = TelegramLibraryRepository(baseDirectory: tempDir, client: mock, coordinator: coordinator)
        await repo.loadTopics(for: -10077, isForum: true, forceRefresh: true)

        XCTAssertNil(repo.lastError)
        XCTAssertEqual(repo.topicsByChat[-10077]?.count, 1)
        XCTAssertEqual(repo.topicsByChat[-10077]?.first?.topicId, 0)
        XCTAssertEqual(repo.topicsByChat[-10077]?.first?.name, "General")
    }

    @MainActor
    func testTopicContentDeduplicatesMessagesByMessageId() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("topic_dedup_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        func makeVideoMessage(id: Int64, fileId: Int) -> [String: Any] {
            [
                "id": id,
                "date": Int(id),
                "content": [
                    "@type": "messageVideo",
                    "caption": ["text": "Lecture \(id)"],
                    "video": [
                        "file_name": "lec_\(id).mp4",
                        "mime_type": "video/mp4",
                        "duration": 60,
                        "video": ["id": fileId, "size": 1024]
                    ]
                ]
            ]
        }

        let mock = MockTDLibClient()
        mock.handler = { req in
            if (req["@type"] as? String) == "getForumTopicHistory" {
                let fromId = (req["from_message_id"] as? NSNumber)?.int64Value ?? 0
                switch fromId {
                case 0:
                    return ["@type": "messages", "messages": [makeVideoMessage(id: 200, fileId: 1200), makeVideoMessage(id: 199, fileId: 1199)]]
                case 199:
                    return ["@type": "messages", "messages": [makeVideoMessage(id: 199, fileId: 1199), makeVideoMessage(id: 198, fileId: 1198)]]
                default:
                    return ["@type": "messages", "messages": []]
                }
            }
            return ["@type": "ok"]
        }

        let coordinator = TelegramTdLibGuard(client: mock, minMetadataSpacingMs: 0)
        let repo = TelegramLibraryRepository(baseDirectory: tempDir, client: mock, coordinator: coordinator)
        await repo.loadTopicContent(chatId: -10088, topicId: 5, subjectName: "Pathology", forceRefresh: true)

        XCTAssertNil(repo.lastError)
        XCTAssertEqual(repo.lecturesByTopic["-10088:5"]?.map(\.messageId), [198, 199, 200])
    }

    // MARK: - Private Test Helpers

    private static func chatListKey(_ list: [String: Any]?) -> String {
        guard let list, let type = list["@type"] as? String else { return "unknown" }
        switch type {
        case "chatListMain": return "main"
        case "chatListArchive": return "archive"
        case "chatListFolder":
            let fid = (list["chat_folder_id"] as? NSNumber)?.intValue ?? -1
            return "folder:\(fid)"
        default:
            return type
        }
    }

    private func waitFor(timeout: TimeInterval, condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for async test condition after \(timeout)s")
    }
}
