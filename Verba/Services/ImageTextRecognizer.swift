import AppKit
import Vision

/// 图片文字识别（OCR）：基于 Apple Vision，全程离线
enum ImageTextRecognizer {
    /// 识别前把图片等比缩放到最长边不超过该值，兼顾速度与精度
    private static let maxPixelSize: CGFloat = 3000

    /// 识别图片中的文字；失败或无文字返回 ""
    static func recognize(_ image: NSImage) async -> String {
        guard let cgImage = makeCGImage(from: image) else { return "" }
        return await Task.detached(priority: .userInitiated) {
            recognizeSync(cgImage)
        }.value
    }

    private static func recognizeSync(_ cgImage: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true

        // 语言顺序即优先级；仅保留系统实际支持的，避免整请求错误
        let wanted = ["zh-Hans", "en-US"]
        let supported = (try? VNRecognizeTextRequest.supportedRecognitionLanguages(
            for: .accurate,
            revision: VNRecognizeTextRequestRevision3
        )) ?? []
        let languages = wanted.filter(supported.contains)
        request.recognitionLanguages = languages.isEmpty ? ["en-US"] : languages

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return ""
        }

        guard let observations = request.results else { return "" }
        // 阅读顺序：先上→下（midY 降序），同一行再左→右（minX 升序）
        let lines = observations
            .sorted { a, b in
                let ay = a.boundingBox.midY
                let by = b.boundingBox.midY
                if abs(ay - by) > 0.01 { return ay > by }
                return a.boundingBox.minX < b.boundingBox.minX
            }
            .compactMap { $0.topCandidates(1).first?.string }

        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// NSImage → CGImage；必要时等比缩小
    private static func makeCGImage(from image: NSImage) -> CGImage? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let longest = max(width, height)
        guard longest > maxPixelSize else { return cgImage }

        let scale = maxPixelSize / longest
        let newWidth = Int(width * scale)
        let newHeight = Int(height * scale)
        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return cgImage }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return context.makeImage() ?? cgImage
    }
}
