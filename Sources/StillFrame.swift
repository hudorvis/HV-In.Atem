import CoreFoundation
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

struct StillFrame: Sendable {
    let rawSize: Int
    let encoded: Data
    let hash: Bytes

    enum FrameError: LocalizedError {
        case unsupportedMode, invalidImage

        var errorDescription: String? {
            switch self {
            case .unsupportedMode: "This ATEM video mode does not support photo upload in In.Atem."
            case .invalidImage: "The photo could not be converted."
            }
        }
    }

    static func dimensions(mode: Int) -> (Int, Int)? {
        switch mode {
        case 0, 2: (640, 480)
        case 1, 3: (720, 576)
        case 4, 5: (1280, 720)
        case 6...13, 26, 27: (1920, 1080)
        case 14...19: (3840, 2160)
        case 20...25: (7680, 4320)
        default: nil
        }
    }

    static func prepare(_ data: Data, mode: Int) throws -> Self {
        guard let (width, height) = dimensions(mode: mode) else { throw FrameError.unsupportedMode }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let colourSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: colourSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let buffer = context.data else { throw FrameError.invalidImage }

        let scale = min(Double(width) / Double(image.width), Double(height) / Double(image.height))
        let w = Double(image.width) * scale
        let h = Double(image.height) * scale
        context.clear(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (Double(width) - w) / 2, y: (Double(height) - h) / 2, width: w, height: h))

        let size = width * height * 4
        let rgba = buffer.assumingMemoryBound(to: UInt8.self)
        var raw = Data(count: size)
        let kr = height >= 720 ? 0.2126 : 0.299
        let kb = height >= 720 ? 0.0722 : 0.114
        let kg = 1 - kr - kb

        func rgb(_ pixel: Int) -> (Double, Double, Double) {
            let alpha = Double(rgba[pixel + 3])
            guard alpha > 0 else { return (0, 0, 0) }
            return (min(1, Double(rgba[pixel]) / alpha),
                    min(1, Double(rgba[pixel + 1]) / alpha),
                    min(1, Double(rgba[pixel + 2]) / alpha))
        }

        raw.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
            func pack(_ index: Int, luminance: Double, chroma: Double) {
                let a = 64 + Int((Double(rgba[index + 3]) * 876 / 255).rounded())
                let y = 64 + Int((luminance * 876).rounded())
                let uv = 512 + Int((chroma * 896).rounded())
                let packed = UInt32((a << 20) | (uv << 10) | y)
                bytes.storeBytes(of: packed.bigEndian, toByteOffset: index, as: UInt32.self)
            }

            for offset in stride(from: 0, to: size, by: 8) {
                let (r1, g1, b1) = rgb(offset)
                let (r2, g2, b2) = rgb(offset + 4)
                let y1 = kr * r1 + kg * g1 + kb * b1
                let y2 = kr * r2 + kg * g2 + kb * b2
                pack(offset, luminance: y1, chroma: (b1 - y1) / (2 * (1 - kb)))
                pack(offset + 4, luminance: y2, chroma: (r1 - y1) / (2 * (1 - kr)))
            }
        }
        return Self(rawSize: size, encoded: encodeRuns(raw), hash: Array(Insecure.MD5.hash(data: raw)))
    }

    private static func encodeRuns(_ raw: Data) -> Data {
        var result = Data()
        result.reserveCapacity(raw.count)
        raw.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var start = 0
            var literalStart = 0
            while start < bytes.count {
                let word = bytes.loadUnaligned(fromByteOffset: start, as: UInt64.self)
                var end = start + 8
                while end < bytes.count && bytes.loadUnaligned(fromByteOffset: end, as: UInt64.self) == word {
                    end += 8
                }
                let count = (end - start) / 8
                if count > 3 {
                    result.append(raw[literalStart..<start])
                    result.append(contentsOf: repeatElement(UInt8(0xfe), count: 8))
                    var length = UInt64(count).bigEndian
                    withUnsafeBytes(of: &length) { result.append(contentsOf: $0) }
                    result.append(raw[start..<(start + 8)])
                    literalStart = end
                }
                start = end
            }
            result.append(raw[literalStart..<raw.count])
        }
        return result
    }
}
