import PhotosUI
import SwiftUI
import UIKit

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
        .fullScreenCover(isPresented: $showCamera) { CameraPicker(onPick: onPick).ignoresSafeArea() }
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
                    Spacer(minLength: 0)
                }
                .padding(Space.page)
                .frame(maxWidth: .infinity, alignment: .leading)
                .appSheet()
                .presentationDetents([.height(CGFloat(132 + 82 * ((CameraPicker.isAvailable ? 2 : 1) + extras.count)))])
            }
            .photoLibraryImport(isPresented: $showLibrary, onPick: onPick)
            .fullScreenCover(isPresented: $showCamera) { CameraPicker(onPick: onPick).ignoresSafeArea() }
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
    func photoSourcePicker(isPresented: Binding<Bool>, onPick: @escaping (UIImage) -> Void) -> some View {
        modifier(PhotoSourcePicker(isPresented: isPresented, onPick: onPick))
    }

    /// The same sheet under another title, with more rows after the photo sources.
    func addSheet(_ title: String, isPresented: Binding<Bool>, extras: [AddSheetRow], asksConsent: Bool = true,
                  onPick: @escaping (UIImage) -> Void) -> some View {
        modifier(PhotoSourcePicker(isPresented: isPresented, title: title, extras: extras, asksConsent: asksConsent, onPick: onPick))
    }
}
