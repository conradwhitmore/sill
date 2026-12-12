import Foundation
import ScreenCaptureKit
import CoreMedia

/// Runs one ScreenCaptureKit stream (a window or a display) and hands out 420f pixel buffers.
/// The coordinator stops and restarts it whenever the client picks a different source.
final class WindowCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "sill.capture", qos: .userInteractive)
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?
    /// The stream ended on its own (window closed, permission revoked). Called on an SCK thread.
    var onStopped: ((Error) -> Void)?

    struct WindowCrop {
        let window: SCWindow
        let rect: CGRect
    }

    // Read and written only on the sample queue, during a staged stream's startup.
    private var inspectingStartup = false
    private var sawBlankFrame = false

    /// `showsCursor`: draw the Mac cursor into the frames. The host passes false: the client draws
    /// the pointer itself (with the Mac's current shape, sent separately), so the video never
    /// carries a round-trip-late cursor. Never change this on a running stream:
    /// `SCStream.updateConfiguration` wedged the stream on macOS 27 (frames stopped, the next
    /// `stopCapture` never returned, and the coordinator's switch flag stayed set for good).
    ///
    /// `sourceRect`: the window's rectangle for a display-bound filter, in points from the
    /// display's top-left (SCStream.h).
    /// `windowSize`: for independent window capture, the window's bounds in points, without
    /// transient menus or popovers. ScreenCaptureKit can composite them within those bounds.
    ///
    /// `width` and `height` are the caller's: the content's points at the knob held to the display's
    /// own pixel scale (CaptureScale), since ScreenCaptureKit draws a window at its display's scale
    /// and never scales it up (`scalesToFit` is left false: a window is only ever scaled down). So a
    /// window asked a pixel larger than it is, an odd side rounded up to even, is drawn 1:1 at the
    /// buffer's top-left with one black column or row past it (`CaptureScale.windowPixels`).
    /// `scaleWords` end the line ("capturing at 1x, the display's own (2x asked)").
    /// Returns true if the primary filter is still in use after the startup check.
    @discardableResult
    func start(filter: SCContentFilter, width: Int, height: Int, fps: Int, showsCursor: Bool, sourceRect: CGRect? = nil,
               windowSize: CGSize? = nil, scaleWords: String? = nil, alternate: WindowCrop? = nil) async throws -> Bool {
        func configuration(displayCrop: CGRect? = nil, windowCrop: CGRect? = nil) -> SCStreamConfiguration {
            let config = SCStreamConfiguration()
            config.width = width
            config.height = height
            config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
            config.queueDepth = 5   // headroom: a wedged encoder may keep one buffer forever
            config.showsCursor = showsCursor
            config.colorSpaceName = CGColorSpace.sRGB
            if let displayCrop {
                config.sourceRect = displayCrop
                config.ignoreShadowsDisplay = true
                config.backgroundColor = Self.black
            } else if let windowCrop {
                // With no crop, a child menu extending past the window makes ScreenCaptureKit
                // scale the entire composite down. Input still lands in the original window bounds.
                config.sourceRect = windowCrop
                config.ignoreShadowsSingleWindow = true
            }
            return config
        }

        queue.sync {
            inspectingStartup = alternate != nil
            sawBlankFrame = false
        }
        let windowCrop = windowSize.map { CGRect(origin: .zero, size: $0) }
        let started = try await begin(filter, configuration(displayCrop: sourceRect, windowCrop: windowCrop))
        let crop = sourceRect.map { String(format: " sourceRect (%.0f,%.0f,%.0f,%.0f)", $0.minX, $0.minY, $0.width, $0.height) } ?? ""
        print("Capture started: \(width)×\(height) @\(fps) fps, cursor \(showsCursor ? "in" : "out"), filter \(filter.contentRect.size) scale \(filter.pointPixelScale)"
              + crop + (scaleWords.map { ", " + $0 } ?? ""))
        guard let alternate else { return true }
        defer { queue.sync { inspectingStartup = false } }
        // Inspect the live stream, which can be black even if a screenshot looks correct.
        for _ in 0..<12 {
            if !queue.sync(execute: { inspectingStartup }) { return true }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard self.stream === started, queue.sync(execute: { inspectingStartup && sawBlankFrame }) else { return true }
        let windowFilter = SCContentFilter(desktopIndependentWindow: alternate.window)
        let windowConfig = configuration(windowCrop: alternate.rect)
        windowConfig.backgroundColor = Self.black
        guard let sample = try? await SCScreenshotManager.captureSampleBuffer(contentFilter: windowFilter, configuration: windowConfig),
              let pixels = CMSampleBufferGetImageBuffer(sample), Self.looksBlank(pixels) == false,
              self.stream === started, queue.sync(execute: { inspectingStartup }) else { return true }
        print("Display crop is black but window \(alternate.window.windowID) has content; using independent window capture.")
        await stop()
        _ = try await begin(windowFilter, windowConfig)
        return false
    }

    private func begin(_ filter: SCContentFilter, _ config: SCStreamConfiguration) async throws -> SCStream {
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        // Register before starting: a stop error that arrives during start must not be swallowed
        // by the identity check in didStopWithError.
        self.stream = stream
        framesSeen = 0
        do {
            try await stream.startCapture()
        } catch {
            if self.stream === stream { self.stream = nil }
            throw error
        }
        return stream
    }

    /// Both inputs use 420f. A sparse luma check only triggers the independent window comparison.
    private static func looksBlank(_ pixels: CVPixelBuffer) -> Bool? {
        guard CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let plane = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return nil }
        let luma = plane.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let width = CVPixelBufferGetWidthOfPlane(pixels, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixels, 0)
        for y in stride(from: 0, to: height, by: max(1, height / 64)) {
            for x in stride(from: 0, to: width, by: max(1, width / 64)) where luma[y * row + x] > 16 { return false }
        }
        return true
    }

    private var framesSeen = 0
    /// Held by the type: `SCStreamConfiguration.backgroundColor` is unowned(unsafe) and would not keep
    /// a temporary alive.
    private static let black = CGColor(gray: 0, alpha: 1)

    func stop() async {
        guard let stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
        // stopCapture returning does not mean the sample-handler queue has drained. Wait for it,
        // so no late frame reaches the next encoder at the old size.
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in queue.async { c.resume() } }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw)
        else { Stats.shared.bump("cap.noStatus"); return }
        // .idle frames (nothing changed) are skipped, which is what we want.
        guard status == .complete else { Stats.shared.bump(status == .idle ? "cap.idle" : "cap.status\(statusRaw)"); return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { Stats.shared.bump("cap.noPixels"); return }
        if inspectingStartup {
            sawBlankFrame = Self.looksBlank(pixelBuffer) == true
            inspectingStartup = sawBlankFrame
        }
        Stats.shared.bump("cap.complete")
        framesSeen += 1
        if framesSeen == 1 { print("Capture: first frame \(CVPixelBufferGetWidth(pixelBuffer))×\(CVPixelBufferGetHeight(pixelBuffer))") }
        onFrame?(pixelBuffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let current = stream === self.stream
        print("Capture stream stopped (\(current ? "current" : "replaced")): \(error) — \((error as NSError).userInfo)")
        guard current else { return }   // a stream we already replaced
        self.stream = nil
        onStopped?(error)
    }
}
