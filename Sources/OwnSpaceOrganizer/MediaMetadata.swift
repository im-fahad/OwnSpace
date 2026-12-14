import AVFoundation
import Foundation
import ImageIO

/// What a photo or video says about itself. Any other file only says where it came from.
public struct MediaInfo: Identifiable, Sendable {
    public var id: URL { file.url }
    public let file: ScannedFile
    public let kind: MediaKind
    /// When it was taken, from the EXIF data of a photo or the recording date of a video.
    public let captureDate: Date?
    /// Such as "Apple iPhone 15 Pro" or "Canon EOS R5".
    public let camera: String?
    /// The camera that took it, or the app or download it came from.
    public let source: FileSource

    public init(file: ScannedFile, kind: MediaKind, captureDate: Date?, camera: String?, source: FileSource = .unknown) {
        self.file = file
        self.kind = kind
        self.captureDate = captureDate
        self.camera = camera
        self.source = source
    }
}

public enum MediaMetadataReader {
    /// Reads many files, eight at a time. `onProgress` gets (done, total) about 200 times in all.
    public static func read(
        _ files: [ScannedFile],
        onProgress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> [MediaInfo] {
        let total = files.count
        let step = max(1, total / 200)
        return try await ConcurrentWork.map(files, limit: 8, onProgress: { done in
            if done % step == 0 || done == total { onProgress(done, total) }
        }) { file -> MediaInfo? in
            try Task.checkCancellation()
            return await read(file)
        }
    }

    public static func read(_ file: ScannedFile) async -> MediaInfo {
        var clues = SourceDetector.systemClues(for: file.url)
        switch FileKinds.mediaKind(of: file.url) {
        case .image:
            let (date, camera) = imageMetadata(file.url, clues: &clues)
            return MediaInfo(file: file, kind: .image, captureDate: date, camera: camera, source: SourceDetector.source(of: clues))
        case .video:
            let (date, camera) = await videoMetadata(file.url)
            clues.camera = camera
            return MediaInfo(file: file, kind: .video, captureDate: date, camera: camera, source: SourceDetector.source(of: clues))
        case .other:
            return MediaInfo(file: file, kind: .other, captureDate: nil, camera: nil, source: SourceDetector.source(of: clues))
        }
    }

    /// The date taken and the camera, and on the way what the photo says about where it came from.
    static func imageMetadata(_ url: URL, clues: inout SourceClues) -> (Date?, String?) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return (nil, nil) }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let iptc = properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any]
        let text = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
            ?? exif?[kCGImagePropertyExifDateTimeDigitized] as? String
            ?? tiff?[kCGImagePropertyTIFFDateTime] as? String
        let camera = cameraName(make: tiff?[kCGImagePropertyTIFFMake] as? String, model: tiff?[kCGImagePropertyTIFFModel] as? String)
        clues.camera = camera
        clues.software = tiff?[kCGImagePropertyTIFFSoftware] as? String
        clues.userComment = exif?[kCGImagePropertyExifUserComment] as? String
        clues.iptcInstructions = iptc?[kCGImagePropertyIPTCSpecialInstructions] as? String
        return (text.flatMap(parseExifDate), camera)
    }

    static func videoMetadata(_ url: URL) async -> (Date?, String?) {
        let asset = AVURLAsset(url: url)
        var date: Date?
        if let item = try? await asset.load(.creationDate) {
            if let value = try? await item.load(.dateValue) {
                date = value
            } else if let text = try? await item.load(.stringValue) {
                date = ISO8601DateFormatter().date(from: text)
            }
        }
        // QuickTime counts from 1904, so a missing date can come back as that year.
        if let found = date, !isPlausible(found, earliestYear: 1971) { date = nil }

        let metadata = (try? await asset.load(.metadata)) ?? []
        let model = await string(in: metadata, [.quickTimeMetadataModel, .commonIdentifierModel])
        let make = await string(in: metadata, [.quickTimeMetadataMake, .commonIdentifierMake])
        return (date, cameraName(make: make, model: model))
    }

    private static func string(in items: [AVMetadataItem], _ identifiers: [AVMetadataIdentifier]) async -> String? {
        for item in items {
            guard let identifier = item.identifier, identifiers.contains(identifier) else { continue }
            if let text = try? await item.load(.stringValue), !text.isEmpty { return text }
        }
        return nil
    }

    /// Reads "2021:07:04 10:30:00", the EXIF form, in the Mac's time zone, as cameras record local time.
    /// Placeholders such as "0000:00:00 00:00:00" give nil.
    public static func parseExifDate(_ text: String) -> Date? {
        let numbers = text.split(whereSeparator: { !$0.isNumber }).prefix(6).compactMap { Int($0) }
        guard numbers.count >= 3, numbers[0] > 1800, (1...12).contains(numbers[1]), (1...31).contains(numbers[2]) else {
            return nil
        }
        var parts = DateComponents(year: numbers[0], month: numbers[1], day: numbers[2])
        if numbers.count >= 6 {
            parts.hour = numbers[3]
            parts.minute = numbers[4]
            parts.second = numbers[5]
        }
        guard let date = Calendar.current.date(from: parts), isPlausible(date, earliestYear: 1900) else { return nil }
        return date
    }

    /// Not before `earliestYear`, and not more than a day in the future (camera clocks drift).
    static func isPlausible(_ date: Date, earliestYear: Int) -> Bool {
        let year = Calendar.current.component(.year, from: date)
        return year >= earliestYear && date < Date().addingTimeInterval(86_400)
    }

    /// "Apple iPhone 15 Pro" from make "Apple" and model "iPhone 15 Pro"; "Canon EOS R5" when the model
    /// already names the maker. "NIKON CORPORATION" shortens to "NIKON".
    public static func cameraName(make: String?, model: String?) -> String? {
        let clean: (String?) -> String = { ($0 ?? "").trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)) }
        let make = clean(make)
        let model = clean(model)
        if model.isEmpty { return make.isEmpty ? nil : make }
        let brand = make.split(separator: " ").first.map(String.init) ?? ""
        if brand.isEmpty || model.localizedCaseInsensitiveContains(brand) { return model }
        return "\(brand) \(model)"
    }
}
