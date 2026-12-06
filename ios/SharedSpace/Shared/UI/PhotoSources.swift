import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

// MARK: - Camera access

/// Whether the app may use the camera, and what to say when it can't.
enum CameraAccess {
    static var status: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }
    /// Turned off for this app in Settings (or by Screen Time).
    static var isDenied: Bool { status == .denied || status == .restricted }
    static let explanation = "Shared Space uses your camera to scan the room and take photos of your things. The photos stay private to your room."

    static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// Shown instead of a blank camera when camera access is off: why the app asks, "Open Settings",
/// and the way to carry on without the camera.
struct CameraDeniedView: View {
    /// The manual way forward for this step ("Enter the size by hand", "Add items by hand"…).
    var alternative: AddSheetRow?

    var body: some View {
        ScrollView {
            VStack(spacing: Space.l) {
                IconCircle(symbol: "camera")
                Text("Camera access is off").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
                Text(CameraAccess.explanation).textRole(.body).multilineTextAlignment(.center)
                VStack(spacing: Space.s) {
                    Button { CameraAccess.openSettings() } label: { Label("Open Settings", systemImage: "gear") }
                        .buttonStyle(.app(.primary))
                    if let alternative {
                        Button(action: alternative.action) { Label(alternative.title, systemImage: alternative.symbol) }
                            .buttonStyle(.app(.neutral))
                    }
                }
                .padding(.top, Space.s)
            }
            .frame(maxWidth: .infinity)
            .padding(Space.page)
            .padding(.top, Space.xxl)
        }
        .pageBackground()
    }
}

/// The camera, full screen: asks for access the first time, shows `CameraDeniedView` when it's
/// off, and otherwise the system camera.
struct CameraCapture: View {
    var onPick: (UIImage) -> Void
    /// The way forward without the camera. Runs once this screen has closed.
    var alternative: AddSheetRow?
    @Environment(\.dismiss) private var dismiss
    @State private var status = CameraAccess.status

    var body: some View {
        Group {
            switch status {
            case .authorized:
                CameraPicker(onPick: onPick).ignoresSafeArea()
            case .notDetermined:
                Color.black.ignoresSafeArea()
                    .task {
                        let granted = await AVCaptureDevice.requestAccess(for: .video)
                        status = granted ? .authorized : .denied
                    }
            default:
                NavigationStack {
                    CameraDeniedView(alternative: alternative.map { alt in
                        AddSheetRow(title: alt.title, symbol: alt.symbol) {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { alt.action() }
                        }
                    })
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
                }
            }
        }
        // Back from Settings with the camera turned on.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            status = CameraAccess.status
        }
    }
}

/// The camera, for "Take a photo". Only offered when the device has one (not in the Simulator).
struct CameraPicker: UIViewControllerRepresentable {
    var onPick: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onPick(image.normalisedUp(maxSide: Size.photoUpload)) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

/// "Take a photo" and "Upload a photo", side by side. Hands back an upright UIImage.
struct PhotoSourceButtons: View {
    var takeTitle = "Take a photo"
    /// With the camera off: the manual way forward. Choosing from the library when nil.
    var alternative: AddSheetRow? = nil
    var onPick: (UIImage) -> Void
    @Environment(\.captureConsent) private var consent
    @State private var showCamera = false
    @State private var showLibrary = false

    var body: some View {
        HStack(spacing: Space.m) {
            if CameraPicker.isAvailable {
                Button { consent { showCamera = true } } label: {
                    choice(takeTitle, detail: "Opens your camera", symbol: "camera")
                }
                .buttonStyle(.plain)
            }
            // A button (not PhotosPicker) so the "Before you scan" notice can come first.
            Button { consent { showLibrary = true } } label: {
                choice("Upload a photo", detail: "From your photo library", symbol: "square.and.arrow.up")
            }
            .buttonStyle(.plain)
        }
        .photoLibraryImport(isPresented: $showLibrary, onPick: onPick)
        .fullScreenCover(isPresented: $showCamera) {
            CameraCapture(onPick: onPick, alternative: alternative ?? AddSheetRow(title: "Choose from library", symbol: "photo.on.rectangle") {
                showLibrary = true
            })
        }
    }

