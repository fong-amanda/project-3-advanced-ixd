import ARKit
import CoreImage
import Foundation
import RoomPlan
import simd
import UIKit

/// What a RoomPlan scan gives the app, already in room coordinates (cm, x right, z toward the
/// front, measured from the back-left corner; the longest wall runs along x).
struct ScanResult {
    struct Object: Identifiable {
        let id: UUID           // RoomPlan's identifier, kept as Item.scanObjectId
        var category: ItemCategory
        var name: String
        let w: Double, d: Double, h: Double
        let x: Double, z: Double
        let yawDeg: Double
        /// A picture of this thing, cut from the camera while scanning, so people can tell which
        /// table is which. nil when no camera frame showed it well.
        var photo: UIImage? = nil
        /// Whose it is, when that was chosen while checking the scan (a room with two people's things).
        var owner: Owner? = nil
    }

    /// Something the scan missed, added from a photo of it while checking the scan.
    struct Added: Identifiable {
        let id = UUID()
        var name: String
        var category: ItemCategory
        var photo: UIImage? = nil
        var owner: Owner? = nil
    }

    var shape: RoomShape
    var heightCm: Double
    var objects: [Object]
    /// Where the room sits in the scan's AR world, to line up AR with the plan later.
    var frame: RoomFrame?
    /// ARKit's map of the room from the end of the scan (stays on this phone).
    var worldMap: ARWorldMap?
    /// Things added by hand on "Check the scan".
    var added: [Added] = []
}

enum ScanImporter {
    /// Converts a processed CapturedRoom. Walls become the outline (corners joined end to end),
    /// doors, windows and openings are placed on their nearest wall, and objects become things.
    static func convert(_ room: CapturedRoom) -> ScanResult? {
        let walls = room.walls.map { segment(of: $0) }
        guard walls.count >= 3 else { return nil }

        // Turn the room so its longest wall runs along x.
        let longest = walls.max { length($0) < length($1) }!
        let angle = -atan2(Double(longest.b.y - longest.a.y), Double(longest.b.x - longest.a.x))
        let rotate = { (p: SIMD2<Double>) in
            SIMD2(p.x * cos(angle) - p.y * sin(angle), p.x * sin(angle) + p.y * cos(angle))
        }

        var corners = outline(walls.map { (a: rotate($0.a.d), b: rotate($0.b.d)) })
        if corners.count < 3 { corners = boundingBox(walls.flatMap { [rotate($0.a.d), rotate($0.b.d)] }) }

        // Shift so the back-left corner is at (0, 0); metres to cm.
        let minX = corners.map(\.x).min()!, minZ = corners.map(\.y).min()!
        let toRoom = { (p: SIMD2<Double>) in SIMD2((p.x - minX) * 100, (p.y - minZ) * 100) }
        var shape = RoomShape(corners: corners.map { let p = toRoom($0); return .init(x: p.x.rounded(), z: p.y.rounded()) }, openings: [])
        if shape.winding < 0 { shape.corners.reverse() }

        let surfaces: [(CapturedRoom.Surface, RoomShape.Opening.Kind)] =
            room.doors.map { ($0, .door) } + room.openings.map { ($0, .door) } + room.windows.map { ($0, .window) }
        for (surface, kind) in surfaces {
            let c = toRoom(rotate(position(surface.transform)))
            let near = shape.nearestEdge(x: c.x, z: c.y)
            shape.openings.append(.init(kind: kind, edge: near.edge, position: near.position,
                                        width: (Double(surface.dimensions.x) * 100).rounded()))
        }

        let height = (room.walls.map { Double($0.dimensions.y) }.max() ?? 2.5) * 100
        let objects = room.objects.map { o -> ScanResult.Object in
            let c = toRoom(rotate(position(o.transform)))
            let category = map(o.category)
            let yaw = (atan2(Double(o.transform.columns.0.z), Double(o.transform.columns.0.x)) + angle) * 180 / .pi
            return ScanResult.Object(id: o.identifier, category: category, name: category.label,
                                     w: Double(o.dimensions.x) * 100, d: Double(o.dimensions.z) * 100, h: Double(o.dimensions.y) * 100,
                                     x: c.x.rounded(), z: c.y.rounded(), yawDeg: (yaw / 90).rounded() * 90)
        }
        let floorY = room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }.min() ?? 0
        return ScanResult(shape: shape, heightCm: height.rounded(), objects: objects,
                          frame: .fromScan(angle: angle, minX: minX, minZ: minZ, floorY: floorY))
    }

    // MARK: Geometry

    private struct Segment {
        let a: SIMD2<Float>
        let b: SIMD2<Float>
    }

    /// A wall's two ends on the floor (x, z in metres).
    private static func segment(of wall: CapturedRoom.Surface) -> Segment {
        let t = wall.transform
        let centre = SIMD2(t.columns.3.x, t.columns.3.z)
        let along = simd_normalize(SIMD2(t.columns.0.x, t.columns.0.z))
        let half = wall.dimensions.x / 2
        return Segment(a: centre - along * half, b: centre + along * half)
    }

    private static func length(_ s: Segment) -> Float { simd_distance(s.a, s.b) }

    private static func position(_ t: simd_float4x4) -> SIMD2<Double> { SIMD2(Double(t.columns.3.x), Double(t.columns.3.z)) }

    /// Joins walls end to end into a closed outline. Returns [] when they don't form a loop.
    private static func outline(_ walls: [(a: SIMD2<Double>, b: SIMD2<Double>)]) -> [SIMD2<Double>] {
        var remaining = walls
        var chain = [remaining[0].a, remaining[0].b]
        remaining.removeFirst()
        let tolerance = 0.35   // metres: RoomPlan's wall ends rarely meet exactly
        while !remaining.isEmpty {
            let end = chain.last!
            guard let (i, flip) = remaining.enumerated().compactMap({ (i, w) -> (Int, Bool, Double)? in
                let da = simd_distance(end, w.a), db = simd_distance(end, w.b)
                return min(da, db) < tolerance ? (i, db < da, min(da, db)) : nil
            }).min(by: { $0.2 < $1.2 }).map({ ($0.0, $0.1) }) else { return [] }
            let w = remaining.remove(at: i)
            chain.append(flip ? w.a : w.b)
        }
        guard simd_distance(chain.first!, chain.last!) < tolerance else { return [] }
        chain.removeLast()
        // Corners where both walls meet: average nearby points away.
        return chain
    }

    private static func boundingBox(_ points: [SIMD2<Double>]) -> [SIMD2<Double>] {
        let xs = points.map(\.x), zs = points.map(\.y)
        let (x0, x1, z0, z1) = (xs.min()!, xs.max()!, zs.min()!, zs.max()!)
        return [SIMD2(x0, z0), SIMD2(x1, z0), SIMD2(x1, z1), SIMD2(x0, z1)]
    }

    private static func map(_ c: CapturedRoom.Object.Category) -> ItemCategory {
        switch c {
        case .bed: .bed
        case .sofa: .sofa
        case .chair: .chair
        case .table: .table
        case .storage: .cabinet
        case .television: .television
        case .refrigerator, .stove, .oven, .dishwasher, .washerDryer, .sink: .appliance
        case .toilet, .bathtub, .fireplace, .stairs: .other
        @unknown default: .other
        }
    }
}

