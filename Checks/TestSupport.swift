import AppKit
import Foundation

struct TestFixture {
    let directory: URL
    var data: URL { directory.appendingPathComponent("store", isDirectory: true) }

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("nook-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    func folder(_ name: String) throws -> URL {
        let url = directory.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func file(_ name: String, in root: URL, bytes: Data = Data("夹具".utf8)) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
        return url
    }

    func cleanup() { try? FileManager.default.removeItem(at: directory) }
}

@MainActor func waitFor(_ description: String, timeout: Duration = .seconds(10), _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    guard condition() else { throw FileMoves.failure("Timed out: \(description)") }
}

func require<T>(_ value: T?, _ reason: String = "missing expected value") throws -> T {
    guard let value else { throw FileMoves.failure(reason) }
    return value
}

actor CheckGate {
    private var reached = false
    private var released = false
    private var boundary: CheckedContinuation<Void, Never>?
    private var arrival: [CheckedContinuation<Void, Never>] = []

    func pause() async {
        reached = true
        for listener in arrival { listener.resume() }
        arrival.removeAll()
        if !released { await withCheckedContinuation { boundary = $0 } }
    }

    func waitForArrival() async {
        if !reached { await withCheckedContinuation { arrival.append($0) } }
    }

    func release() {
        released = true
        boundary?.resume()
        boundary = nil
    }
}
