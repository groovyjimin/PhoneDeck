import DeckCore
import CoreImage
import ScreenCaptureKit

/// Captures the main display as JPEG frames while at least one phone is watching.
final class ScreenStreamer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// Called on the capture queue.
    var onFrame: ((Data) -> Void)?
    @MainActor var onError: ((String, Need?) -> Void)?

    @MainActor private var wanted = false
    @MainActor private var stream: SCStream?
    @MainActor private var busy = false

    private let queue = DispatchQueue(label: "phonedeck.capture", qos: .userInteractive)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    @MainActor func setActive(_ on: Bool) {
        wanted = on
        guard !busy else { return }
        busy = true
        Task {
            // Loop so a change that arrives mid-start or mid-stop is still honoured.
            while wanted != (stream != nil) {
                if wanted {
                    do { stream = try await open() } catch {
                        wanted = false
                        onError?(CGPreflightScreenCaptureAccess()
                            ? "화면을 가져오지 못했어요: \(error.localizedDescription)"
                            : "맥의 '화면 기록'이 허용되지 않았어요\n허용한 뒤 PhoneDeck을 다시 켜 주세요", CGPreflightScreenCaptureAccess() ? nil : .capture)
                    }
                } else {
                    let old = stream
                    stream = nil
                    try? await old?.stopCapture()
                }
            }
            busy = false
        }
    }

    @MainActor private func open() async throws -> SCStream {
        // Checking first avoids a surprise system prompt triggered from the phone.
        guard CGPreflightScreenCaptureAccess() else { throw ActionError("권한 없음") }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
            ?? content.displays.first else { throw ActionError("디스플레이가 없어요") }
        let config = SCStreamConfiguration()
        let width = min(1920, display.width * 2)
        config.width = width
        config.height = Int((Double(width) * Double(display.height) / Double(display.width)).rounded())
        config.minimumFrameInterval = CMTime(value: 1, timescale: 20)
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.queueDepth = 4
        let s = SCStream(filter: SCContentFilter(display: display, excludingWindows: []),
                         configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        return s
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixels = sample.imageBuffer,
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = info.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        if let jpeg = context.jpegRepresentation(of: CIImage(cvPixelBuffer: pixels), colorSpace: colorSpace,
                                                 options: [quality: 0.6]) {
            onFrame?(jpeg)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            self.stream = nil
            self.wanted = false
            self.onError?("화면 전송이 멈췄어요. 눌러서 다시 시작하세요", nil)
        }
    }
}