    private func choice(_ title: String, detail: String, symbol: String) -> some View {
        ChoiceTile(title: title, detail: detail, symbol: symbol)
    }
}

/// "Add a photo": a bottom sheet with the two sources as rows. Used wherever a photo is added,
/// so adding one always works the same way.
/// One more row in the "Add" sheet, after the photo sources ("Add by hand").
struct AddSheetRow {
    let title: String
    let symbol: String
    let action: () -> Void
}

private struct PhotoSourcePicker: ViewModifier {
    @Binding var isPresented: Bool
    var title = "Add a photo"
    var extras: [AddSheetRow] = []
    /// Show the privacy notice before the camera or library, where the caller hasn't already.
    var asksConsent = false
    /// With the camera off: the manual way forward. Choosing from the library when nil.
    var cameraAlternative: AddSheetRow? = nil
    var onPick: (UIImage) -> Void
    @Environment(\.captureConsent) private var consent
    @State private var next: Source?
    @State private var nextExtra: Int?
    @State private var showCamera = false
    @State private var showLibrary = false

    private enum Source { case camera, library }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: {
                // Open the camera or library only once this sheet has closed.
                let source = next, extra = nextExtra
                next = nil
                nextExtra = nil
                if let extra, extra < extras.count { extras[extra].action() }
                let open = {
                    switch source {
                    case .camera: showCamera = true
                    case .library: showLibrary = true
                    case nil: break
                    }
                }
                if source != nil, asksConsent { consent { open() } } else { open() }
            }) {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text(title).textRole(.screenTitle).accessibilityAddTraits(.isHeader)
                    VStack(spacing: 0) {
                        if CameraPicker.isAvailable {
                            row("Take a photo", symbol: "camera") { next = .camera; isPresented = false }
                            Hairline(inset: Size.iconCircle + Space.m)
                        }
                        row("Choose from library", symbol: "photo.on.rectangle") { next = .library; isPresented = false }
                        ForEach(extras.indices, id: \.self) { n in
                            Hairline(inset: Size.iconCircle + Space.m)
                            row(extras[n].title, symbol: extras[n].symbol) { nextExtra = n; isPresented = false }
                        }
                    }
                }
                .padding(Space.page)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fittedSheet()
            }
            .photoLibraryImport(isPresented: $showLibrary, onPick: onPick)
            .fullScreenCover(isPresented: $showCamera) {
                CameraCapture(onPick: onPick, alternative: cameraAlternative ?? AddSheetRow(title: "Choose from library", symbol: "photo.on.rectangle") {
                    showLibrary = true
                })
            }
    }

    private func row(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                IconCircle(symbol: symbol)
                Text(title).textRole(.bodyStrong)
                Spacer()
                RowChevron()
            }
            .padding(.vertical, Space.m)
            .frame(minHeight: Size.row + Space.l)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// Shows the "Add a photo" sheet (camera or library) and hands back the picked image.
    func photoSourcePicker(isPresented: Binding<Bool>, cameraAlternative: AddSheetRow? = nil,
                           onPick: @escaping (UIImage) -> Void) -> some View {
        modifier(PhotoSourcePicker(isPresented: isPresented, cameraAlternative: cameraAlternative, onPick: onPick))
    }

    /// The same sheet under another title, with more rows after the photo sources.
    func addSheet(_ title: String, isPresented: Binding<Bool>, extras: [AddSheetRow], asksConsent: Bool = true,
                  cameraAlternative: AddSheetRow? = nil, onPick: @escaping (UIImage) -> Void) -> some View {
        modifier(PhotoSourcePicker(isPresented: isPresented, title: title, extras: extras, asksConsent: asksConsent,
                                   cameraAlternative: cameraAlternative, onPick: onPick))
    }

    /// "Add a photo" of one object: camera or library, then a square crop so the object fills
    /// the thumbnail. Hands back the cropped picture.
    func itemPhotoPicker(isPresented: Binding<Bool>, asksConsent: Bool = true,
                         onPick: @escaping (UIImage) -> Void) -> some View {
        modifier(ItemPhotoPicker(isPresented: isPresented, asksConsent: asksConsent, onPick: onPick))
    }
}

private struct ItemPhotoPicker: ViewModifier {
    @Binding var isPresented: Bool
    var asksConsent: Bool
    var onPick: (UIImage) -> Void
    @State private var cropping: Cropping?

    private struct Cropping: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    func body(content: Content) -> some View {
        content
            .modifier(PhotoSourcePicker(isPresented: $isPresented, asksConsent: asksConsent) { image in
                // Once the camera or library has finished closing.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { cropping = Cropping(image: image) }
            })
            .sheet(item: $cropping) { target in
                PhotoCropSheet(image: target.image) { cropped in
                    cropping = nil
                    onPick(cropped)
                }
            }
    }
}

/// "Fit the object": drag and pinch the photo inside a square, then "Use photo". The square is
/// what the thumbnail shows.
struct PhotoCropSheet: View {
    let image: UIImage
    var onDone: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var zoomAtStart: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var offsetAtStart: CGSize = .zero
    private static let maxZoom: CGFloat = 4

