import Accelerate
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// A face found in a photo.
public struct DetectedFace: Identifiable, Sendable {
    public let id: UUID
    public let photo: URL
    /// A description of the face's look, used to tell people apart. Unit length.
    public let embedding: [Float]
    /// A small square JPEG of the face, upright.
    public let thumbnail: Data
    /// How much of the photo the face fills, from 0 to 1. The largest face is who the photo is "of".
    public let prominence: Float
    /// Vision's estimate of how usable the face is (sharp, lit, facing the camera), from 0 to 1.
    public let quality: Float
}

/// Finds faces with Apple's Vision framework, on this Mac, without sending anything anywhere.
///
/// macOS does not let other apps use the face recognition in Photos. What Vision does offer is face
/// detection and a general description of how an image looks. Faces are cropped, turned upright and
/// described that way, which groups the same person together well enough to name and correct by hand,
/// but less reliably than Photos does.
public enum FaceAnalyzer {
    /// Smaller faces, such as people far in the background, are skipped.
    static let minimumFaceSide: CGFloat = 40
    static let minimumQuality: Float = 0.1
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Looks at four photos at a time; Vision shares the Neural Engine and GPU between them.
    /// `onProgress` gets (done, total) about 300 times in all.
    public static func detectFaces(
        in files: [ScannedFile],
        onProgress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> [DetectedFace] {
        let total = files.count
        let step = max(1, total / 300)
        let perPhoto = try await ConcurrentWork.map(files, limit: 4, onProgress: { done in
            if done % step == 0 || done == total { onProgress(done, total) }
        }) { file -> [DetectedFace]? in
            try Task.checkCancellation()
            return detectFaces(in: file.url)
        }
        return perPhoto.flatMap { $0 }
    }

    public static func detectFaces(in url: URL, maxDimension: Int = 1600) -> [DetectedFace] {
        autoreleasepool { analyze(url, maxDimension: maxDimension) }
    }

    private static func analyze(_ url: URL, maxDimension: Int) -> [DetectedFace] {
        guard let image = loadImage(url, maxDimension: maxDimension) else { return [] }
        let size = CGSize(width: image.width, height: image.height)
        let handler = VNImageRequestHandler(cgImage: image, options: [:])

        let landmarks = VNDetectFaceLandmarksRequest()
        guard (try? handler.perform([landmarks])) != nil else { return [] }
        let observations = (landmarks.results ?? []).filter { face in
            let rect = VNImageRectForNormalizedRect(face.boundingBox, image.width, image.height)
            return min(rect.width, rect.height) >= minimumFaceSide
        }
        guard !observations.isEmpty else { return [] }

        let qualityRequest = VNDetectFaceCaptureQualityRequest()
        qualityRequest.inputFaceObservations = observations
        try? handler.perform([qualityRequest])
        let rated = qualityRequest.results ?? []

        let source = CIImage(cgImage: image).clampedToExtent()
        var faces: [DetectedFace] = []
        for face in observations {
            let quality = rated.min(by: { distance($0.boundingBox, face.boundingBox) < distance($1.boundingBox, face.boundingBox) })?
                .faceCaptureQuality ?? 0.5
            guard quality >= minimumQuality else { continue }

            let rect = VNImageRectForNormalizedRect(face.boundingBox, image.width, image.height)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let side = max(rect.width, rect.height) * 1.3
            let angle = eyeAngle(face, imageSize: size)
            guard let crop = render(source, center: center, side: side, angle: angle, output: 224),
                  let small = render(source, center: center, side: side, angle: angle, output: 120),
                  let thumbnail = jpeg(small),
                  let embedding = featurePrint(of: crop)
            else { continue }

            faces.append(DetectedFace(
                id: UUID(),
                photo: url,
                embedding: embedding,
                thumbnail: thumbnail,
                prominence: Float((rect.width * rect.height) / (size.width * size.height)),
                quality: quality
            ))
        }
        return faces
    }

    /// Decoded at most `maxDimension` pixels on the long side and turned the way the camera held it.
    static func loadImage(_ url: URL, maxDimension: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The tilt of the line between the eyes, so the crop can be turned level.
    static func eyeAngle(_ face: VNFaceObservation, imageSize: CGSize) -> CGFloat {
        guard let left = face.landmarks?.leftEye, let right = face.landmarks?.rightEye else { return 0 }
        let a = centroid(left.pointsInImage(imageSize: imageSize))
        let b = centroid(right.pointsInImage(imageSize: imageSize))
        var dx = b.x - a.x
        var dy = b.y - a.y
        if dx < 0 {
            dx = -dx
            dy = -dy
        }
        let angle = atan2(dy, dx)
        return abs(angle) > .pi / 3 ? 0 : angle
    }

    /// A square of `output` pixels around `center`, rotated by -`angle` so the eyes are level.
    static func render(_ image: CIImage, center: CGPoint, side: CGFloat, angle: CGFloat, output: CGFloat) -> CGImage? {
        let transform = CGAffineTransform(translationX: -center.x, y: -center.y)
            .concatenating(CGAffineTransform(rotationAngle: -angle))
            .concatenating(CGAffineTransform(scaleX: output / side, y: output / side))
            .concatenating(CGAffineTransform(translationX: output / 2, y: output / 2))
        let rect = CGRect(x: 0, y: 0, width: output, height: output)
        let placed = image.transformed(by: transform, highQualityDownsample: true).cropped(to: rect)
        return context.createCGImage(placed, from: rect)
    }

    static func featurePrint(of image: CGImage) -> [Float]? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil, let print = request.results?.first else { return nil }
        let count = print.elementCount
        let values: [Float]
        switch print.elementType {
        case .float:
            values = print.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(count)) }
        case .double:
            values = print.data.withUnsafeBytes { $0.bindMemory(to: Double.self).prefix(count).map { Float($0) } }
        default:
            return nil
        }
        return values.isEmpty ? nil : FaceClustering.normalized(values)
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func centroid(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }

