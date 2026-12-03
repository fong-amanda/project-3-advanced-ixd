import SwiftUI

/// "Find things in this photo": what on-device detection found, as numbered pins on the photo and
/// one list under it. Nothing is ticked to start with: the person ticks what's right (or "Select
/// all"), and only ticked things are added. The chevron renames a thing.
struct DetectionReviewSheet: View {
    let image: UIImage
    /// What's already listed, so things already pinned aren't suggested and scanned things are linked.
    let existing: [ExistingThing]
    /// "Whose are these?" for the things added. Asked only when there is more than one choice.
    var ownerChoices: [(owner: Owner, title: String)] = []
    var defaultOwner: Owner = .host
    /// The sheet's title ("Photo 1 of 2" when several photos are gone through in turn).
    var title = "Find objects"
    /// The ticked suggestions (renamed as the person left them), and whose they are.
    var onConfirm: ([DetectionSuggestion], Owner) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .detecting
    @State private var owner: Owner?
    @State private var suggestions: [DetectionSuggestion] = []
    @State private var skipped = 0
    @State private var merged = 0
    /// The row last touched. Its pin is the large orange one on the photo.
    @State private var current: UUID?
    @State private var renaming: Renaming?
    /// A pin being added by hand: where it is on the photo while it's dragged into place.
    @State private var placing: CGPoint?
    @State private var placingId = UUID()
    /// Owners changed for single objects, where they differ from the answer for the whole photo.
    @State private var itemOwners: [UUID: Owner] = [:]

    /// Asked only when there's more than one possible owner. The pill that's on is who the next
    /// ticks belong to: tick yours with "Mine" on, switch, tick theirs. Each object keeps the
    /// owner it was ticked under.
    private var asksOwner: Bool { ownerChoices.count > 1 }
    private var ownerChosen: Bool { !asksOwner || owner != nil }
    private func owner(of s: DetectionSuggestion) -> Owner { itemOwners[s.id] ?? owner ?? defaultOwner }
    private func title(_ owner: Owner) -> String { ownerChoices.first { $0.owner == owner }?.title ?? "" }

    private enum Phase { case detecting, done, failed(PhotoDetectionError) }

    private struct Renaming: Identifiable {
        let id: UUID
        /// Opened by ticking something with no name yet: tick it once it has one.
        var thenTick = false
        /// A pin being added by hand, at this spot on the photo. It exists once it has a name.
        var newPin: CGPoint?
    }

