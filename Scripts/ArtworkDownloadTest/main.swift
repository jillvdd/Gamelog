// GameLog/Support/BoundedImageDownload.swift
import Foundation
import ImageIO
import AppKit

final class Stub: URLProtocol {
    static var status = 200
    static var headers: [String: String] = [:]
    static var body = Data()
    static var delayed = false
    private static let lock = NSLock()
    private static var stopped = false
    static func resetStop() { lock.lock(); stopped = false; lock.unlock() }
    static var wasStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { Self.lock.lock(); Self.stopped = true; Self.lock.unlock() }
    override func startLoading() {
        if Self.delayed { return }
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for offset in stride(from: 0, to: Self.body.count, by: 65536) {
            client?.urlProtocol(self, didLoad: Self.body.subdata(in: offset..<min(offset + 65536, Self.body.count)))
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

var failed = 0
func check(_ name: String, _ ok: Bool) {
    print("\(ok ? "PASS" : "FAIL") \(name)")
    if !ok { failed += 1 }
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 2, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
let png = rep.representation(using: .png, properties: [:])!
let config: URLSessionConfiguration = {
    let value = URLSessionConfiguration.ephemeral
    value.protocolClasses = [Stub.self]
    return value
}()
let url = URL(string: "https://image.invalid/test")!
func request() async -> Data? { try? await BoundedImageDownload.download(url, configuration: config) }

@main struct Main {
    static func main() async {
        Stub.body = png
        Stub.headers = ["Content-Type": "image/png"]
        check("valid PNG accepted", await request() == png)
        Stub.headers = ["Content-Type": "application/octet-stream"]
        check("octet stream accepted after decode", await request() == png)
        Stub.headers = ["Content-Type": "text/html"]
        check("incorrect MIME rejected", await request() == nil)
        Stub.headers = [:]
        Stub.status = 404
        check("HTTP error rejected", await request() == nil)
        Stub.status = 200
        Stub.body = Data(png.prefix(8))
        check("truncated image rejected", await request() == nil)
        Stub.body = png
        Stub.headers = ["Content-Length": "\(BoundedImageDownload.maximumBytes + 1)"]
        check("declared oversized body rejected", await request() == nil)
        Stub.headers = [:]
        Stub.body = Data(repeating: 0, count: BoundedImageDownload.maximumBytes + 1)
        check("unannounced oversized body rejected", await request() == nil)
        check("non HTTPS rejected", (try? await BoundedImageDownload.download(URL(string: "http://image.invalid/x")!, configuration: config)) == nil)
        let session = URLSession(configuration: config)
        let task = session.dataTask(with: url)
        let redirect = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)!
        let delegate = HTTPSRedirectDelegate()
        var approved: URLRequest?
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: redirect,
                            newRequest: URLRequest(url: URL(string: "http://image.invalid/x")!)) { approved = $0 }
        check("HTTPS downgrade redirect rejected", approved == nil)
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: redirect,
                            newRequest: URLRequest(url: URL(string: "https://other.invalid/x")!)) { approved = $0 }
        check("HTTPS redirect allowed", approved?.url?.host == "other.invalid")
        session.invalidateAndCancel()
        Stub.delayed = true
        Stub.resetStop()
        let cancelled = Task { () -> Bool in
            do { _ = try await BoundedImageDownload.download(url, configuration: config); return false }
            catch { return true }
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        cancelled.cancel()
        check("cancellation stops an in-flight request", await cancelled.value && Stub.wasStopped)
        if failed > 0 { exit(1) }
    }
}
