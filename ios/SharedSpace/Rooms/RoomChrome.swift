import SwiftUI

/// Top bar shared by every tab of a room: back to Rooms, the room name, and the ⋯ menu
/// (Room goals…, Room details, Delete Room… for the host, Leave Room… for the guest).
/// Also shows a banner while the host previews the guest's view.
struct RoomChrome<Trailing: View>: ViewModifier {
    let room: Room
    var showsMenu = false
    @ViewBuilder var trailing: Trailing
    @Environment(SyncEngine.self) private var sync
    @Environment(Router.self) private var router
    @Environment(RoomSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var deleting: Room?
    @State private var leaving: Room?
    @State private var showAccessibilityCheck = false
    @State private var showDesignSystem = false

    private var realRole: Role { room.role(of: sync.userId) }

    func body(content: Content) -> some View {
        content
            // The system large title can't wrap, so at accessibility text sizes the room's name is
            // shown as a wrapping heading instead of being cut off ("Alex's old ro…").
            .appNavigation(room.name, large: !typeSize.isAccessibilitySize)
            .background { TitleMarginGuard() }
            .navigationBarBackButtonHidden()
            .toolbar {
                if typeSize.isAccessibilitySize {
                    ToolbarItem(placement: .principal) { Color.clear.accessibilityHidden(true) }
                }
                ToolbarItem(placement: .topBarLeading) {
                    // While viewing as the other person, Back ends that view and returns to People,
                    // where it was started; otherwise it leaves the room.
                    if session.previewAsGuest {
                        BackButton(label: "Back to my view") {
                            togglePreview()
                            router.roomTab = .people
                        }
                    } else {
                        BackButton(label: "Back to rooms") { router.closeRoom() }
                    }
                }
                .plainToolbarBackground()
                ToolbarItemGroup(placement: .topBarTrailing) {
                    trailing
                    // The ⋯ menu is off: room goals, details, sharing, "View as" and Delete are
                    // rows on the Room tab.
                    if showsMenu { menu }
                }
            }
            .safeAreaInset(edge: .top, spacing: Space.xs) {
                VStack(spacing: 0) {
                    if typeSize.isAccessibilitySize {
                        Text(room.name)
                            .font(.largeTitleText)
                            .foregroundStyle(Color.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Space.page)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if session.previewAsGuest { previewBanner }
                }
            }
            .roomRemoval(deleting: $deleting, leaving: $leaving)
            #if DEBUG
            .sheet(isPresented: $showAccessibilityCheck) { AccessibilityCheckView() }
            .fullScreenCover(isPresented: $showDesignSystem) { DesignSystemGallery() }
            .onAppear { if DemoData.openAccessibilityCheck { showAccessibilityCheck = true } }
            #endif
    }

    private var menu: some View {
        Menu {
            if realRole == .host && !session.previewAsGuest {
                Button("Room goals…", systemImage: "target") { session.showGoals = true }
                Button("Room details", systemImage: "pencil") { session.showSettings = true }
            }
            Button("People & sharing", systemImage: "person.2") { router.roomTab = .people }
            if realRole == .host && room.hasGuest {
                Button(session.previewAsGuest ? "Switch back to my view" : "View as \(room.name(of: .guest))",
                       systemImage: "eye") { togglePreview() }
            }
            #if DEBUG
            Button("Design system", systemImage: "paintpalette") { showDesignSystem = true }
            Button("Accessibility check", systemImage: "checkmark.seal") { showAccessibilityCheck = true }
            #endif
            if !session.previewAsGuest {
                Divider()
                if realRole == .host {
                    Button("Delete Room…", systemImage: "trash", role: .destructive) { deleting = room }
                } else {
                    Button("Leave Room…", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { leaving = room }
                }
            }
        } label: {
            ToolbarIcon(symbol: "ellipsis")
        }
        .accessibilityLabel("Room options")
    }

    private var previewBanner: some View {
        let guest = room.name(of: .guest)
        return AdaptiveStack(spacing: Space.m) {
            Image(systemName: "eye").accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Viewing as \(guest)").font(.detailStrong)
            }
            Spacer()
            Button("Switch back") { togglePreview() }
                .buttonStyle(.app(.neutral, size: .compact))
        }
        .foregroundStyle(Tone.sage.text)
        .padding(.horizontal, Space.page).padding(.vertical, Space.s)
        .background(Tone.sage.fill)
    }

    private func togglePreview() {
        withMotion(reduceMotion: reduceMotion, fade: true) {
            // Stays on the tab it was switched from.
            session.previewAsGuest.toggle()
        }
    }
}

extension View {
    func roomChrome(_ room: Room) -> some View { modifier(RoomChrome(room: room) { EmptyView() }) }
    func roomChrome<T: View>(_ room: Room, @ViewBuilder trailing: () -> T) -> some View {
        modifier(RoomChrome(room: room, trailing: trailing))
    }
}

// MARK: - Delete and leave (used by the room's ⋯ menu and by Home)

/// The confirmations for "Delete Room…" (host) and "Leave Room…" (guest), and what happens after.
private struct RoomRemoval: ViewModifier {
    @Binding var deleting: Room?
    @Binding var leaving: Room?
    @Environment(SyncEngine.self) private var sync
    @Environment(Router.self) private var router

    func body(content: Content) -> some View {
        content
            // Host only: deletes the room and everything in it, here and on the server.
            .sheet(isPresented: present($deleting)) {
                if let room = deleting {
                    ConfirmSheet(title: "Delete this room?",
                                 message: "Its scan, photos, items, decisions and layouts are removed for everyone. This can’t be undone.",
                                 confirmTitle: "Delete room") {
                        deleting = nil
                        delete(room)
                    } onCancel: { deleting = nil }
                }
            }
            .sheet(isPresented: present($leaving)) {
                if let room = leaving {
                    ConfirmSheet(title: "Leave \(room.name)?",
                                 message: "It’s removed from this phone. You can rejoin later with the room code.",
                                 confirmTitle: "Leave room") {
                        leaving = nil
                        Task {
                            await sync.leave(room)
                            router.closeRoom()
                        }
                    } onCancel: { leaving = nil }
                }
            }
    }

    private func present(_ target: Binding<Room?>) -> Binding<Bool> {
        Binding(get: { target.wrappedValue != nil }, set: { if !$0 { target.wrappedValue = nil } })
    }

    private func delete(_ room: Room) {
        // Read everything needed afterwards now: the room object is gone once it's deleted.
        let guest = room.hasGuest ? room.name(of: .guest) : nil
        Task {
            let outcome = await sync.deleteRoom(room)
            router.closeRoom()
            switch outcome {
            case .deleted:
                sync.activity = ActivityEvent(text: "Room deleted", symbol: "trash", status: nil)
            case .queued:
                router.notice = Router.Notice(
                    title: "Deleted from this phone",
                    message: "You’re offline, so the room will be removed from the server\(guest.map { " and from \($0)’s phone" } ?? "") as soon as you’re back online.")
            }
        }
    }
}

/// A destructive confirmation as a bottom sheet: what happens, a filled Brick button, and Cancel.
struct ConfirmSheet: View {
    let title: String
    let message: String
    let confirmTitle: String
    var onConfirm: () -> Void
    var onCancel: () -> Void

    var body: some View {
        FittedSheet {
            Text(title).textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            Text(message).textRole(.body)
            Button(confirmTitle, role: .destructive, action: onConfirm)
                .buttonStyle(.app(.destructive))
                .padding(.top, Space.s)
            Button("Cancel", action: onCancel)
                .buttonStyle(.app(.neutral))
        }
    }
}

/// A short sheet from the bottom, as tall as what's in it: a title, a line or two and buttons.
/// Shared by the confirmations and the room's ⋯ options so they look the same.
struct FittedSheet<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) { content }
            .padding(Space.page)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fittedSheet()
    }
}

