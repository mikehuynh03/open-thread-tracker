import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A small JPEG copy, in `folder`, of the last picture with a normal shape that the session looked at. Nil when it has none.
/// The copy is named after the picture's content, so the same picture is made only once.
public func smallPicture(for facts: Facts, in folder: URL) throws -> URL? {
    for ref in facts.pictures.reversed() {
        guard let data = try pictureData(ref), let source = CGImageSourceCreateWithData(data as CFData, nil), hasNormalShape(source) else { continue }
        let name = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        let copy = folder.appending(path: "\(name).jpg")
        if FileManager.default.fileExists(atPath: copy.path) { return copy }
        guard let small = smallJPEG(source) else { continue }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try small.write(to: copy, options: .atomic)
        return copy
    }
    return nil
}

/// Reads the one transcript line `ref` points at. Nil when there is no such picture in it.
private func pictureData(_ ref: PictureRef) throws -> Data? {
    let handle = try FileHandle(forReadingFrom: ref.file)
    defer { try? handle.close() }
    try handle.seek(toOffset: ref.lineOffset)
    var line = Data()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
        let end = chunk.firstIndex(of: 0x0A)
        line += chunk[..<(end ?? chunk.endIndex)]
        if end != nil { break }
    }

    typealias Object = [String: Any]
    func isPicture(_ block: Object) -> Bool { block["type"] as? String == "image" && (block["source"] as? Object)?["type"] as? String == "base64" }
    guard let row = try? JSONSerialization.jsonObject(with: line) as? Object else { return nil }
    let content = row["type"] as? String == "attachment" ? (row["attachment"] as? Object)?["prompt"] : (row["message"] as? Object)?["content"]
    let pictures = (content as? [Object] ?? []).flatMap { block in
        isPicture(block) ? [block] : block["type"] as? String == "tool_result" ? (block["content"] as? [Object] ?? []).filter(isPicture) : []
    }
    guard pictures.indices.contains(ref.index) else { return nil }
    return ((pictures[ref.index]["source"] as? Object)?["data"] as? String).flatMap { Data(base64Encoded: $0) }
}

private func hasNormalShape(_ source: CGImageSource) -> Bool {
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    guard let width = properties?[kCGImagePropertyPixelWidth] as? Double, let height = properties?[kCGImagePropertyPixelHeight] as? Double else { return false }
    return width >= 300 && max(width, height) <= 2.2 * min(width, height)
}

private func smallJPEG(_ source: CGImageSource) -> Data? {
    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceThumbnailMaxPixelSize: 1000]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
          let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    // JPEG has no clear parts, and would turn them black.
    let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(whole)
    context.draw(image, in: whole)
    let jpeg = NSMutableData()
    guard let flat = context.makeImage(), let file = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(file, flat, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    return CGImageDestinationFinalize(file) ? jpeg as Data : nil
}