    /// The part of the photo around a pin added by hand.
    private func box(around p: CGPoint) -> CGRect {
        CGRect(x: p.x - 0.1, y: p.y - 0.1, width: 0.2, height: 0.2).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    static let privacyNote = "Objects are found on your iPhone. Your photo isn’t sent anywhere to do this."

    private var confirmed: [DetectionSuggestion] { suggestions.filter { $0.decision == .confirmed } }
    private var allTicked: Bool {
        !confirmed.isEmpty && suggestions.allSatisfy { $0.decision == .confirmed || !hasName($0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView { content }
                .safeAreaInset(edge: .bottom) { if case .done = phase { footer.hidesWithKeyboard() } }
                .appSheet()
                .appNavigation(title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        if case .done = phase, !suggestions.isEmpty {
                            Button(allTicked ? "Clear" : "Select all") { setAll(!allTicked) }
                                .disabled(!ownerChosen)
                        }
                    }
                }
                .task { await detect() }
                .sheet(item: $renaming) { target in
                    if let point = target.newPin {
                        // A pin added by hand: name it, and it joins the list already ticked.
                        ObjectSheet(picture: NewRoomFlow.crop(image, to: box(around: point)), name: "",
                                    owner: asksOwner ? (owner ?? defaultOwner) : nil, choices: ownerChoices) { name, newOwner in
                            var added = DetectionSuggestion(name: name, category: ItemCategory.guess(from: name), pin: point,
                                                            box: box(around: point), confidence: 1, source: .unnamed)
                            added.decision = .confirmed
                            suggestions.append(added)
                            if asksOwner { itemOwners[added.id] = newOwner ?? owner ?? defaultOwner }
                            current = added.id
                            placing = nil
                        }
                    } else if let found = suggestions.first(where: { $0.id == target.id }) {
                        ObjectSheet(picture: NewRoomFlow.crop(image, to: found.box), name: found.name,
                                    owner: asksOwner ? owner(of: found) : nil, choices: ownerChoices) { name, newOwner in
                            guard let i = suggestions.firstIndex(where: { $0.id == target.id }) else { return }
                            suggestions[i].name = name
                            if let newOwner { itemOwners[target.id] = newOwner }
                            if target.thenTick { suggestions[i].decision = .confirmed }
                        }
                    }
                }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(!confirmed.isEmpty)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            switch phase {
            case .detecting:
                VStack(spacing: Space.m) {
                    ProgressView()
                    Text("Looking for objects in your photo…").textRole(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: Size.cardImageMax)
                .accessibilityElement(children: .combine)

            case .failed(let error):
                NoteBar(text: "\(error.errorDescription ?? ""). \(error.recoverySuggestion ?? "")",
                        symbol: "exclamationmark.triangle", tone: .warning)

            case .done:
                photo
                    .frame(maxWidth: .infinity)
                    .frame(height: Size.cardImageMax + Size.row)
                if suggestions.isEmpty {
                    Text("Nothing to suggest in this photo.").textRole(.secondary)
                }
                if asksOwner { ownerPicker }
                list
                    .disabled(!ownerChosen)
                    .opacity(ownerChosen ? 1 : Opacity.disabled)
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.top, Space.s)
        .padding(.bottom, Space.l)
    }

    // MARK: Photo

    private var photo: some View {
        var pins = suggestions.enumerated().map { i, s in
            PhotoPin(id: s.id, number: i + 1, label: displayName(s), point: s.pin,
                     isSelected: s.id == current && placing == nil, mark: s.decision == .confirmed ? .confirmed : nil,
                     spokenLabel: spokenLabel(s, i), highlight: .attention)
        }
        if let placing {
            // The new pin, in orange, to drag onto the object before naming it.
            pins.append(PhotoPin(id: placingId, number: suggestions.count + 1, label: "Drag onto the object", point: placing,
                                 isSelected: true, spokenLabel: "New pin. Drag it onto the object.", highlight: .attention))
        }
        return PhotoWithPins(
            image: image,
            pins: pins,
            onTapPin: { id in if id != placingId { current = id } },
            // Tapping the photo starts a pin at that spot (or moves the one being placed there).
            onTapPhoto: { point in if ownerChosen { placing = point } },
            onMovePin: { id, point in
                if id == placingId {
                    placing = point
                } else if let i = suggestions.firstIndex(where: { $0.id == id }) {
                    suggestions[i].pin = point
                }
            })
            .clipShape(RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                // On the photo, so it's in view however long the list gets.
                if placing == nil {
                    Button { placing = CGPoint(x: 0.5, y: 0.5) } label: {
                        Label("Add a pin", systemImage: "plus")
                            .font(.buttonCompact)
                            .foregroundStyle(Color.onPhotoText)
                            .padding(.horizontal, Space.l)
                            .frame(minHeight: Size.tapTarget)
                            .background(Color.photoBadge, in: Capsule())
                            .elevation(.card)
                    }
                    .buttonStyle(PressableStyle())
                    .padding(Space.m)
                    .disabled(!ownerChosen)
                    .opacity(ownerChosen ? 1 : Opacity.disabled)
                    .accessibilityHint("For something the app missed")
                }
            }
    }

    // MARK: Whose

    /// One answer for everything in this photo, before anything is ticked. A single object that
    /// belongs to someone else is changed from its own sheet (the chevron).
    private var ownerPicker: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Select the ones that are").textRole(.label)
            FlowLayout(spacing: Space.s) {
                ForEach(ownerChoices, id: \.owner) { choice in
                    let count = confirmed.filter { owner(of: $0) == choice.owner }.count
                    AppChip(title: count > 0 ? "\(choice.title) \(count)" : choice.title, isSelected: owner == choice.owner) {
                        owner = choice.owner
                    }
                    .accessibilityLabel(count > 0 ? "\(choice.title), \(count) selected" : choice.title)
                }
            }
        }
    }

    // MARK: List

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { i, item in
                if i > 0 { Hairline(inset: Space.l) }
                row(i, item)
            }
        }
        .card(padding: 0)
        .opacity(suggestions.isEmpty ? 0 : 1)
        .frame(height: suggestions.isEmpty ? 0 : nil)
    }

    /// Tick · name, then a chevron that opens the object. With owner pills, the pill that's on
    /// works like a tab: its objects are ticked at full strength, another person's are greyed
    /// with a tag saying whose, and tapping a greyed one moves it to this tab.
    private func row(_ i: Int, _ item: DetectionSuggestion) -> some View {
        let on = item.decision == .confirmed
        let elsewhere = asksOwner && on && owner(of: item) != (owner ?? defaultOwner)
        return HStack(spacing: 0) {
            Button { toggle(i) } label: {
                HStack(spacing: Space.m) {
                    // One circle: its number, which becomes a tick once it's chosen.
                    if on {
                        TickBadge(isOn: true).opacity(elsewhere ? Opacity.disabled : 1)
                    } else {
                        NumberBadge(number: i + 1, size: Size.tick)
                    }
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(displayName(item))
                            .font(.bodyStrong)
                            .foregroundStyle(hasName(item) && !elsewhere ? Color.textPrimary : Color.textSecondary)
                        if let match = item.match {
                            Text("Same as “\(match.name)” from your scan").textRole(.secondary)
                        }
                    }
                    Spacer(minLength: Space.s)
                    if elsewhere {
                        Text(title(owner(of: item)))
                            .font(.badge)
                            .foregroundStyle(Color.textSecondary)
                            .padding(.horizontal, Space.s)
                            .padding(.vertical, Space.xs)
                            .background(Color.surface, in: Capsule())
                    }
                }
                .padding(.leading, Space.l)
                .padding(.vertical, Space.s)
                .frame(minHeight: Size.row)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spokenLabel(item, i) + (asksOwner && on ? ", \(title(owner(of: item)))" : ""))
            .accessibilityHint(elsewhere ? "Moves it to \(title(owner ?? defaultOwner))" : "")
            .accessibilityAddTraits(on && !elsewhere ? [.isSelected] : [])
            Button {
                current = item.id
                renaming = Renaming(id: item.id)
            } label: {
                RowChevron()
                    .frame(width: Size.tapTarget + Space.l, height: Size.row)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rename \(displayName(item))")
        }
    }

    private func toggle(_ i: Int) {
        current = suggestions[i].id
        guard hasName(suggestions[i]) else {
            renaming = Renaming(id: suggestions[i].id, thenTick: true)
            return
        }
        let id = suggestions[i].id
        let tab = owner ?? defaultOwner
        if suggestions[i].decision == .confirmed {
            if asksOwner, owner(of: suggestions[i]) != tab {
                // Someone else's: it moves to the tab that's on.
                itemOwners[id] = tab
            } else {
                suggestions[i].decision = .pending
                itemOwners[id] = nil
            }
        } else {
            suggestions[i].decision = .confirmed
            if asksOwner { itemOwners[id] = tab }
        }
    }

    /// "Select all" ticks what's left, as the owner whose pill is on. "Clear" unticks everything.
    private func setAll(_ on: Bool) {
        for i in suggestions.indices where hasName(suggestions[i]) {
            let id = suggestions[i].id
            if on {
                guard suggestions[i].decision != .confirmed else { continue }
                suggestions[i].decision = .confirmed
                if asksOwner, itemOwners[id] == nil { itemOwners[id] = owner ?? defaultOwner }
            } else {
                suggestions[i].decision = .pending
                itemOwners[id] = nil
            }
        }
    }

    // MARK: Words

    /// The name, or a stand-in until the person names something nothing recognised.
    private func displayName(_ s: DetectionSuggestion) -> String {
        let name = s.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? DetectionCopy.unnamedPin : name
    }

    private func hasName(_ s: DetectionSuggestion) -> Bool {
        !s.name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// "Item 2 of 5, Bottle, ticked": the row and its pin, for VoiceOver.
    private func spokenLabel(_ s: DetectionSuggestion, _ i: Int) -> String {
        let state = s.decision == .confirmed ? "selected" : (hasName(s) ? "not selected" : "not named yet")
        return "Item \(i + 1) of \(suggestions.count), \(displayName(s)), \(state)"
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        if let placing {
            VStack(spacing: Space.m) {
                Button("Cancel pin") { self.placing = nil }
                    .buttonStyle(.app(.neutral))
                Button("Name this object") { renaming = Renaming(id: UUID(), newPin: placing) }
                    .buttonStyle(.app(.primary))
            }
            .padding(.horizontal, Space.page).padding(.vertical, Space.m)
            .frame(maxWidth: .infinity)
            .background(.bar)
        } else {
            addButton
        }
    }

    private var addButton: some View {
        Button(!ownerChosen ? "Choose whose these are"
               : (confirmed.isEmpty ? "Select objects to add them" : "Add \(confirmed.count) \(confirmed.count == 1 ? "object" : "objects")")) {
            var chosen = confirmed
            for i in chosen.indices { chosen[i].name = chosen[i].name.trimmingCharacters(in: .whitespaces) }
            chosen = chosen.filter { !$0.name.isEmpty }
            if asksOwner {
                // Handed over one owner at a time, so each object keeps the owner it was given.
                for choice in ownerChoices {
                    let theirs = chosen.filter { owner(of: $0) == choice.owner }
                    if !theirs.isEmpty { onConfirm(theirs, choice.owner) }
                }
            } else {
                onConfirm(chosen, owner ?? defaultOwner)
            }
            dismiss()
        }
        .buttonStyle(.app(.primary))
        .disabled(confirmed.isEmpty || !ownerChosen)
        .padding(.horizontal, Space.page).padding(.vertical, Space.m)
        .background(.bar)
    }

    // MARK: Detection

    private func detect() async {
        #if DEBUG
        if DemoData.openFindThings {
            suggestions = DemoData.sampleSuggestions()
            current = suggestions.first?.id
            phase = .done
            return
        }
        #endif
        do {
            let found = try await PhotoDetector.detect(in: image)
            let result = DetectionMerge.suggestions(from: found, existing: existing)
            detectLog.notice("[Detect] merge: \(result.suggestions.count) suggested, \(result.merged) duplicate pins merged, \(result.skipped) already in the list, \(result.suggestions.filter { $0.match != nil }.count) linked to scanned items")
            suggestions = result.suggestions
            skipped = result.skipped
            merged = result.merged
            current = suggestions.first?.id
            phase = .done
            let count = suggestions.count
            UIAccessibility.post(notification: .announcement, argument: count == 0
                ? "Nothing to suggest in this photo."
                : "Found \(count) \(count == 1 ? "object" : "objects"). Select the ones to add.")
        } catch let error as PhotoDetectionError {
            detectLog.error("[Detect] failed: \(error.recoverySuggestion ?? "", privacy: .public)")
            phase = .failed(error)
        } catch {
            phase = .failed(.failed(error))
        }
    }
}