    /// The photo turned upright once, so the crop matches what's on screen.
    private let upright: UIImage

    init(image: UIImage, onDone: @escaping (UIImage) -> Void) {
        self.image = image
        self.onDone = onDone
        upright = image.imageOrientation == .up ? image : image.normalisedUp()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: Space.l) {
                Text("Move and zoom so the object fills the square.").textRole(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                GeometryReader { geo in
                    let side = min(geo.size.width, geo.size.height)
                    let shown = displaySize(side: side)
                    Image(uiImage: upright)
                        .resizable()
                        .frame(width: shown.width, height: shown.height)
                        .offset(offset)
                        .frame(width: side, height: side)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
                            .strokeBorder(Color.outlineStrong, lineWidth: Stroke.regular))
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    offset = clamped(CGSize(width: offsetAtStart.width + value.translation.width,
                                                            height: offsetAtStart.height + value.translation.height), side: side)
                                }
                                .onEnded { _ in offsetAtStart = offset }
                                .simultaneously(with: MagnifyGesture()
                                    .onChanged { value in
                                        zoom = min(max(zoomAtStart * value.magnification, 1), Self.maxZoom)
                                        offset = clamped(offset, side: side)
                                    }
                                    .onEnded { _ in zoomAtStart = zoom; offsetAtStart = offset })
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityElement()
                        .accessibilityLabel("Photo crop")
                        .accessibilityValue("Zoom \(Int((zoom * 100).rounded())) percent")
                        .accessibilityAdjustableAction { direction in
                            zoom = min(max(zoom + (direction == .increment ? 0.25 : -0.25), 1), Self.maxZoom)
                            zoomAtStart = zoom
                            offset = clamped(offset, side: side)
                            offsetAtStart = offset
                        }
                        .onAppear { cropSide = side }
                        .onChange(of: side) { _, new in cropSide = new }
                }
                .aspectRatio(1, contentMode: .fit)
                Spacer(minLength: 0)
            }
            .padding(Space.page)
            .appSheet()
            .appNavigation("Fit the object")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Use photo") { onDone(cropped()) } }
            }
        }
        .presentationDetents([.large])
    }

    @State private var cropSide: CGFloat = 300

    /// The photo's size on screen: filling the square at zoom 1.
    private func displaySize(side: CGFloat) -> CGSize {
        let w = upright.size.width, h = upright.size.height
        guard w > 0, h > 0 else { return CGSize(width: side, height: side) }
        let fill = max(side / w, side / h) * zoom
        return CGSize(width: w * fill, height: h * fill)
    }

    /// Keeps the square covered by the photo.
    private func clamped(_ value: CGSize, side: CGFloat) -> CGSize {
        let shown = displaySize(side: side)
        let maxX = max(0, (shown.width - side) / 2), maxY = max(0, (shown.height - side) / 2)
        return CGSize(width: min(max(value.width, -maxX), maxX), height: min(max(value.height, -maxY), maxY))
    }

    /// The part of the photo inside the square.
    private func cropped() -> UIImage {
        let picture = upright
        guard let cg = picture.cgImage else { return picture }
        let side = cropSide
        let shown = displaySize(side: side)
        let perPoint = CGFloat(cg.width) / shown.width
        let x = (shown.width / 2 - offset.width - side / 2) * perPoint
        let y = (shown.height / 2 - offset.height - side / 2) * perPoint
        let rect = CGRect(x: x, y: y, width: side * perPoint, height: side * perPoint).integral
            .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard let cut = cg.cropping(to: rect) else { return picture }
        return UIImage(cgImage: cut)
    }
}

/// The little "Add photo" button on an object's thumbnail, for objects the scan didn't photograph.
struct AddPhotoBadge: View {
    let name: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "camera.fill")
                .font(.badge)
                .foregroundStyle(Color.onAccent)
                .frame(width: Size.tick, height: Size.tick)
                .background(Color.accent, in: Circle())
                .overlay(Circle().strokeBorder(Color.surface, lineWidth: Stroke.regular))
                .frame(width: Size.tapTarget, height: Size.tapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a photo of \(name)")
    }
}

extension View {
    /// Places the "Add photo" button on a thumbnail's corner when `show` is true.
    func addPhotoBadge(_ show: Bool, name: String, action: @escaping () -> Void) -> some View {
        overlay(alignment: .bottomTrailing) {
            if show {
                AddPhotoBadge(name: name, action: action).offset(x: Space.m, y: Space.m)
            }
        }
    }
}
