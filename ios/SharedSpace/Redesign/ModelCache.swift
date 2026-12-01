import Metal
import Observation
import RealityKit
import SceneKit
import SwiftUI

/// Catalogue furniture models (Resources/Furniture/*.usdz), loaded from disk once and copied for each
/// use. Views that read `revision` redraw when a model finishes loading.
@MainActor
@Observable
final class ModelCache {
    static let shared = ModelCache()

    /// Bumped each time a model finishes loading.
    private(set) var revision = 0
    @ObservationIgnored private var templates: [String: Entity] = [:]
    @ObservationIgnored private var pending: [String: Task<Entity?, Never>] = [:]

    /// A copy of a model that's already loaded, or nil (then call `load`).
    func cached(_ file: String) -> Entity? { templates[file]?.clone(recursive: true) }

    /// A copy of the model, loading it first if needed. Loads in the background; nil if it's missing.
    func load(_ file: String) async -> Entity? {
        if let template = templates[file] { return template.clone(recursive: true) }
        let task = pending[file] ?? Task { @MainActor in
            guard let url = FurnitureCatalog.modelURL(file) else { return nil }
            return try? await Entity(contentsOf: url)
        }
        pending[file] = task
        guard let template = await task.value else { return nil }
        pending[file] = nil
        if templates[file] == nil {
            templates[file] = template
            revision += 1
        }
        return template.clone(recursive: true)
    }

    func preload(_ files: some Sequence<String>) async {
        for file in files where templates[file] == nil { _ = await load(file) }
    }

    /// Scales a model to a piece's width (x), height (y) and depth (z) in metres, centred, standing
    /// on y = 0, so it appears at the catalogue's true size whatever size it was made at.
    static func fit(_ model: Entity, w: Float, h: Float, d: Float) {
        let b = model.visualBounds(relativeTo: nil)
        let e = b.extents
        guard e.x > 0, e.y > 0, e.z > 0 else { return }
        let s = SIMD3<Float>(w / e.x, h / e.y, d / e.z)
        model.scale *= s
        model.position = [-b.center.x * s.x, -b.min.y * s.y, -b.center.z * s.z]
    }
}

// MARK: - Pictures of the furniture

/// A picture of each catalogue piece, so people can see what it looks like before adding it.
///
/// * A real product photo is used when there is one: put `<piece id>.jpg` (or .png) in
///   Resources/Furniture next to the model, e.g. `abo-B07HSJDN75.jpg`.
/// * Otherwise the piece's own 3D model is photographed, once, and kept in Caches.
/// Views that read `revision` redraw when a picture is ready.
@MainActor
@Observable
final class PieceImages {
    static let shared = PieceImages()

    private(set) var revision = 0
    @ObservationIgnored private var images: [String: UIImage] = [:]
    @ObservationIgnored private var started: Set<String> = []
    @ObservationIgnored private let renderer = ModelPhotographer()

    /// The picture, or nil while it's being made (or when the piece has no model).
    func image(for piece: CatalogPiece) -> UIImage? {
        if let hit = images[piece.id] { return hit }
        if let photo = Self.productPhoto(piece.id) {
            images[piece.id] = photo
            return photo
        }
        guard let model = piece.model, !started.contains(piece.id) else { return nil }
        started.insert(piece.id)
        let id = piece.id
        let cache = Self.cacheURL(id)
        Task {
            let image: UIImage?
            if let data = try? Data(contentsOf: cache), let saved = UIImage(data: data) {
                image = saved
            } else if let url = FurnitureCatalog.modelURL(model) {
                image = await renderer.photograph(url)
                if let png = image?.pngData() { try? png.write(to: cache, options: .atomic) }
            } else {
                image = nil
            }
            if let image {
                images[id] = image
                revision += 1
            }
        }
        return nil
    }

    /// True when the picture is a real product photo (not drawn from the 3D model).
    func isProductPhoto(_ piece: CatalogPiece) -> Bool { Self.productURL(piece.id) != nil }

    private static func productURL(_ id: String) -> URL? {
        for ext in ["jpg", "jpeg", "png", "webp"] {
            if let url = Bundle.main.url(forResource: id, withExtension: ext, subdirectory: "Furniture") { return url }
        }
        return nil
    }

    private static func productPhoto(_ id: String) -> UIImage? {
        productURL(id).flatMap { UIImage(contentsOfFile: $0.path(percentEncoded: false)) }
    }

    private static func cacheURL(_ id: String) -> URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "FurniturePictures-v1", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "\(id).png")
    }
}

/// Photographs a USDZ model off screen with SceneKit: three-quarter view from the front right,
/// soft studio light, on a light backdrop. One at a time, off the main thread.
actor ModelPhotographer {
    private lazy var renderer: SCNRenderer? = MTLCreateSystemDefaultDevice().map { SCNRenderer(device: $0, options: nil) }

    func photograph(_ url: URL, side: CGFloat = 480) -> UIImage? {
        guard let renderer, let scene = try? SCNScene(url: url, options: [.checkConsistency: false]) else { return nil }
        let (lo, hi) = scene.rootNode.boundingBox
        let size = SCNVector3(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
        guard size.x > 0, size.y > 0, size.z > 0 else { return nil }
        let center = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
        let radius = sqrt(size.x * size.x + size.y * size.y + size.z * size.z) / 2

        scene.background.contents = UIColor(red: 0.95, green: 0.94, blue: 0.92, alpha: 1)

        let camera = SCNCamera()
        camera.fieldOfView = 30
        camera.zNear = Double(radius) * 0.05
        camera.zFar = Double(radius) * 20
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        let fov = Float(camera.fieldOfView) * .pi / 180
        let distance = radius / sin(fov / 2) * 1.02
        var dir = SIMD3<Float>(0.62, 0.48, 1)
        dir = simd_normalize(dir)
        cameraNode.simdPosition = SIMD3(center.x, center.y, center.z) + dir * distance
        cameraNode.simdLook(at: SIMD3(center.x, center.y, center.z))
        scene.rootNode.addChildNode(cameraNode)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 550
        scene.rootNode.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 1100
        key.simdPosition = SIMD3(center.x, center.y, center.z) + SIMD3(2, 4, 3) * radius
        key.simdLook(at: SIMD3(center.x, center.y, center.z))
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 450
        fill.simdPosition = SIMD3(center.x, center.y, center.z) + SIMD3(-3, 2, 1) * radius
        fill.simdLook(at: SIMD3(center.x, center.y, center.z))
        scene.rootNode.addChildNode(fill)

        renderer.scene = scene
        renderer.pointOfView = cameraNode
        return renderer.snapshot(atTime: 0, with: CGSize(width: side, height: side), antialiasingMode: .multisampling4X)
    }
}