extension View {
    /// Sizes the sheet to its content, measured, instead of a fixed height with space left over.
    /// `extra` is for what sits outside the measured content, such as a navigation bar.
    func fittedSheet(extra: CGFloat = 0) -> some View { modifier(FittedSheetHeight(extra: extra)) }
}

/// Height of an inline navigation bar at the top of a sheet, for `fittedSheet(extra:)`.
let sheetNavBarHeight: CGFloat = 56

private struct FittedSheetHeight: ViewModifier {
    var extra: CGFloat
    @State private var height: CGFloat = 300

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            .appSheet()
            .presentationDetents([.height(height + extra)])
    }
}

extension View {
    func roomRemoval(deleting: Binding<Room?>, leaving: Binding<Room?>) -> some View {
        modifier(RoomRemoval(deleting: deleting, leaving: leaving))
    }
}

/// Keeps the large room title off the screen's edge. Opened from a link (Messages, Safari), the
/// navigation bar can be laid out before it's on screen and lose its side margins, leaving the
/// title flush against the left edge. This puts the standard margin back whenever it's missing.
private struct TitleMarginGuard: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = GuardView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        (view as? GuardView)?.check()
    }

    final class GuardView: UIView {
        private var observer: NSObjectProtocol?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            check()
            if window != nil, observer == nil {
                observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                                  object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.check() }
                }
            }
        }

        func check() {
            DispatchQueue.main.async { [weak self] in
                guard let bar = self?.navigationBar, bar.window != nil else { return }
                let margins = bar.directionalLayoutMargins
                guard margins.leading < 8 || margins.trailing < 8 else { return }
                bar.preservesSuperviewLayoutMargins = false
                bar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: margins.top, leading: 16,
                                                                       bottom: margins.bottom, trailing: 16)
                bar.setNeedsLayout()
            }
        }

        private var navigationBar: UINavigationBar? {
            var responder: UIResponder? = self
            while let r = responder {
                if let vc = r as? UIViewController, let nav = vc.navigationController { return nav.navigationBar }
                responder = r.next
            }
            return nil
        }

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
}
