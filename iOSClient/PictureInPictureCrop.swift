import Accelerate
import AVFoundation
import VideoToolbox

/// Decodes a second, bottom-cropped picture for AVKit only when the user selects a smaller range.
/// State is confined to the stream's render queue.
final class PictureInPictureCrop {
    private let layer: AVSampleBufferDisplayLayer
    private let queue: DispatchQueue
    private let requestKeyframe: () -> Void
    private var decoder: VTDecompressionSession?
    private var generation = 0
    private var nextOutput: CFTimeInterval = 0
    private var latestImage: CVPixelBuffer?
    private var pool: CVPixelBufferPool?
    private var outputSize = CGSize.zero
    private var crop: PictureInPicturePolicy.Crop

    init(layer: AVSampleBufferDisplayLayer, queue: DispatchQueue, crop: PictureInPicturePolicy.Crop, requestKeyframe: @escaping () -> Void) {
        self.layer = layer
        self.queue = queue
        self.crop = crop
        self.requestKeyframe = requestKeyframe
    }

    deinit {
        if let decoder { VTDecompressionSessionInvalidate(decoder) }
    }

    func setCrop(_ value: PictureInPicturePolicy.Crop) {
        guard value != crop else { return }
        crop = value
        if let latestImage { display(latestImage) }
    }

    func clear() {
        resetDecoder()
        latestImage = nil
        layer.flushAndRemoveImage()
    }

    func resetDecoder() {
        generation += 1
        if let decoder { VTDecompressionSessionInvalidate(decoder) }
        decoder = nil
        nextOutput = 0
    }

    func recoverDisplay() {
        guard layer.requiresFlushToResumeDecoding || layer.status == .failed else { return }
        layer.flush()
        if let latestImage {
            display(latestImage)
        } else {
            requestKeyframe()
        }
    }

    func enqueue(_ sample: CMSampleBuffer, format: CMVideoFormatDescription, isKeyframe: Bool) {
        if decoder == nil {
            guard isKeyframe else { return }
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
            ]
            guard VTDecompressionSessionCreate(allocator: nil, formatDescription: format,
                                                decoderSpecification: nil, imageBufferAttributes: attributes as CFDictionary,
                                                outputCallback: nil, decompressionSessionOut: &decoder) == noErr else { return }
        }
        guard let decoder else { return }
        let now = CACurrentMediaTime()
        let output = isKeyframe || now >= nextOutput
        if output { nextOutput = now + 1.0 / 30 }
        // Decode reference frames even when the small PiP window does not need another output image.
        var flags: VTDecodeFrameFlags = [._EnableAsynchronousDecompression]
        if !output { flags.insert(._DoNotOutputFrame) }
        let currentGeneration = generation
        let status = VTDecompressionSessionDecodeFrame(decoder, sampleBuffer: sample, flags: flags, infoFlagsOut: nil) { [weak self] status, _, image, _, _ in
            guard let self, output else { return }
            self.queue.async { [weak self] in
                guard let self, self.generation == currentGeneration else { return }
                guard status == noErr else { self.resetAfterDecodeError(); return }
                guard let image else { return }
                self.latestImage = image
                self.display(image)
            }
        }
        if status != noErr { resetAfterDecodeError() }
    }

    private func resetAfterDecodeError() {
        resetDecoder()
        requestKeyframe()
    }

    private func display(_ pixels: CVPixelBuffer) {
        let width = CVPixelBufferGetWidth(pixels)
        let rows = crop.rows(frameHeight: CVPixelBufferGetHeight(pixels))
        let croppedHeight = rows.count
        let scale = min(1, 960.0 / Double(max(width, croppedHeight)))
        let size = CGSize(width: max(1, (Double(width) * scale).rounded()), height: max(1, (Double(croppedHeight) * scale).rounded()))
        if size != outputSize {
            let attributes: [CFString: Any] = [
                kCVPixelBufferWidthKey: Int(size.width),
                kCVPixelBufferHeightKey: Int(size.height),
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
            ]
            var made: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &made) == kCVReturnSuccess else { return }
            pool = made
            outputSize = size
            layer.flushAndRemoveImage()
        } else if layer.requiresFlushToResumeDecoding || layer.status == .failed {
            layer.flush()
        }
        guard let pool, layer.isReadyForMoreMediaData else { return }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return }
        // Use vImage so the crop continues while iOS suspends the app's foreground GPU access.
        guard Self.scaleRows(rows, of: pixels, into: buffer) else { return }
        CVBufferPropagateAttachments(pixels, buffer)
        CVBufferRemoveAttachment(buffer, kCVImageBufferCleanApertureKey)
        CVBufferRemoveAttachment(buffer, kCVImageBufferPreferredCleanApertureKey)
        CVBufferRemoveAttachment(buffer, kCVImageBufferDisplayDimensionsKey)
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format) == noErr,
              let format else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format,
                                                      sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample else { return }
        if layer.controlTimebase == nil,
           let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as NSArray?,
           let first = attachments.firstObject as? NSMutableDictionary {
            first[kCMSampleAttachmentKey_DisplayImmediately as String] = true
        }
        layer.enqueue(sample)
    }

    private static func scaleRows(_ rows: Range<Int>, of input: CVPixelBuffer, into output: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetPixelFormatType(input) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(input, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(input, .readOnly) }
        guard CVPixelBufferLockBaseAddress(output, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(output, []) }
        guard let inputBase = CVPixelBufferGetBaseAddress(input), let outputBase = CVPixelBufferGetBaseAddress(output) else { return false }
        let inputStride = CVPixelBufferGetBytesPerRow(input)
        var source = vImage_Buffer(data: inputBase.advanced(by: rows.lowerBound * inputStride), height: vImagePixelCount(rows.count),
                                   width: vImagePixelCount(CVPixelBufferGetWidth(input)), rowBytes: inputStride)
        var destination = vImage_Buffer(data: outputBase, height: vImagePixelCount(CVPixelBufferGetHeight(output)),
                                        width: vImagePixelCount(CVPixelBufferGetWidth(output)), rowBytes: CVPixelBufferGetBytesPerRow(output))
        return vImageScale_ARGB8888(&source, &destination, nil, vImage_Flags(kvImageNoFlags)) == kvImageNoError
    }
}
