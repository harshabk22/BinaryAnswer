import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// In-memory downscale + JPEG encode. Never touches disk.
public enum ImageEncoder {
    /// Aspect-preserving size whose long edge is at most `maxDimension`.
    /// Images already within bounds keep their size.
    public static func scaledSize(width: Int, height: Int, maxDimension: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0, maxDimension > 0 else { return (max(width, 0), max(height, 0)) }
        let longEdge = max(width, height)
        guard longEdge > maxDimension else { return (width, height) }
        let scale = Double(maxDimension) / Double(longEdge)
        return (max(1, Int((Double(width) * scale).rounded())),
                max(1, Int((Double(height) * scale).rounded())))
    }

    public static func downscale(_ image: CGImage, maxDimension: Int) -> CGImage? {
        let target = scaledSize(width: image.width, height: image.height, maxDimension: maxDimension)
        if target.width == image.width && target.height == image.height { return image }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: target.width,
                height: target.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: target.width, height: target.height))
        return context.makeImage()
    }

    public static func jpegData(from image: CGImage, maxDimension: Int = 1024, quality: Double = 0.7) -> Data? {
        guard let scaled = downscale(image, maxDimension: maxDimension) else { return nil }
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            buffer as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, scaled, options)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return buffer as Data
    }
}
