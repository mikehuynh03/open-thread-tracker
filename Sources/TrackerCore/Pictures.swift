#if os(macOS)
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
#endif
import Foundation

/// A small JPEG copy, in `folder`, of the last picture with a normal shape that the session looked at. Nil when it has none.
/// The copy is named after the picture's content, so the same picture is made only once.
public func smallPicture(for facts: Facts, in folder: URL) throws -> URL? {
    for ref in facts.pictures.reversed() {
        #if os(macOS)
        guard let data = try pictureData(ref), let source = CGImageSourceCreateWithData(data as CFData, nil), hasNormalShape(source) else { continue }
        let type = "jpg"
        #else
        // Swift has nothing that draws pictures here, so the page gets the picture itself. It is one that Claude took, so it isn't huge.
        guard let data = try pictureData(ref), let (type, width, height) = pictureSize(data), hasNormalShape(width, height) else { continue }
        #endif
        let name = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
        let copy = folder.appending(path: "\(name).\(type)")
        if FileManager.default.fileExists(atPath: copy.path) { return copy }
        #if os(macOS)
        guard let small = smallJPEG(source) else { continue }
        #else
        let small = data
        #endif
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try replace(copy, with: small)
        return copy
    }
    return nil
}

/// Reads the one line `ref` points at, in Claude's or in Codex's file. Nil when there is no such picture in it.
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
    if row["type"] as? String == "response_item" {
        // Codex keeps a picture as a `data:` address, in a message or in what a tool gave back.
        let payload = row["payload"] as? Object
        let addresses = [payload?["content"], payload?["output"]].flatMap { $0 as? [Object] ?? [] }
            .filter { $0["type"] as? String == "input_image" }.compactMap { $0["image_url"] as? String }.filter { $0.hasPrefix("data:") }
        guard addresses.indices.contains(ref.index), let start = addresses[ref.index].range(of: ";base64,") else { return nil }
        return Data(base64Encoded: String(addresses[ref.index][start.upperBound...]))
    }
    let content = row["type"] as? String == "attachment" ? (row["attachment"] as? Object)?["prompt"] : (row["message"] as? Object)?["content"]
    let pictures = (content as? [Object] ?? []).flatMap { block in
        isPicture(block) ? [block] : block["type"] as? String == "tool_result" ? (block["content"] as? [Object] ?? []).filter(isPicture) : []
    }
    guard pictures.indices.contains(ref.index) else { return nil }
    return ((pictures[ref.index]["source"] as? Object)?["data"] as? String).flatMap { Data(base64Encoded: $0) }
}

private func hasNormalShape(_ width: Double, _ height: Double) -> Bool { width >= 300 && max(width, height) <= 2.2 * min(width, height) }

#if !os(macOS)
/// From the first bytes of the kinds of picture Claude takes.
func pictureSize(_ data: Data) -> (type: String, width: Double, height: Double)? {
    let bytes = [UInt8](data)
    func big(_ at: Int) -> Double { Double(Int(bytes[at]) << 8 | Int(bytes[at + 1])) }
    func little(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
    func says(_ text: String, at start: Int) -> Bool { bytes[start...].starts(with: text.utf8) }
    guard bytes.count >= 30 else { return nil }
    if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return ("png", big(16) * 65536 + big(18), big(20) * 65536 + big(22)) }
    if says("GIF8", at: 0) { return ("gif", Double(little(6)), Double(little(8))) }
    if says("RIFF", at: 0), says("WEBP", at: 8) {
        if says("VP8 ", at: 12) { return ("webp", Double(little(26) & 0x3FFF), Double(little(28) & 0x3FFF)) }
        if says("VP8L", at: 12) {
            let bits = little(21) | little(23) << 16
            return ("webp", Double(bits & 0x3FFF + 1), Double(bits >> 14 & 0x3FFF + 1))
        }
        if says("VP8X", at: 12) { return ("webp", Double(little(24) | Int(bytes[26]) << 16 + 1), Double(little(27) | Int(bytes[29]) << 16 + 1)) }
        return nil
    }
    guard bytes.starts(with: [0xFF, 0xD8]) else { return nil }
    var at = 2
    while at + 8 < bytes.count, bytes[at] == 0xFF {
        // The size stands in the frame's own block. Three numbers in that range mean other things.
        if 0xC0...0xCF ~= bytes[at + 1], ![0xC4, 0xC8, 0xCC].contains(bytes[at + 1]) { return ("jpg", big(at + 7), big(at + 5)) }
        at += 2 + Int(big(at + 2))
    }
    return nil
}
#else
private func hasNormalShape(_ source: CGImageSource) -> Bool {
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    guard let width = properties?[kCGImagePropertyPixelWidth] as? Double, let height = properties?[kCGImagePropertyPixelHeight] as? Double else { return false }
    return hasNormalShape(width, height)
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
#endif
