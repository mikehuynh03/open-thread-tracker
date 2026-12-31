#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import Testing
import TrackerCore
import UniformTypeIdentifiers

private func newFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "tracker-pictures-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func png(_ width: Int, _ height: Int, clear: Bool = false) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if !clear {
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
    let data = NSMutableData()
    let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, context.makeImage()!, nil)
    CGImageDestinationFinalize(file)
    return data as Data
}

private func block(_ picture: Data) -> [String: Any] {
    ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": picture.base64EncodedString()]]
}

/// A transcript with one message per item, read back as the app reads it.
private func session(_ messages: [[[String: Any]]], as type: String = "user") throws -> Facts {
    let file = try newFolder().appending(path: "s.jsonl")
    let start = #"{"type":"user","timestamp":"2026-03-02T09:00:00.000Z","entrypoint":"cli","cwd":"/a","origin":{"kind":"human"},"message":{"content":"Look"}}"# + "\n"
    let lines = try messages.map { blocks in
        var row: [String: Any] = ["type": type, "timestamp": "2026-03-02T09:01:00.000Z", "entrypoint": "cli", "cwd": "/a"]
        if type == "attachment" {
            row["attachment"] = ["type": "queued_command", "origin": ["kind": "human"], "prompt": blocks]
        } else {
            row["message"] = ["content": blocks]
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self) + "\n"
    }
    try Data((start + lines.joined()).utf8).write(to: file)
    return try #require(try readFacts(file, after: nil, from: 0).facts)
}

private struct Copy: Equatable { var width: Int, height: Int }

private func copy(of facts: Facts, in folder: URL? = nil) throws -> Copy? {
    guard let url = try smallPicture(for: facts, in: folder ?? newFolder()) else { return nil }
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
    #expect(url.pathExtension == "jpg")
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return Copy(width: image.width, height: image.height)
}

@Test func theLastPictureIsTaken() throws {
    #expect(try copy(of: session([[block(png(400, 300))], [block(png(500, 300))]])) == Copy(width: 500, height: 300))
}

@Test(arguments: [(700, 300), (300, 700), (299, 299)])
func aStripOrATinyPictureGivesWayToAnEarlierOne(width: Int, height: Int) throws {
    #expect(try copy(of: session([[block(png(400, 300))], [block(png(width, height))]])) == Copy(width: 400, height: 300))
    #expect(try copy(of: session([[block(png(width, height))]])) == nil)
}

@Test(arguments: [(660, 300), (300, 660), (300, 300)])
func theLimitsThemselvesAreFine(width: Int, height: Int) throws {
    #expect(try copy(of: session([[block(png(width, height))]])) == Copy(width: width, height: height))
}

@Test func theCopyIsAtMost1000OnItsLongSide() throws {
    #expect(try copy(of: session([[block(png(2000, 1200))]])) == Copy(width: 1000, height: 600))
    #expect(try copy(of: session([[block(png(1000, 2000))]])) == Copy(width: 500, height: 1000))
}

@Test func aBrokenPictureIsSkipped() throws {
    for broken in [Data("not a picture".utf8), Data(), png(500, 400).prefix(60)] {
        #expect(try copy(of: session([[block(png(400, 300))], [block(broken)]])) == Copy(width: 400, height: 300))
        #expect(try copy(of: session([[block(broken)]])) == nil)
    }
}

@Test func noPictureGivesNothing() throws {
    let folder = try newFolder()
    #expect(try smallPicture(for: session([]), in: folder) == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [])
}

@Test func theRightOneOfSeveralInOneMessageIsTaken() throws {
    let result: [String: Any] = ["type": "tool_result", "content": [["type": "text", "text": "x"], block(png(500, 400)), block(png(900, 300))]]
    #expect(try copy(of: session([[["type": "text", "text": "two"], block(png(400, 300)), result, block(png(900, 300))]])) == Copy(width: 500, height: 400))
}

@Test func aPictureHeSentWhileClaudeWorkedCounts() throws {
    #expect(try copy(of: session([[block(png(400, 300))]], as: "attachment")) == Copy(width: 400, height: 300))
}

@Test func theSamePictureIsMadeOnce() throws {
    let folder = try newFolder()
    let first = try #require(try smallPicture(for: session([[block(png(400, 300))]]), in: folder))
    try Data("kept".utf8).write(to: first)
    #expect(try smallPicture(for: session([[block(png(400, 300))]]), in: folder) == first)
    #expect(try Data(contentsOf: first) == Data("kept".utf8))
    #expect(try smallPicture(for: session([[block(png(400, 301))]]), in: folder) != first)
}

@Test func clearPartsTurnWhiteNotBlack() throws {
    let url = try #require(try smallPicture(for: session([[block(png(400, 300, clear: true))]]), in: newFolder()))
    let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    #expect(pixel[0] > 250)
}
#endif