private extension SIMD2 where Scalar == Float {
    /// To Double precision.
    var d: SIMD2<Double> { SIMD2<Double>(Double(x), Double(y)) }
}


// MARK: - Pictures of what the scan found

/// Keeps a small set of camera frames while scanning (as JPEGs, on this phone only), then cuts a
/// picture of each thing RoomPlan found out of the frame that shows it best. RoomPlan's objects
/// are in the same world space as the AR session's camera, so each object's box can be projected
/// into each frame.
final class ScanSnapshots: @unchecked Sendable {
    private struct Frame {
        let jpeg: Data
        /// Camera pose (camera → world) and intrinsics, for the full-size image.
        let transform: simd_float4x4
        let intrinsics: simd_float3x3
        let resolution: CGSize
        /// The JPEG is the image scaled by this much.
        let scale: CGFloat
    }

    private let queue = DispatchQueue(label: "scan-snapshots", qos: .utility)
    private let context = CIContext(options: [.useSoftwareRenderer: false])
    private var frames: [Frame] = []
    private let lock = NSLock()
    private var busy = false
    private var tick = 0
    /// Take every n-th offered frame; doubles each time the buffer fills, so the whole scan is covered.
    private var every = 1

    private static let maxFrames = 40
    private static let maxSide: CGFloat = 1280

