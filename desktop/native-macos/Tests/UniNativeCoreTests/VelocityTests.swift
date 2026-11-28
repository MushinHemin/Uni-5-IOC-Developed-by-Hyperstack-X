import Foundation
import Testing
import UniCacheCore
import UniMessageCore
@testable import UniNativeCore

struct VelocityTests {
    @Test
    func messageIndexMaintainsPositionsAcrossDuplicatePages() {
        var index = MessageIndex<String>()
        index.reset(capacity: 2)
        let m2 = index.append("m2")
        let m3 = index.append("m3")
        let duplicate = index.append("m3")
        let page = index.prepend(["m0", "m1", "m1", "m2"])
        #expect(m2 && m3 && !duplicate)
        #expect(page == [0, 1])
        #expect(index.position(of: "m0") == 0)
        #expect(index.position(of: "m3") == 3)
        let m4 = index.append("m4")
        #expect(m4)
        #expect(index.position(of: "m4") == 4)
        index.reset()
        #expect(index.position(of: "m3") == nil)
    }

    @Test
    func historyWireDecodesWithNativeTypes() async throws {
        let frame = #"""
        42["room history",{"roomId":"club-91","hasMore":true,"messages":[{"id":"m1","roomId":"club-91","userId":"u1","username":"A","timestamp":"2026-11-27T10:00:00.000Z","type":"text","content":"验收 🌊"}]}]
        """#
        #expect(ChatWireEvent.handles(frame))
        let decoder = ChatWireDecoder()
        let packet = try await decoder.decode(frame)
        guard case .page(let page) = packet else {
            Issue.record("Expected a typed history page")
            return
        }
        #expect(page.hasMore)
        #expect(page.messages.first?.text == "验收 🌊")
        await #expect(throws: DecodingError.self) { _ = try await decoder.decode(
            #"42["room history",{"roomId":false,"hasMore":true,"messages":[]}]"#
        ) }
    }

    @Test
    func imageCacheDeduplicatesRequestsAndClearsScopedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = ImageResources(memoryLimit: 1024, diskLimit: 900, diskDirectory: root)
        let value = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP438DwHwAGgAJ/EEwb4QAAAABJRU5ErkJggg=="
        let bytes = try #require(Data(base64Encoded: value))
        let id = ImageResourceID(scope: "synthetic-scope", name: "isolated-image")
        let calls = Reads()
        let load: @Sendable () async -> Data? = {
            await calls.record()
            try? await Task.sleep(for: .milliseconds(30))
            return bytes
        }
        async let first = cache.thumbnail(for: id, pixels: 32, publicAsset: true, load: load)
        async let second = cache.thumbnail(for: id, pixels: 32, publicAsset: true, load: load)
        let (a, b) = await (first, second)
        #expect(a?.width == 1 && b?.width == 1)
        #expect(await calls.count == 1)
        let snapshot = await cache.statistics()
        #expect(snapshot.diskBytes == bytes.count)
        #expect(snapshot.memoryEntries == 1)
        await cache.releaseMemory()
        #expect(await cache.statistics().memoryEntries == 0)
        _ = await cache.thumbnail(for: id, pixels: 32, publicAsset: true, load: load)
        #expect(await calls.count == 1)
        await cache.clear(scope: id.scope)
        #expect(await cache.statistics().diskBytes == 0)
        #expect(await cache.statistics().memoryBytes == 0)
    }

    private actor Reads {
        var count = 0
        func record() { count += 1 }
    }
}