/// One suggested object: the part of the photo it's in, its name, and (in a room with both
/// people's things) whose it is. Return on the keyboard saves too.
private struct ObjectSheet: View {
    let picture: UIImage?
    let name: String
    /// nil when ownership isn't asked.
    let owner: Owner?
    var choices: [(owner: Owner, title: String)] = []
    var onSave: (String, Owner?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var picked: Owner?

    private var trimmed: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                HStack(alignment: .bottom, spacing: Space.l) {
                    if let picture {
                        Image(uiImage: picture).resizable().scaledToFill()
                            .frame(width: Size.thumbnailLarge + Space.m, height: Size.thumbnailLarge + Space.m)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Object name")
                        TextField("", text: $text)
                            .textFieldStyle(.app)
                            .textInputAutocapitalization(.sentences)
                            .submitLabel(.done)
                            .onSubmit(save)
                            .accessibilityLabel("Object name")
                    }
                }
                if owner != nil, choices.count > 1 {
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Whose is it?")
                        FlowLayout(spacing: Space.s) {
                            ForEach(choices, id: \.owner) { choice in
                                AppChip(title: choice.title, isSelected: picked == choice.owner) { picked = choice.owner }
                            }
                        }
                    }
                }
                Button("Save", action: save)
                    .buttonStyle(.app(.primary))
                    .disabled(trimmed.isEmpty)
            }
            .padding(Space.page)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appSheet()
        // Tall enough that the keyboard doesn't cover Save.
        .presentationDetents([.fraction(0.75)])
        .onAppear { text = name; picked = owner }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        onSave(trimmed, picked)
        dismiss()
    }
}