    /// Offer the current camera frame (called a couple of times a second while scanning).
    /// Only the pixels needed are kept; the ARFrame itself is never held on to.
    func offer(_ frame: ARFrame) {
        guard case .normal = frame.camera.trackingState else { return }
        lock.lock()
        tick += 1
        let take = !busy && tick % every == 0
        if take { busy = true }
        lock.unlock()
        guard take else { return }
        let image = CIImage(cvPixelBuffer: frame.capturedImage)
        let camera = frame.camera
        let transform = camera.transform, intrinsics = camera.intrinsics, resolution = camera.imageResolution
        queue.async { [self] in
            defer { lock.lock(); busy = false; lock.unlock() }
            let scale = min(1, Self.maxSide / max(resolution.width, resolution.height))
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let jpeg = context.jpegRepresentation(of: scaled, colorSpace: space,
                                                        options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7])
            else { return }
            frames.append(Frame(jpeg: jpeg, transform: transform, intrinsics: intrinsics, resolution: resolution, scale: scale))
            if frames.count >= Self.maxFrames {
                frames = frames.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
                lock.lock(); every *= 2; lock.unlock()
            }
        }
    }

    /// A picture of each object, by RoomPlan identifier. Runs off the main thread.
    func pictures(for objects: [CapturedRoom.Object]) async -> [UUID: UIImage] {
        let boxes = objects.map { (id: $0.identifier, transform: $0.transform, size: $0.dimensions) }
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                var result: [UUID: UIImage] = [:]
                var decoded: [Int: CGImage] = [:]
                for box in boxes {
                    guard let (index, rect) = bestFrame(for: box.transform, size: box.size) else { continue }
                    let frame = frames[index]
                    if decoded[index] == nil,
                       let source = CGImageSourceCreateWithData(frame.jpeg as CFData, nil),
                       let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                        decoded[index] = cg
                    }
                    guard let cg = decoded[index] else { continue }
                    let r = CGRect(x: rect.minX * frame.scale, y: rect.minY * frame.scale,
                                   width: rect.width * frame.scale, height: rect.height * frame.scale).integral
                        .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                    guard r.width > 8, r.height > 8, let cut = cg.cropping(to: r) else { continue }
                    // Camera images are landscape; the phone was held upright while scanning.
                    result[box.id] = UIImage(cgImage: cut, scale: 1, orientation: .right).normalisedUp(maxSide: 640)
                }
                continuation.resume(returning: result)
            }
        }
    }

    func clear() { queue.async { [self] in frames.removeAll() } }

    /// The frame that shows a box best (mostly in view, big, near the middle), and the box's
    /// outline in that frame's full-size pixels, with a margin around it.
    private func bestFrame(for transform: simd_float4x4, size: simd_float3) -> (Int, CGRect)? {
        var corners: [SIMD4<Float>] = []
        for sx in [-0.5, 0.5] as [Float] { for sy in [-0.5, 0.5] as [Float] { for sz in [-0.5, 0.5] as [Float] {
            corners.append(transform * SIMD4(size.x * sx, size.y * sy, size.z * sz, 1))
        } } }
        var best: (index: Int, rect: CGRect, score: Double)?
        for (i, f) in frames.enumerated() {
            let toCamera = f.transform.inverse
            let W = Double(f.resolution.width), H = Double(f.resolution.height)
            let fx = Double(f.intrinsics.columns.0.x), fy = Double(f.intrinsics.columns.1.y)
            let cx = Double(f.intrinsics.columns.2.x), cy = Double(f.intrinsics.columns.2.y)
            var us: [Double] = [], vs: [Double] = []
            var behind = false
            for c in corners {
                let p = toCamera * c
                // The camera looks down −z; anything at or behind it can't be pictured.
                guard p.z < -0.15 else { behind = true; break }
                us.append(fx * Double(p.x / -p.z) + cx)
                vs.append(fy * Double(-p.y / -p.z) + cy)
            }
            guard !behind, let u0 = us.min(), let u1 = us.max(), let v0 = vs.min(), let v1 = vs.max() else { continue }
            let box = CGRect(x: u0, y: v0, width: u1 - u0, height: v1 - v0)
            let clipped = box.intersection(CGRect(x: 0, y: 0, width: W, height: H))
            guard !clipped.isNull, box.width > 0, box.height > 0 else { continue }
            let visible = Double(clipped.width * clipped.height / (box.width * box.height))
            let share = Double(clipped.width * clipped.height) / (W * H)
            guard visible > 0.55, share > 0.015 else { continue }
            let off = hypot(Double(clipped.midX) / W - 0.5, Double(clipped.midY) / H - 0.5)
            let score = visible * 2 + min(share, 0.4) * 3 - off
            if best == nil || score > best!.score {
                // A little room around it, and never a sliver.
                let pad = max(clipped.width, clipped.height) * 0.15
                var r = clipped.insetBy(dx: -pad, dy: -pad)
                let minSide = min(W, H) * 0.2
                if r.width < minSide { r = r.insetBy(dx: -(minSide - r.width) / 2, dy: 0) }
                if r.height < minSide { r = r.insetBy(dx: 0, dy: -(minSide - r.height) / 2) }
                best = (i, r.intersection(CGRect(x: 0, y: 0, width: W, height: H)), score)
            }
        }
        return best.map { ($0.index, $0.rect) }
    }
}