    private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        hypot(a.midX - b.midX, a.midY - b.midY)
    }
}

/// Groups faces that look alike.
public enum FaceClustering {
    /// Subtracts the average face and rescales to unit length. Every face looks much like every
    /// other to a general image model; removing what they share leaves what tells them apart.
    public static func centered(_ vectors: [[Float]]) -> [[Float]] {
        guard vectors.count > 1, let dimension = vectors.first?.count else { return vectors }
        var mean = [Float](repeating: 0, count: dimension)
        for vector in vectors where vector.count == dimension {
            for i in 0..<dimension { mean[i] += vector[i] }
        }
        let count = Float(vectors.count)
        for i in 0..<dimension { mean[i] /= count }
        return vectors.map { vector in
            guard vector.count == dimension else { return vector }
            return normalized(zip(vector, mean).map { $0 - $1 })
        }
    }

    public static func normalized(_ vector: [Float]) -> [Float] {
        let length = sqrt(vDSP.dot(vector, vector))
        guard length > 1e-6 else { return vector }
        return vector.map { $0 / length }
    }

    /// Groups of indices into `vectors`, largest first. Two faces join when their cosine similarity
    /// to the group's average is at least `threshold`: higher keeps people apart, lower joins more.
    /// `seedOrder` lets the clearest faces start the groups.
    public static func cluster(_ vectors: [[Float]], threshold: Float, seedOrder: [Int]? = nil) -> [[Int]] {
        guard !vectors.isEmpty else { return [] }

        // First pass: each face joins the closest group, or starts its own.
        var sums: [[Float]] = []
        var centers: [[Float]] = []
        var members: [[Int]] = []
        for index in seedOrder ?? Array(vectors.indices) {
            let vector = vectors[index]
            if let match = closest(vector, in: centers), match.similarity >= threshold {
                members[match.index].append(index)
                for i in sums[match.index].indices { sums[match.index][i] += vector[i] }
                centers[match.index] = normalized(sums[match.index])
            } else {
                sums.append(vector)
                centers.append(vector)
                members.append([index])
            }
        }

        // Refine: now that groups have settled, move each face to the group it is closest to.
        for _ in 0..<2 {
            var regrouped = Array(repeating: [Int](), count: centers.count)
            var alone: [[Int]] = []
            for index in vectors.indices {
                if let match = closest(vectors[index], in: centers), match.similarity >= threshold {
                    regrouped[match.index].append(index)
                } else {
                    alone.append([index])
                }
            }
            members = regrouped.filter { !$0.isEmpty } + alone
            centers = members.map { center(of: $0, in: vectors) }
        }

        // Merge groups whose averages are as close as two faces must be.
        var merged = true
        var rounds = 0
        while merged, rounds < 5 {
            merged = false
            rounds += 1
            var a = 0
            while a < members.count {
                var b = a + 1
                while b < members.count {
                    if vDSP.dot(centers[a], centers[b]) >= threshold {
                        members[a] += members[b]
                        members.remove(at: b)
                        centers.remove(at: b)
                        centers[a] = center(of: members[a], in: vectors)
                        merged = true
                    } else {
                        b += 1
                    }
                }
                a += 1
            }
        }
        return members.map { $0.sorted() }.sorted { ($0.count, $1.first ?? 0) > ($1.count, $0.first ?? 0) }
    }

    private static func closest(_ vector: [Float], in centers: [[Float]]) -> (index: Int, similarity: Float)? {
        var best: (index: Int, similarity: Float)?
        for (index, center) in centers.enumerated() {
            let similarity = vDSP.dot(vector, center)
            if similarity > (best?.similarity ?? -.infinity) { best = (index, similarity) }
        }
        return best
    }

    private static func center(of indices: [Int], in vectors: [[Float]]) -> [Float] {
        guard let first = indices.first else { return [] }
        var sum = vectors[first]
        for index in indices.dropFirst() {
            for i in sum.indices { sum[i] += vectors[index][i] }
        }
        return normalized(sum)
    }
}
