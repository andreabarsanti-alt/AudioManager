import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Small covers for the library: the picture in the file, or a cover.jpg or similar next to it. Kept in memory only.
enum Artwork {
    private static let cache: NSCache<NSString, NSData> = { let c = NSCache<NSString, NSData>(); c.totalCostLimit = 64 << 20; return c }()
    private static let names: Set<String> = ["cover", "folder", "front", "album"], types: Set<String> = ["jpg", "jpeg", "png"]

    /// A JPEG of at most 320 pixels, or nil. Blocking; call off the main thread.
    static func small(_ url: URL) -> Data? {
        let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let key = "\(url.path) \(date?.timeIntervalSince1970 ?? 0)" as NSString
        if let d = cache.object(forKey: key) { return d as Data }
        guard let d = embedded(url).flatMap(shrink) ?? beside(url).flatMap(shrink) else { return nil }
        cache.setObject(d as NSData, forKey: key, cost: d.count)
        return d
    }

    private static func embedded(_ url: URL) -> Data? {
        if let l = try? TagFile.look(url), let c = l.cover { return c }
        final class Box: @unchecked Sendable { var data: Data? }
        let box = Box(), done = DispatchSemaphore(value: 0)
        Task.detached {
            for i in (try? await AVURLAsset(url: url).load(.commonMetadata)) ?? [] where i.commonKey == .commonKeyArtwork && box.data == nil {
                box.data = try? await i.load(.dataValue)
            }
            done.signal()
        }
        done.wait()
        return box.data
    }

    private static func beside(_ url: URL) -> Data? {
        let near = (try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        return near.filter { types.contains($0.pathExtension.lowercased()) && names.contains($0.deletingPathExtension().lastPathComponent.lowercased()) }
            .min { $0.path < $1.path }.flatMap { try? Data(contentsOf: $0) }
    }

    static func size(_ d: Data) -> (width: Int, height: Int) {
        let p = CGImageSourceCreateWithData(d as CFData, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) as? [CFString: Any] }
        return (p?[kCGImagePropertyPixelWidth] as? Int ?? 0, p?[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    static func shrink(_ d: Data) -> Data? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320,
                       kCGImageSourceCreateThumbnailWithTransform: true] as [CFString: Any]
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, i, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(to) ? out as Data : nil
    }
}
