import RoomPlan
import SwiftUI

/// Creating a room, one question per step:
/// what to do (sort, plan or both) → which room (its name, what it is now and what it will be) →
/// measure it (scan, or by hand) → photos (only when sorting a room that was drawn, not scanned) →
/// check what's in it. Ends with "Create room", which goes straight into the room. The second step
/// asks whose things are in it; if they aren't only yours, the invite comes up once as the room opens.
struct NewRoomFlow: View {
    /// Called with the new room, and the tab to open it on (nil = its usual first tab).
    /// A setup saved earlier with "Save as draft": opens on the step it was left at, filled in.
    var draft: SetupDraft? = nil
    /// Called with the new room, and whether to offer the invite as it opens.
    var onCreate: (Room, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var sync
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var step = 0
    /// Which way the last step change went, for the slide between steps.
    @State private var forward = true
    @State private var myName = Identity.name
    @State private var roomName = ""
    @State private var currentUse = ""
    @State private var futureUse = ""
    @State private var otherUse = false
    @State private var otherCurrent = false
    @State private var showPhotoSources = false
    /// "Find objects" opened itself once for the photos (so the step starts with suggestions).
    @State private var autoFound = false
    /// The draft this setup was opened from or saved as, so saving again replaces it.
    @State private var draftId: UUID?
    @State private var restored = false
    /// Photos still to go through for objects, after the one on screen.
    @State private var findQueue: [Int] = []
    /// "Whose things are in this room?" Asked once, early; sets each item's owner and whether
    /// the invite is offered when the room opens.
    @State private var things: Things?
    @State private var guestName = ""

    enum Things { case mine, theirs, both }

    /// Who a newly listed thing belongs to, from that answer.
    private var defaultOwner: Owner { things == .theirs ? .guest : .host }
    /// The size step: chose to enter the size by hand instead of scanning.
    @State private var manualSize = false
    /// The size step is showing its first screen: scan, or by hand. Back returns to it.
    @State private var sizeChoiceOpen = true
    /// Which way was picked on that first screen (nothing until tapped).
    @State private var sizeRoute: SizeRoute?
    /// "Add items" on the Find objects step: a photo, or by hand.
    @State private var showAddItems = false
    /// A pin being added to the photo by hand, while it's dragged onto the object.
    @State private var placingPin: CGPoint?
    @State private var placingId = UUID()

    enum SizeRoute { case scan, hand }
    @State private var sortGoal = false
    @State private var planGoal = false
    @State private var shape = RoomShape.rectangle(width: 340, length: 380)
    private var width: Double { shape.bounds.maxX }
    private var length: Double { shape.bounds.maxZ }
    @State private var height = 250.0
    @State private var measured = false
    @State private var photos: [UIImage] = []
    @State private var photoIndex = 0
    @State private var items: [Draft] = []
    @State private var editing: DraftEdit?
    @State private var problem: String?
    @State private var showScan = false
    @State private var captured: CapturedRoom?
    /// "Before you scan" was accepted during this flow; remembered for the room once it's created.
    @State private var agreedToCapture = false
    @State private var findIn: Int?
    @State private var showHowDetectionWorks = false
    private let askName = Identity.name.isEmpty

    static let currentOptions = ["Bedroom", "Office", "Storage room", "Living room", "Spare room"]
    static let futureOptions = ["Study", "Guest room", "Bedroom", "Home office", "Home gym", "Still deciding"]
    static let presets: [(String, Double, Double)] = [
        ("Box room", 240, 280), ("Small bedroom", 300, 340), ("Double bedroom", 340, 380), ("Large room", 420, 460),
    ]
    private let units = UnitSystem.feet

    /// A thing listed before the room exists.
    struct Draft: Identifiable {
        let id = UUID()
        var name: String
        var owner: Owner
        var pin: CGPoint?
        var photo = 0
        /// Found by the LiDAR scan: real size and position.
        var scanned: ScanResult.Object?
        /// Set for photo suggestions ("TV" → Television), so the name doesn't have to be guessed.
        var category: ItemCategory? = nil
        /// Added by hand on "Check the scan" (replaced if the room is scanned again).
        var fromScanCheck = false
        /// A photo of the thing, added by hand in "Add an item".
        var image: UIImage? = nil
    }

    struct DraftEdit: Identifiable {
        let id = UUID()
        var index: Int?
        var pin: CGPoint?
        var photo = 0
        /// A picture just taken of the object being added.
        var image: UIImage?
    }

    private enum Step: String { case goals, people, details, size, photos, review, confirm }

    /// There are things to list when the room is being sorted, or a scan found furniture.
    private var hasItems: Bool { sortGoal || items.contains { $0.scanned != nil } }

    /// A LiDAR scan already shows the room and found its furniture (with a picture of each), so
    /// the photo step is only for rooms that were drawn by hand.
    private var steps: [Step] {
        // What you want to do, then which room (and who you are), then whose things are in it.
        [.goals, .details, .people, .size]
            // After a scan there are no photo steps: its room and objects were checked in the scan.
            + (hasItems && captured == nil ? [.photos, .review] : [])
            + [.confirm]
    }
    private var stepCount: Int { steps.count }
    /// Goals, room, people, size, check the room, check the objects, review.
    static let scanTrackSteps = 7
    private var current: Step { steps[min(step, steps.count - 1)] }

    private var heading: String {
        switch current {
        case .goals: "What do you want to do?"
        case .people: "Whose things are in this room?"
        case .details: "Which room is it?"
        case .size: "Set the room size"
        case .photos: "Add photos to find what’s in the room"
        case .review: "Find objects in the room"
        case .confirm: "Review"
        }
    }

    /// On a phone that can scan, the size step first asks how: scan, or enter it by hand.
    private var needsSizeChoice: Bool {
        current == .size && DeviceCapabilities.canScanRooms && sizeChoiceOpen
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    progress
                    // Each step slides in from the side it comes from and fades up; the one
                    // leaving fades out underneath. Reduce Motion: a plain fade.
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: Space.xxl) {
                            Text(heading).font(.screenTitle).accessibilityAddTraits(.isHeader)
                                .accessibilityLabel("\(heading) Step \(step + 1) of \(stepCount).")
                            switch current {
                            case .goals: goalsStep
                            case .people: peopleStep
                            case .details: detailsStep
                            case .size: sizeStep
                            case .photos: photosStep
                            case .review: reviewStep
                            case .confirm: confirmStep
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(step)
                        .transition(Motion.transition(
                            .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                                        removal: .opacity),
                            reduceMotion: reduceMotion))
                    }
                    if let problem {
                        Text(problem).textRole(.error)
                    }
                }
                .pagePadding()
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissesKeyboardOnTap()
            .pageBackground()
            .safeAreaInset(edge: .bottom) { footer.hidesWithKeyboard() }
            .appNavigation("New room")
            .toolbar {
                // One control, same size and place on every step. The bars under it show progress.
                ToolbarItem(placement: .cancellationAction) {
                    if step > 0 {
                        BackButton {
                            forward = false
                            withMotion(Motion.screen, reduceMotion: reduceMotion) {
                                // From the drawing (or a finished scan), Back first returns to
                                // "scan or by hand", so the other way is still open.
                                if current == .size && DeviceCapabilities.canScanRooms && !sizeChoiceOpen {
                                    sizeChoiceOpen = true
                                } else {
                                    step -= 1
                                }
                                problem = nil
                            }
                        }
                    }
                }
                .plainToolbarBackground()
                // Leaving is possible from every step. With anything entered, it's kept as a draft.
                ToolbarItem(placement: .confirmationAction) {
                    BackButton(label: "Close", symbol: "xmark") {
                        if hasEntered { saveDraft() } else { dismiss() }
                    }
                }
                .plainToolbarBackground()
            }
            .onAppear { restoreDraft() }
            // Closing the app part-way keeps what's entered, as a draft (saved again on each close).
            .onChange(of: scenePhase) { _, phase in
                if phase == .background && hasEntered { writeDraft() }
            }
            #if DEBUG
            .onAppear {
                if DemoData.newRoomStep == "photos", step == 0 {
                    roomName = "Study"
                    sortGoal = true
                    step = steps.firstIndex(of: .photos) ?? step
                }
            }
            #endif
            // Inside the notice below, so a photo added here asks for it first.
            .addSheet("Add an object", isPresented: $showAddItems,
                      extras: photos.isEmpty ? [] : [AddSheetRow(title: "Pin it on this photo", symbol: "mappin.and.ellipse") {
                          // A pin to drag onto the object, then name.
                          placingPin = CGPoint(x: 0.5, y: 0.5)
                      }], cameraAlternative: addByHand) { image in
                // A photo of one object: its sheet opens with the picture in place and a name suggested.
                editing = DraftEdit(image: image)
            }
            .captureConsent(isAgreed: { agreedToCapture }) { agreedToCapture = true }
            .fullScreenCover(isPresented: $showScan) {
                // Scanning is its own track: scan, check the room, check the objects, then Review.
                ScanFlowView(ownerChoices: things == .both ? namedOwnerChoices : [],
                             progress: (count: Self.scanTrackSteps, current: 4),
                             onEnterByHand: {
                                 // Camera off: draw the room and type its size instead.
                                 measured = true
                                 forward = true
                                 sizeRoute = .hand
                                 withMotion(Motion.screen, reduceMotion: reduceMotion) { manualSize = true; sizeChoiceOpen = false }
                             }) { result, room in
                    shape = result.shape
                    height = result.heightCm
                    measured = true
                    captured = room
                    sizeChoiceOpen = false
                    sizeRoute = .hand   // back on the first screen, "Keep this scan" is the one picked
                    items.removeAll { $0.scanned != nil || $0.fromScanCheck }
                    items += result.objects.map { Draft(name: $0.name, owner: $0.owner ?? defaultOwner, scanned: $0) }
                    items += result.added.map {
                        Draft(name: $0.name, owner: $0.owner ?? defaultOwner, category: $0.category, fromScanCheck: true, image: $0.photo)
                    }
                    // Straight to Review: goals, room, people and size come before it.
                    forward = true
                    step = 4
                }
            }
            .sheet(isPresented: Binding(get: { findIn != nil }, set: { if !$0 { findIn = nil; findNextPhoto() } })) {
                if let index = findIn, photos.indices.contains(index) {
                    DetectionReviewSheet(image: photos[index], existing: existingThings(on: index),
                                         ownerChoices: things == .both ? namedOwnerChoices : [], defaultOwner: defaultOwner,
                                         title: photos.count > 1 ? "Photo \(index + 1) of \(photos.count)" : "Find objects") { chosen, owner in
                        addSuggestions(chosen, photo: index, owner: owner)
                    }
                }
            }
            .sheet(item: $editing) { edit in
                DraftItemSheet(draft: edit.index.map { items[$0] }, number: edit.index.map { $0 + 1 },
                               showPrivacyNote: !agreedToCapture, defaultOwner: defaultOwner,
                               asksOwner: things == .both, newImage: edit.image, ownerChoices: namedOwnerChoices) { result in
                    if let i = edit.index {
                        if let result {
                            items[i].name = result.name; items[i].owner = result.owner; items[i].image = result.image
                        } else {
                            items.remove(at: i)
                        }
                    } else if let result {
                        items.append(Draft(name: result.name, owner: result.owner, pin: edit.pin, photo: edit.photo, image: result.image))
                        placingPin = nil
                    }
                }
            }
        }
    }

    // MARK: Steps

    private var progress: some View {
        // After a scan, Review is the seventh step: the two scan checks come before it.
        ProgressSegments(count: captured != nil ? Self.scanTrackSteps : stepCount,
                         current: captured != nil && current == .confirm ? Self.scanTrackSteps - 1 : step)
            .animation(reduceMotion ? nil : Motion.screen, value: step)
    }

    /// Asked once the room and the person setting it up are named, so "their name" follows
    /// "your name". Nothing is sent here: the invite is offered once the room exists.
    private var peopleStep: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.s) {
                PickRow(title: "Mine", symbol: "person", isSelected: things == .mine) { things = .mine }
                PickRow(title: SortRules.someoneElses, symbol: "person.2", isSelected: things == .theirs) { things = .theirs }
                PickRow(title: "Both", symbol: "person.3", isSelected: things == .both) { things = .both }
            }
            if things == .theirs || things == .both {
                field("Their first name", text: $guestName, content: .givenName)
                    .padding(.top, Space.xl)
            }
        }
    }

    private var goalsStep: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Pick one or both.").textRole(.secondary)
            GoalPicker(sort: $sortGoal, plan: $planGoal)
        }
    }

    private var detailsStep: some View {
        VStack(alignment: .leading, spacing: Space.xxl) {
            field("Room name", text: $roomName)
            if askName { field("Your name", text: $myName, content: .givenName) }
            // Pills choose in place: one tap each, nothing opens. "Other" shows a field under them.
            // Each question sits in its own card.
            useChips("Now it’s a", options: Self.currentOptions, value: $currentUse, other: $otherCurrent,
                     otherLabel: "What the room is now")
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(padding: Space.l)
            if planGoal {
                useChips("Becoming a", options: Self.futureOptions, value: $futureUse, other: $otherUse,
                         otherLabel: "What the room will become")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card(padding: Space.l)
            }
        }
    }

    private func useChips(_ label: String, options: [String], value: Binding<String>, other: Binding<Bool>,
                          otherLabel: String) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionLabel(label)
            FlowLayout {
                ForEach(options + ["Other"], id: \.self) { option in
                    let isOther = option == "Other"
                    let on = isOther ? other.wrappedValue : (!other.wrappedValue && value.wrappedValue == option)
                    AppChip(title: option, symbol: isOther ? "plus" : nil, isSelected: on) {
                        if isOther {
                            other.wrappedValue.toggle()
                            value.wrappedValue = ""
                        } else {
                            other.wrappedValue = false
                            value.wrappedValue = on ? "" : option
                        }
                    }
                }
            }
            if other.wrappedValue {
                TextField("", text: value)
                    .textFieldStyle(.app)
                    .accessibilityLabel(otherLabel)
            }
        }
    }

    /// Two ways to measure, kept apart: scan (the main one), or by hand. The drawing tools only
    /// appear after choosing "by hand", or after a scan so it can be corrected.
    private var sizeStep: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            if needsSizeChoice {
                // Two routes, and what each one leads to. Scanning skips the photo steps.
                VStack(alignment: .leading, spacing: Space.l) {
                    routeCard(.scan, title: captured == nil ? "Scan the room" : "Scan again", symbol: "viewfinder",
                              line: "Walk around with your iPhone. It builds a model of the room and finds what’s in it.",
                              steps: ["Scan", "Check the room", "Check the objects"])
                    routeCard(.hand, title: captured == nil ? "Enter the size by hand" : "Keep this scan",
                              symbol: captured == nil ? "ruler" : "checkmark.square",
                              line: captured == nil ? "Draw the room, then add photos to find what’s in it." : "Fix anything it got wrong.",
                              steps: captured == nil ? ["Draw", "Add photos", "Find objects"] : ["Check the drawing", "Done"])
                }
            } else {
                // Only the drawing. Scanning (again) is one Back away, on the first screen.
                ShapeEditor(shape: $shape, units: units, showsSummary: false)
            }
        }
    }

    /// One of the two ways to size the room: an icon, a line, and the steps that follow it.
    private func routeCard(_ route: SizeRoute, title: String, symbol: String, line: String, steps: [String]) -> some View {
        let on = sizeRoute == route
        let shape = RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
        return Button { sizeRoute = route } label: {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(alignment: .top, spacing: Space.l) {
                    Image(systemName: symbol)
                        .font(.screenTitle)
                        .dynamicTypeSize(...Size.iconTypeLimit)
                        .foregroundStyle(on ? Color.onAccent : Color.accent)
                        .frame(width: Size.thumbnail, height: Size.thumbnail)
                        .background(on ? Color.onAccent.opacity(0.18) : Color.tintSage,
                                    in: RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(title).font(.cardTitle).foregroundStyle(on ? Color.onAccent : Color.textPrimary)
                        Text(line).font(.detail).foregroundStyle(on ? Color.onAccent : Color.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    TickBadge(isOn: on, onAccentFill: true)
                }
                FlowLayout(spacing: Space.s) {
                    ForEach(steps.indices, id: \.self) { n in
                        HStack(spacing: Space.xs) {
                            Text(steps[n])
                                .font(.badge)
                                .padding(.horizontal, Space.m)
                                .padding(.vertical, Space.s)
                                .background(on ? Color.onAccent.opacity(0.18) : Color.surfaceMuted, in: Capsule())
                            if n < steps.count - 1 {
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                            }
                        }
                        .foregroundStyle(on ? Color.onAccent : Color.textSecondary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Then: " + steps.joined(separator: ", "))
            }
            .padding(Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if on { shape.fill(Color.accent) } else { shape.fill(Color.surface).elevation(.card) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private var photosStep: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            // Only rooms drawn by hand get here: a scanned room already has its furniture.
            // The detail (on-device detection, what's checked) is behind the info button.
            HStack(alignment: .top, spacing: Space.xs) {
                Text("You check each item before it’s added.")
                    .textRole(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { showHowDetectionWorks = true } label: {
                    Image(systemName: "info.circle")
                        .font(.button)
                        .foregroundStyle(Color.accent)
                        .dynamicTypeSize(...Size.iconTypeLimit)
                        .frame(width: Size.tapTarget, height: Size.tapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("How this works")
                .padding(.top, -Space.m)
            }
            .alert(DetectionCopy.howTitle, isPresented: $showHowDetectionWorks) {
                Button("Got it", role: .cancel) {}
            } message: {
                Text(DetectionCopy.howMessage)
            }
            if photos.isEmpty {
                // One target. It opens the "Add a photo" sheet (camera or library).
                ConsentGatedButton { showPhotoSources = true } label: {
                    let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    VStack(spacing: Space.s) {
                        Image(systemName: "plus").font(.screenTitle)
                        Text("Add photos").font(.bodyStrong)
                    }
                    .foregroundStyle(Color.iconNeutral)
                    .frame(maxWidth: .infinity, minHeight: Size.row * 4)
                    .overlay(shape.strokeBorder(Color.outline, style: StrokeStyle(lineWidth: Stroke.regular, dash: Stroke.dashed)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
            } else {
                // The × is on the photo it removes; the + is the last tile in the strip.
                gallery(withPins: false, editable: true)
            }
        }
        .photoSourcePicker(isPresented: $showPhotoSources, cameraAlternative: addByHand) { image in
            photos.append(image)
            photoIndex = photos.count - 1
        }
    }

    /// With the camera off: on to "Find objects" and type the first one in.
    private var addByHand: AddSheetRow {
        AddSheetRow(title: "Add items by hand", symbol: "square.and.pencil") {
            if current == .photos {
                forward = true
                withMotion(Motion.screen, reduceMotion: reduceMotion) { step += 1 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { editing = DraftEdit() }
        }
    }

    private func removePhoto(_ index: Int) {
        guard photos.indices.contains(index) else { return }
        photos.remove(at: index)
        items.removeAll { $0.photo == index && $0.scanned == nil && $0.pin != nil }
        for k in items.indices where items[k].photo > index { items[k].photo -= 1 }
        photoIndex = max(0, min(photoIndex, photos.count - 1))
    }

    /// "Find objects in the room": turn the photos (or the scan) into a list of things. The action
    /// sits above the photo it acts on, and adding by hand is the last row of the list.
    private var reviewStep: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if !photos.isEmpty {
                gallery(withPins: true, editable: false, findsObjects: true)
            }
            if captured != nil, !items.contains(where: { $0.scanned != nil }) {
                Text("The scan didn’t find any furniture.").textRole(.secondary)
            }
            // The list's heading: how many, and the one way to add (a photo of an object, or by hand).
            HStack(spacing: Space.m) {
                Text(items.isEmpty ? "Objects" : "\(items.count) \(items.count == 1 ? "object" : "objects")")
                    .textRole(.label)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { showAddItems = true } label: { Label("Add", systemImage: "plus") }
                    .buttonStyle(.app(.neutral, size: .compact))
                    .accessibilityLabel("Add an object")
            }
            VStack(spacing: Space.xs) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    Button { editing = DraftEdit(index: i) } label: {
                        HStack(spacing: Space.m) {
                            NumberBadge(number: i + 1, size: Size.tick)
                            if let o = item.scanned {
                                Group {
                                    if let photo = o.photo {
                                        Image(uiImage: photo).resizable().scaledToFill()
                                    } else {
                                        CategoryGlyph(category: o.category, side: Size.thumbnail)
                                    }
                                }
                                .frame(width: Size.thumbnail, height: Size.thumbnail)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                                .accessibilityHidden(true)
                            } else if let image = item.image {
                                Image(uiImage: image).resizable().scaledToFill()
                                    .frame(width: Size.thumbnail, height: Size.thumbnail)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                                    .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text(item.name).textRole(.bodyStrong)
                                if let detail = detailLine(item) { Text(detail).textRole(.secondary) }
                            }
                            Spacer()
                            RowChevron()
                        }
                        .padding(.vertical, Space.m)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if i < items.count - 1 { Hairline() }
                }
            }
            .card(padding: Space.m)
            .opacity(items.isEmpty ? 0 : 1)
            .frame(height: items.isEmpty ? 0 : nil)
        }
        .onAppear {
            // Open with suggestions: run "Find objects" once for the first photo. Nothing is added
            // until each one is checked in that sheet.
            if !autoFound, !photos.isEmpty, !items.contains(where: { $0.pin != nil }) {
                autoFound = true
                photoIndex = 0
                // Every photo is gone through, one after the other, with no extra press.
                findQueue = Array(photos.indices.dropFirst())
                findIn = 0
            }
        }
    }

    /// "Review": every answer on one line. A row goes back to its step.
    private var confirmStep: some View {
        VStack(spacing: 0) {
            reviewRow("Goal", sortGoal && planGoal ? "Sort and plan" : (sortGoal ? "Sort objects" : "Plan the room"), .goals)
            Hairline(inset: Space.xl)
            reviewRow("Room", roomName.trimmed, .details)
            Hairline(inset: Space.xl)
            reviewRow("Use", useSummary, .details)
            Hairline(inset: Space.xl)
            reviewRow("Things", thingsSummary, .people)
            Hairline(inset: Space.xl)
            reviewRow("Size", "\(units.roomLength(width)) × \(units.roomLength(length))", .size)
            if steps.contains(.photos) {
                Hairline(inset: Space.xl)
                reviewRow("Photos", "\(photos.count)", .photos)
            }
            if steps.contains(.review) {
                Hairline(inset: Space.xl)
                reviewRow("Objects", "\(items.count)", .review)
            } else if captured != nil {
                // Checked in the scan; shown here as a fact.
                Hairline(inset: Space.xl)
                HStack(spacing: Space.m) {
                    Text("Objects").font(.bodyStrong).foregroundStyle(Color.textPrimary)
                    Spacer()
                    Text("\(items.count)").font(.detail).foregroundStyle(Color.textSecondary)
                }
                .padding(.horizontal, Space.xl)
                .frame(minHeight: Size.row)
            }
        }
        .card(padding: 0)
    }

    private var thingsSummary: String {
        switch things {
        case .theirs: "\(guestName.trimmed)’s"
        case .both: "Yours and \(guestName.trimmed)’s"
        default: "Yours"
        }
    }

    private var useSummary: String {
        let now = currentUse.trimmed, next = futureUse.trimmed
        if now.isEmpty && next.isEmpty { return "Not chosen" }
        if now.isEmpty { return next }
        return next.isEmpty ? now : "\(now) to \(next.lowercased())"
    }

    private func reviewRow(_ label: String, _ value: String, _ target: Step) -> some View {
        Button {
            forward = false
            withMotion(Motion.screen, reduceMotion: reduceMotion) {
                step = steps.firstIndex(of: target) ?? step
                problem = nil
            }
        } label: {
            HStack(spacing: Space.m) {
                Text(label).font(.bodyStrong).foregroundStyle(Color.textPrimary)
                Spacer()
                Text(value).font(.detail).foregroundStyle(Color.textSecondary).lineLimit(1)
                RowChevron()
            }
            .padding(.horizontal, Space.xl)
            .frame(minHeight: Size.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label): \(value)")
        .accessibilityHint("Goes back to change it")
    }

    /// The photos: one large, with a strip under it. `editable`: a × on the large photo removes
    /// that photo, and the strip ends in a + tile.
    private func gallery(withPins: Bool, editable: Bool, findsObjects: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            let listed = withPins ? items.enumerated().compactMap { i, d in
                d.photo == photoIndex ? d.pin.map { PhotoPin(id: d.id, number: i + 1, label: d.name, point: $0) } : nil
            } : []
            // The new pin, in orange, to drag onto the object before naming it.
            let placed: [PhotoPin] = findsObjects && placingPin != nil
                ? [PhotoPin(id: placingId, number: items.count + 1, label: "Drag onto the object", point: placingPin ?? .zero,
                            isSelected: true, spokenLabel: "New pin. Drag it onto the object.", highlight: .attention)]
                : []
            let pins: [PhotoPin] = listed + placed
            PhotoWithPins(image: photos[min(photoIndex, photos.count - 1)], pins: pins,
                          onTapPin: { id in if id != placingId { editing = DraftEdit(index: items.firstIndex { $0.id == id }) } },
                          onTapPhoto: withPins ? { point in placingPin = point } : nil,
                          onMovePin: withPins ? { id, point in
                              if id == placingId {
                                  placingPin = point
                              } else if let i = items.firstIndex(where: { $0.id == id }) {
                                  items[i].pin = point
                              }
                          } : nil)
                .clipShape(RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if editable {
                        Button { removePhoto(photoIndex) } label: {
                            Image(systemName: "xmark")
                                .font(.badge)
                                .foregroundStyle(Color.onPhotoText)
                                .frame(width: 32, height: 32)
                                .background(Color.photoBadge, in: Circle())
                                .frame(width: Size.tapTarget, height: Size.tapTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(Space.xs)
                        .accessibilityLabel("Remove this photo")
                    }
                }
            if photos.count > 1 || editable {
                HStack(spacing: Space.s) {
                    ForEach(photos.indices, id: \.self) { i in
                        Button { photoIndex = i } label: {
                            Image(uiImage: photos[i]).resizable().scaledToFill()
                                .frame(width: Size.photoStrip.width, height: Size.photoStrip.height)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.drawing))
                                .padding(Space.xs)
                                .overlay(RoundedRectangle(cornerRadius: Radius.thumb).strokeBorder(i == photoIndex ? Color.accent : .clear, lineWidth: Stroke.bold))
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: Size.row, minHeight: Size.control)
                        .accessibilityLabel("Photo \(i + 1)")
                        .accessibilityAddTraits(i == photoIndex ? .isSelected : [])
                    }
                    if editable && photos.count < Room.maxPhotos {
                        ConsentGatedButton { showPhotoSources = true } label: {
                            Image(systemName: "plus")
                                .font(.bodyStrong)
                                .foregroundStyle(Color.iconNeutral)
                                .frame(width: Size.photoStrip.width, height: Size.photoStrip.height)
                                .overlay(RoundedRectangle(cornerRadius: Radius.drawing)
                                    .strokeBorder(Color.outline, style: StrokeStyle(lineWidth: Stroke.regular, dash: Stroke.dashed)))
                                .frame(minWidth: Size.row, minHeight: Size.control)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add another photo")
                    }
                }
            }
        }
    }

    // MARK: Footer

    /// Hidden while the size step is still asking "scan or by hand": that screen's main action is Scan.
    /// The pin's spot, the photo it's on, and the part of the photo around it (which also suggests a name).
    private func namePlacedPin(_ point: CGPoint) {
        let box = CGRect(x: point.x - 0.1, y: point.y - 0.1, width: 0.2, height: 0.2)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let picture = photos.indices.contains(photoIndex) ? Self.crop(photos[photoIndex], to: box) : nil
        editing = DraftEdit(pin: point, photo: photoIndex, image: picture)
    }

    @ViewBuilder private var footer: some View {
        if current == .review, let point = placingPin {
            VStack(spacing: Space.m) {
                Button("Cancel pin") { placingPin = nil }
                    .buttonStyle(.app(.neutral))
                Button("Name this object") { namePlacedPin(point) }
                    .buttonStyle(.app(.primary))
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.m)
            .barBackground()
        } else if needsSizeChoice {
            VStack(spacing: Space.m) {
            draftButton
            Group {
                if sizeRoute == .scan {
                    // The privacy notice comes first, the first time.
                    ConsentGatedButton { showScan = true } label: { Text("Next: Scan the room") }
                } else {
                    Button(sizeRoute == nil ? "Continue" : "Next: Draw the room") {
                        measured = true
                        forward = true
                        withMotion(Motion.screen, reduceMotion: reduceMotion) { manualSize = true; sizeChoiceOpen = false }
                    }
                    .disabled(sizeRoute == nil)
                }
            }
            .buttonStyle(.app(.primary))
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.m)
            .barBackground()
        } else {
            VStack(spacing: Space.m) {
                if canSaveDraft { draftButton }
                if !(current == .photos && photos.isEmpty) {
                    Button(primaryTitle, action: next)
                        .buttonStyle(.app(.primary))
                        .disabled((current == .size && shape.selfIntersects) || (current == .goals && !sortGoal && !planGoal)
                                  || (current == .people && things == nil))
                }
                if current == .photos && photos.isEmpty {
                    Button("Skip photos") {
                        forward = true
                        withMotion(Motion.screen, reduceMotion: reduceMotion) { step += 1 }
                    }
                        .buttonStyle(.app(.neutral))
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.m)
            .barBackground()
        }
    }

    /// Stores the setup as it stands (no room is made), closes, and says so. Used by "Save as draft",
    /// the ✕, and closing the app.
    private func saveDraft() {
        writeDraft()
        dismiss()
        sync.activity = ActivityEvent(text: "Saved as a draft.", symbol: "tray.and.arrow.down", status: nil)
    }

    /// Something has been entered, so leaving keeps it as a draft.
    private var hasEntered: Bool { step > 0 || sortGoal || planGoal }

    /// Writes the draft (replacing this setup's earlier one). A LiDAR scan can't be stored: its
    /// drawing and size are kept, its furniture is not, and the draft reopens on the size step.
    private func writeDraft() {
        var saved = SetupDraft(shape: shape)
        if let draftId { saved.id = draftId }
        draftId = saved.id
        var step = current
        var kept = items
        saved.sizeChoiceOpen = sizeChoiceOpen
        if captured != nil {
            kept = items.filter { $0.scanned == nil && !$0.fromScanCheck }
            if step == .photos || step == .review || step == .confirm { step = .size }
            saved.sizeChoiceOpen = true
        }
        saved.step = step.rawValue
        saved.sortGoal = sortGoal
        saved.planGoal = planGoal
        saved.things = things.map { "\($0)" }
        saved.guestName = guestName
        saved.myName = myName
        saved.roomName = roomName
        saved.currentUse = currentUse
        saved.futureUse = futureUse
        saved.otherUse = otherUse
        saved.otherCurrent = otherCurrent
        saved.height = height
        saved.measured = measured
        saved.photoCount = photos.count
        saved.items = kept.map {
            SetupDraft.Thing(name: $0.name, owner: $0.owner, pin: $0.pin, photo: $0.photo, category: $0.category, hasImage: $0.image != nil)
        }
        var images: [Int: UIImage] = [:]
        for (i, item) in kept.enumerated() { if let image = item.image { images[i] = image } }
        SetupDrafts.save(saved, photos: photos, itemImages: images)
    }

    private func restoreDraft() {
        guard !restored, let draft else { return }
        restored = true
        draftId = draft.id
        sortGoal = draft.sortGoal
        planGoal = draft.planGoal
        things = switch draft.things {
        case "mine": .mine
        case "theirs": .theirs
        case "both": .both
        default: nil
        }
        guestName = draft.guestName
        if !draft.myName.isEmpty { myName = draft.myName }
        roomName = draft.roomName
        currentUse = draft.currentUse
        futureUse = draft.futureUse
        otherUse = draft.otherUse
        otherCurrent = draft.otherCurrent
        shape = draft.shape
        height = draft.height
        measured = draft.measured
        sizeChoiceOpen = draft.sizeChoiceOpen
        manualSize = !draft.sizeChoiceOpen
        sizeRoute = draft.sizeChoiceOpen ? nil : .hand
        photos = SetupDrafts.photos(draft)
        items = draft.items.enumerated().map { i, thing in
            Draft(name: thing.name, owner: thing.owner, pin: thing.pin, photo: thing.photo, category: thing.category,
                  image: thing.hasImage ? SetupDrafts.itemImage(draft, i) : nil)
        }
        // Objects already found aren't looked for again.
        autoFound = !items.isEmpty
        // The steps this draft has (nothing is scanned in a draft), and where it was left.
        let order: [Step] = [.goals, .details, .people, .size] + (draft.sortGoal ? [.photos, .review] : []) + [.confirm]
        step = order.firstIndex(of: Step(rawValue: draft.step) ?? .goals) ?? 0
    }

    private var isLastStep: Bool { step == stepCount - 1 }

    private var primaryTitle: String {
        if isLastStep { return "Create room" }
        if current == .photos { return "Find objects" }
        // The button names the step it leads to, the same way on every step.
        switch steps[min(step + 1, steps.count - 1)] {
        case .goals: return "Continue"
        case .details: return "Next: Name the room"
        case .people: return "Next: Whose things"
        case .size: return "Next: Room size"
        case .photos: return "Next: Add photos"
        case .review: return "Next: Check the objects"
        case .confirm: return "Next: Review"
        }
    }

    /// After one photo's sheet closes, the next photo's opens.
    private func findNextPhoto() {
        guard !findQueue.isEmpty else { return }
        let next = findQueue.removeFirst()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard photos.indices.contains(next), findIn == nil else { return }
            photoIndex = next
            findIn = next
        }
    }

    /// Something has been entered, and it isn't the last step (which creates the room anyway).
    private var canSaveDraft: Bool { !isLastStep && (step > 0 || sortGoal || planGoal) }

    private var draftButton: some View {
        // Same size and shape as Continue, but quiet: grey label, a pale outline, no fill.
        Button { saveDraft() } label: {
            Text("Save as draft")
                .font(.button)
                .foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity, minHeight: Size.control)
                .overlay(Capsule().strokeBorder(Color.outline.opacity(0.4), lineWidth: Stroke.regular))
                .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
    }

    private func next() {
        problem = nil
        if current == .people, things != .mine, guestName.trimmed.isEmpty { problem = "Enter their first name."; return }
        if current == .details {
            if askName && myName.trimmed.isEmpty { problem = "Enter your name."; return }
            if roomName.trimmed.isEmpty { problem = "Give the room a name."; return }
        }
        if isLastStep {
            create()
        } else {
            forward = true
            withMotion(Motion.screen, reduceMotion: reduceMotion) { step += 1 }
        }
    }

    private func create(invite: Bool = true) {
        if askName { Identity.name = myName }
        let room = sync.createRoom(name: roomName.trimmed, currentUse: currentUse.isEmpty ? (hasItems ? "Room" : "Empty room") : currentUse,
                                   futureUse: futureUse.trimmed, hostName: Identity.name)
        room.shape = shape
        // Same as "Invite someone" used to ask afterwards: name them now, so the room and every
        // "waiting on …" line can use it.
        let shared = things == .theirs || things == .both
        if shared { room.guestName = guestName.trimmed }
        room.sortEnabled = sortGoal
        room.planEnabled = planGoal
        if agreedToCapture { CaptureConsent.agree(room.id) }
        if let captured {
            room.scanVersion = 1
            ScanActions.save(captured, for: room.id)
        }
        room.heightCm = Int(height)
        room.measured = measured
        room.unitSystem = units
        sync.save(room)
        if hasItems {
            for (i, image) in photos.enumerated() {
                if let jpeg = image.jpegForUpload() { sync.savePhoto(jpeg, index: i, of: room) }
            }
            var added: [Item] = []
            for (i, listed) in items.enumerated() {
                var draft = listed
                if things != .both { draft.owner = defaultOwner }
                if let o = draft.scanned {
                    let item = Item(room: room, name: draft.name, category: o.category, source: .scanned, size: (o.w, o.d, o.h),
                                    position: (o.x, 0, o.z), yawDeg: o.yawDeg, scanObjectId: o.id, sortOrder: i)
                    item.owner = draft.owner
                    if let pin = draft.pin { item.pinX = pin.x; item.pinY = pin.y; item.pinPhoto = draft.photo }
                    sync.insert(item)
                    if let photo = o.photo { ItemPhotos.save(photo, for: item) }
                    sync.save(item)
                    added.append(item)
                } else {
                    let item = SortActions.addItem(name: draft.name, category: draft.category ?? ItemCategory.guess(from: draft.name), owner: draft.owner,
                                                   pin: draft.pin, photo: draft.photo, to: room, existing: added, sync: sync)
                    if let image = draft.image {
                        ItemPhotos.save(image, for: item)
                        sync.save(item)
                    }
                    added.append(item)
                }
            }
        }
        if let draftId { SetupDrafts.delete(draftId) }
        dismiss()
        onCreate(room, shared && invite)
    }

    // MARK: Helpers

    private func existingThings(on photo: Int) -> [ExistingThing] {
        items.map { d in
            ExistingThing(id: d.id, name: d.name, category: d.scanned?.category ?? d.category ?? ItemCategory.guess(from: d.name),
                          pin: d.photo == photo ? d.pin : nil, scanned: d.scanned != nil, pinnedAnywhere: d.pin != nil)
        }
    }

    /// Confirmed suggestions: a scanned thing gets its number on the photo; anything else is added.
    private func addSuggestions(_ chosen: [DetectionSuggestion], photo: Int, owner: Owner) {
        for s in chosen {
            if let match = s.match, let i = items.firstIndex(where: { $0.id == match.id }) {
                items[i].name = s.name
                items[i].pin = s.pin
                items[i].photo = photo
            } else {
                items.append(Draft(name: s.name, owner: owner, pin: s.pin, photo: photo, category: s.category,
                                   image: photos.indices.contains(photo) ? Self.crop(photos[photo], to: s.box) : nil))
            }
        }
    }


    /// The part of a room photo an object is in (with a little room around it), as its own picture.
    /// `box` is in fractions of the photo, origin top left.
    static func crop(_ image: UIImage, to box: CGRect) -> UIImage? {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0, box.width > 0, box.height > 0 else { return nil }
        let rect = CGRect(x: box.minX * w, y: box.minY * h, width: box.width * w, height: box.height * h)
            .insetBy(dx: -box.width * w * 0.12, dy: -box.height * h * 0.12)
            .intersection(CGRect(x: 0, y: 0, width: w, height: h))
        guard rect.width >= 8, rect.height >= 8 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
            image.draw(at: CGPoint(x: -rect.minX, y: -rect.minY))
        }
    }

    /// Whose things are whose, before anyone is invited. "Someone else’s" gets a name later.
    static let ownerChoices: [(owner: Owner, title: String)] = [(.host, "Mine"), (.guest, SortRules.someoneElses), (.shared, "Shared")]

    /// Under an object's name: its size if it was scanned, and whose it is when that varies.
    private func detailLine(_ item: Draft) -> String? {
        let parts = [things == .both ? ownerText(item.owner) : nil, item.scanned.map { units.dims($0.w, $0.d, $0.h) }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The same choices with the other person's name on theirs ("Maya’s"), once it's known.
    private var namedOwnerChoices: [(owner: Owner, title: String)] {
        let name = guestName.trimmed
        return Self.ownerChoices.map { choice in
            choice.owner == .guest && !name.isEmpty ? (owner: choice.owner, title: "\(name)’s") : choice
        }
    }

    private func ownerText(_ owner: Owner) -> String {
        namedOwnerChoices.first { $0.owner == owner }?.title ?? "Mine"
    }

    /// A labelled field. No placeholder: testers read example text as an answer already filled in.
    private func field(_ label: String, text: Binding<String>, content: UITextContentType? = nil) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(label)
            TextField("", text: text)
                .textContentType(content)
                .textFieldStyle(.app)
                .accessibilityLabel(label)
        }
    }
}

/// Name and owner for a thing listed while creating a room.
private struct DraftItemSheet: View {
    let draft: NewRoomFlow.Draft?
    /// Its number in the list (and on the photo).
    var number: Int? = nil
    /// The photo notice hasn't been agreed to yet, so say who can see a photo added here.
    var showPrivacyNote = false
    /// Whose it is unless said otherwise (from "Whose things are in this room?").
    var defaultOwner: Owner = .host
    /// Only asked when the room holds both people's things.
    var asksOwner = true
    /// For a new object added from a photo: the photo, which also suggests the name.
    var newImage: UIImage? = nil
    var ownerChoices: [(owner: Owner, title: String)] = NewRoomFlow.ownerChoices
    /// nil = remove.
    var onDone: ((name: String, owner: Owner, image: UIImage?)?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var owner: Owner = .host
    @State private var image: UIImage?
    @State private var choosingSource = false

    /// "Add photo": a dashed tile that becomes the photo. Scanned things already have theirs.
    private var photoButton: some View {
        let side = Size.thumbnailLarge + Space.m
        let shape = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
        return Button { choosingSource = true } label: {
            ZStack {
                Color.surfaceMuted
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    VStack(spacing: Space.xs) {
                        Image(systemName: "camera")
                        Text("Add photo").font(.badge)
                    }
                    .foregroundStyle(Color.textSecondary)
                }
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.outlineStrong,
                                        style: StrokeStyle(lineWidth: Stroke.regular, dash: image == nil ? Stroke.dashed : [])))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) {
            if image != nil {
                Image(systemName: "pencil")
                    .font(.badge)
                    .foregroundStyle(Color.textPrimary)
                    .frame(width: Size.tick, height: Size.tick)
                    .background(Color.surface, in: Circle())
                    .overlay(Circle().strokeBorder(Color.outline, lineWidth: Stroke.hairline))
                    .offset(x: Space.xs, y: Space.xs)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(image == nil ? "Add a photo" : "Change the photo")
        .photoSourcePicker(isPresented: $choosingSource) { picked in
            image = picked
            suggestName(from: picked)
        }
    }

    /// With no name typed yet, the photo suggests one. It stays editable.
    private func suggestName(from picture: UIImage) {
        guard name.trimmed.isEmpty else { return }
        Task {
            guard let found = try? await PhotoDetector.detect(in: picture) else { return }
            let best = found.filter { !$0.name.isEmpty }.max { $0.box.width * $0.box.height < $1.box.width * $1.box.height }
            if let best, name.trimmed.isEmpty { name = best.name }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                if let o = draft?.scanned {
                    // Which one this is: the picture the scan took, and its size.
                    HStack(alignment: .top, spacing: Space.m) {
                        Group {
                            if let photo = o.photo {
                                Image(uiImage: photo).resizable().scaledToFill()
                            } else {
                                CategoryGlyph(category: o.category, side: Size.thumbnailLarge * 1.6)
                            }
                        }
                        .frame(width: Size.thumbnailLarge * 1.6, height: Size.thumbnailLarge * 1.6)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                        .accessibilityLabel(o.photo == nil ? "" : "Photo from the scan")
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(number.map { "Object \($0) from the scan" } ?? "From the scan").textRole(.bodyStrong)
                            Text(o.category.label).textRole(.secondary)
                            Text(UnitSystem.feet.dims(o.w, o.d, o.h)).textRole(.secondary)
                        }
                    }
                }
                HStack(alignment: .bottom, spacing: Space.l) {
                    if draft?.scanned == nil { photoButton }
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Item name")
                        TextField("", text: $name).textFieldStyle(.app).submitLabel(.done)
                            .accessibilityLabel("Item name")
                    }
                }
                if showPrivacyNote && draft?.scanned == nil {
                    Text("Anyone you invite to this room can see the photo.").textRole(.hint)
                }
                if asksOwner {
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Whose is it?")
                        FlowLayout {
                            ForEach(ownerChoices, id: \.owner) { choice in
                                AppChip(title: choice.title, isSelected: owner == choice.owner) { owner = choice.owner }
                            }
                        }
                    }
                }
                Button("Save item") {
                    onDone((name.trimmed, owner, image))
                    dismiss()
                }
                .buttonStyle(.app)
                .disabled(name.trimmed.isEmpty)
                if draft != nil {
                    // Same as deleting a door or corner: a row at the end, under a divider.
                    VStack(spacing: 0) {
                        Hairline()
                        Button(role: .destructive) { onDone(nil); dismiss() } label: {
                            HStack(spacing: Space.m) {
                                Image(systemName: "trash").accessibilityHidden(true)
                                Text("Remove item")
                            }
                            .font(.bodyText)
                            .foregroundStyle(Color.danger)
                            .frame(maxWidth: .infinity, minHeight: Size.row)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(Space.page)
            }
            .appSheet()
            .appNavigation(draft == nil ? "Add an item" : "Edit item")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                name = draft?.name ?? ""
                owner = draft?.owner ?? defaultOwner
                image = draft?.image ?? newImage
                if draft == nil, let newImage { suggestName(from: newImage) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

// MARK: - Drafts

/// A setup saved part-way with "Save as draft". Kept on this phone only, until the room is created.
struct SetupDraft: Codable, Identifiable, Equatable {
    var id = UUID()
    var savedAt = Date()
    var step = "goals"
    var sortGoal = false
    var planGoal = false
    /// "mine", "theirs" or "both"; nil until answered.
    var things: String?
    var guestName = ""
    var myName = ""
    var roomName = ""
    var currentUse = ""
    var futureUse = ""
    var otherUse = false
    var otherCurrent = false
    var shape: RoomShape
    var height = 250.0
    var measured = false
    var sizeChoiceOpen = true
    var photoCount = 0
    var items: [Thing] = []

    struct Thing: Codable, Equatable {
        var name: String
        var owner: Owner
        var pin: CGPoint?
        var photo = 0
        var category: ItemCategory?
        var hasImage = false
    }
}

/// Where drafts are kept: a folder each, with the answers as JSON and the photos beside it.
enum SetupDrafts {
    private static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appending(path: "SetupDrafts", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString, directoryHint: .isDirectory) }

    private static func image(_ id: UUID, _ name: String) -> UIImage? {
        UIImage(contentsOfFile: folder(id).appending(path: name).path(percentEncoded: false))
    }

    /// Newest first.
    static func all() -> [SetupDraft] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let drafts: [SetupDraft] = folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appending(path: "draft.json")) else { return nil }
            return try? JSONDecoder().decode(SetupDraft.self, from: data)
        }
        return drafts.sorted { $0.savedAt > $1.savedAt }
    }

    static func save(_ draft: SetupDraft, photos: [UIImage], itemImages: [Int: UIImage]) {
        let dir = folder(draft.id)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, photo) in photos.enumerated() {
            try? photo.jpegData(compressionQuality: 0.85)?.write(to: dir.appending(path: "photo-\(i).jpg"))
        }
        for (i, picture) in itemImages {
            try? picture.jpegData(compressionQuality: 0.85)?.write(to: dir.appending(path: "item-\(i).jpg"))
        }
        if let data = try? JSONEncoder().encode(draft) {
            try? data.write(to: dir.appending(path: "draft.json"))
        }
    }

    static func photos(_ draft: SetupDraft) -> [UIImage] {
        (0..<draft.photoCount).compactMap { image(draft.id, "photo-\($0).jpg") }
    }

    static func firstPhoto(_ draft: SetupDraft) -> UIImage? {
        draft.photoCount > 0 ? image(draft.id, "photo-0.jpg") : nil
    }

    static func itemImage(_ draft: SetupDraft, _ index: Int) -> UIImage? { image(draft.id, "item-\(index).jpg") }

    static func delete(_ id: UUID) { try? FileManager.default.removeItem(at: folder(id)) }
}
