import CoreImage
import Vision

extension TextReaderEngine {
    // Keep barcode detection independent of OCR, including when a page has no words.
    static func scanCodes(_ image: CGImage, flattened: CGImage, accurate: Bool,
                          token: CancellationToken) throws -> [TextFinding] {
        var codes: [TextFinding] = []
        var seen = Set<String>()
        var completed = false
        var failure: Error?

        func scan(_ source: CGImage, region: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) throws {
            try token.check()
            let request = VNDetectBarcodesRequest()
            do {
                try VNImageRequestHandler(cgImage: source).perform([request])
                completed = true
            } catch {
                failure = error
                return
            }
            try token.check()
            for item in request.results ?? [] {
                guard let payload = item.payloadStringValue, !payload.isEmpty else { continue }
                let type = symbologyName(item.symbology)
                guard seen.insert(item.symbology.rawValue + "\n" + payload).inserted else { continue }
                let b = item.boundingBox
                let box = CGRect(x: region.minX + b.minX * region.width,
                                 y: region.minY + (1 - b.maxY) * region.height,
                                 width: b.width * region.width, height: b.height * region.height)
                codes.append(TextFinding(kind: .code, value: payload, detail: type, box: box))
            }
        }

        try scan(flattened)
        if accurate {
            // Light modules on a transparent background disappear when composited on white.
            if image !== flattened { try scan(image) }
            // Overlapping tiles let Vision see small codes next to larger ones.
            if max(image.width, image.height) >= 1800 {
                let w = CGFloat(image.width), h = CGFloat(image.height)
                for y in [0.0, 0.4] {
                    for x in [0.0, 0.4] {
                        let rect = CGRect(x: x*w, y: y*h, width: 0.6*w, height: 0.6*h).integral
                            .intersection(CGRect(x: 0, y: 0, width: w, height: h))
                        if let tile = flattened.cropping(to: rect) {
                            try scan(tile, region: CGRect(x: rect.minX/w, y: rect.minY/h,
                                                          width: rect.width/w, height: rect.height/h))
                        }
                    }
                }
            }
        }
        if !completed, let failure { throw failure }
        return codes
    }
}
