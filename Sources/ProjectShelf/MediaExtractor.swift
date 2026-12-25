import AVFoundation
import Foundation
import ImageIO

struct MediaExtractor {
    static let version = 1

    func extract(url: URL, asset: Asset, now: Date = Date()) async -> MediaRecord {
        var record = MediaRecord(fingerprint: FileFingerprint(asset), status: .failed, extractorVersion: Self.version)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        switch asset.kind {
        case "图片":
            if let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
               let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
               let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 {
                let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
                (record.width, record.height) = (5...8).contains(orientation) ? (height, width) : (width, height)
                record.status = .ready
            }
        case "音频", "视频":
            let media = AVURLAsset(url: url)
            if let time = try? await media.load(.duration), time.seconds.isFinite, time.seconds >= 0 {
                record.durationSeconds = time.seconds
            }
            if asset.kind == "视频", let tracks = try? await media.loadTracks(withMediaType: .video) {
                for track in tracks {
                    guard !Task.isCancelled, (try? await track.load(.isEnabled)) == true,
                          let size = try? await track.load(.naturalSize),
                          let transform = try? await track.load(.preferredTransform) else { continue }
                    let frame = CGRect(origin: .zero, size: size).applying(transform).standardized
                    guard frame.width.isFinite, frame.height.isFinite, frame.width > 0, frame.height > 0,
                          frame.width < CGFloat(Int.max), frame.height < CGFloat(Int.max) else { continue }
                    record.width = Int(frame.width.rounded())
                    record.height = Int(frame.height.rounded())
                    break
                }
            }
            if record.durationSeconds != nil || record.width != nil {
                record.status = record.durationSeconds != nil && (asset.kind == "音频" || record.width != nil) ? .ready : .partial
            }
        default:
            record.status = .unsupported
        }
        if record.status == .failed || record.status == .partial { record.retryAfter = now.addingTimeInterval(300) }
        return record
    }
}
