import Foundation
import ImageIO

/// Image files are capped at 20 MiB, ample for ordinary cover artwork while
/// bounding memory use even when a server omits or misstates Content-Length.
enum BoundedImageDownload {
    static let maximumBytes = 20 * 1024 * 1024
    static let maximumPixels: UInt64 = 60_000_000

    static func download(_ url: URL, configuration: URLSessionConfiguration = .ephemeral) async throws -> Data {
        guard isHTTPS(url) else { throw URLError(.badURL) }
        let delegate = HTTPSRedirectDelegate()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let finalURL = http.url, isHTTPS(finalURL) else { throw URLError(.badServerResponse) }
        if let mime = http.mimeType?.lowercased(), !mime.hasPrefix("image/"), mime != "application/octet-stream" {
            throw URLError(.cannotDecodeContentData)
        }
        if http.expectedContentLength > Int64(maximumBytes) { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard isValidImage(data) else { throw URLError(.cannotDecodeContentData) }
        return data
    }

    static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false
    }

    static func isValidImage(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.uint64Value,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.uint64Value,
              width > 0, height > 0, width <= maximumPixels / height else { return false }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                       kCGImageSourceThumbnailMaxPixelSize: 256,
                                       kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil
    }
}

final class HTTPSRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, BoundedImageDownload.isHTTPS(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
