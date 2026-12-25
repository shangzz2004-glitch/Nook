import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum MediaFixtures {
    static func image(_ url: URL, width: Int, height: Int, orientation: Int? = 1, red: Bool = true) throws {
        let context = try require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: red ? 0.95 : 0.05, green: 0.1, blue: red ? 0.05 : 0.95, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(red: 0.1, green: 0.9, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 4, height: height / 3))
        let type = url.pathExtension == "png" ? UTType.png : UTType.jpeg
        let destination = try require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        let properties = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
        CGImageDestinationAddImage(destination, try require(context.makeImage()), properties)
        guard CGImageDestinationFinalize(destination) else { throw FileMoves.failure("image fixture encode failed") }
    }

    static func video(_ url: URL, width: Int, height: Int, duration: Double, rotation: Int = 0) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video,
                                       outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        input.mediaTimeScale = 600
        switch rotation {
        case 90: input.transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: CGFloat(height), ty: 0)
        case 270: input.transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: CGFloat(width))
        default: break
        }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw FileMoves.failure("video fixture input not supported") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? FileMoves.failure("video fixture start failed") }
        writer.startSession(atSourceTime: .zero)
        let pool = try require(adaptor.pixelBufferPool)
        var frame: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &frame) == kCVReturnSuccess, let frame else {
            throw FileMoves.failure("video fixture pixel buffer failed")
        }
        CVPixelBufferLockBaseAddress(frame, [])
        if let base = CVPixelBufferGetBaseAddress(frame) {
            memset(base, 66, CVPixelBufferGetDataSize(frame))
        }
        CVPixelBufferUnlockBaseAddress(frame, [])
        let sampleCount = Int((duration * 10).rounded())
        for index in 0..<sampleCount {
            let deadline = ContinuousClock.now + .seconds(5)
            while !input.isReadyForMoreMediaData, writer.status == .writing, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(2))
            }
            guard input.isReadyForMoreMediaData,
                  adaptor.append(frame, withPresentationTime: CMTime(value: Int64(index) * 60, timescale: 600)) else {
                writer.cancelWriting()
                throw writer.error ?? FileMoves.failure("video fixture append failed at \(index)")
            }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(sampleCount) * 60, timescale: 600))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? FileMoves.failure("video fixture failed") }
    }

    static func audio(_ url: URL, duration: Double) throws {
        let sampleRate = 8000.0
        let format = try require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
        let length = AVAudioFrameCount(duration * sampleRate)
        let buffer = try require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length))
        buffer.frameLength = length
        let channel = try require(buffer.floatChannelData)[0]
        channel.initialize(repeating: 0, count: Int(length))
        let wav = try AVAudioFile(forWriting: url, settings: format.settings)
        try wav.write(from: buffer)
    }
}
