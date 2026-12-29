import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import AulaCore

#if os(Linux)
final class ReleaseTransferTests: XCTestCase, @unchecked Sendable {
    func testRepeatedTransfersAndFailures() async throws {
        // Use real HTTP: URLProtocol mocks do not exercise FoundationNetworking's
        // curl multi-handle teardown, which aborted the installed Linux app.
        let server = Process()
        let output = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-u", "-c", """
        import signal
        signal.pthread_sigmask(signal.SIG_SETMASK, [])
        from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                body = self.path.encode() if self.path.startswith('/parallel') else b'update package fixture'
                self.send_response(503 if self.path == '/fail' else 200)
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            def log_message(self, *args): pass
        server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        print(server.server_port, flush=True)
        server.serve_forever()
        """]
        server.standardOutput = output
        try server.run()
        defer { server.terminate(); server.waitUntilExit() }
        let port = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertNotNil(Int(port))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("update.deb")
        let expected = Data("update package fixture".utf8)
        for _ in 0..<50 {
            let transfer = try ReleaseTransfer(destination: destination, expectedSize: Int64(expected.count)) { _ in }
            try await transfer.run(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/ok")!))
            XCTAssertEqual(try Data(contentsOf: destination), expected)
        }
        for (path, size) in [("fail", expected.count), ("ok", expected.count + 1)] {
            let transfer = try ReleaseTransfer(destination: destination, expectedSize: Int64(size)) { _ in }
            do {
                try await transfer.run(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!))
                XCTFail("Invalid response must fail")
            } catch ReleaseDownloadError.invalidResponse {}
        }
        // Concurrent transfers must route bytes to their own file handles.
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<8 {
                group.addTask {
                    let body = Data("/parallel\(index)".utf8)
                    let file = directory.appendingPathComponent("parallel\(index).deb")
                    let transfer = try ReleaseTransfer(destination: file, expectedSize: Int64(body.count)) { _ in }
                    try await transfer.run(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/parallel\(index)")!))
                    XCTAssertEqual(try Data(contentsOf: file), body)
                }
            }
            try await group.waitForAll()
        }
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let transfer = try ReleaseTransfer(destination: destination, expectedSize: nil) { _ in }
            try await transfer.run(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/ok")!))
        }
        do { try await cancelled.value; XCTFail("Cancelled download must fail") }
        catch is CancellationError {}
    }
}
#endif
