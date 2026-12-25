import SwiftUI

private enum ParticipantGroupNameValidationError {
    case empty
    case newline
    case tooLong
    case duplicate
}

struct MeetingParticipantGroupSheet: View {
    @ObservedObject private var viewModel: MeetingViewModel
    @ObservedObject private var coordinator: MeetingParticipantGroupCoordinator
    @EnvironmentObject private var proAccessService: ProAccessService
    @Environment(\.dismiss) private var dismiss

    @State private var orderedGroups: [MeetingParticipantGroupSnapshot] = []
    @State private var nameEditorContext: ParticipantGroupNameEditorContext?
    @State private var confirmationAction: ParticipantGroupConfirmationAction?
    @State private var isShowingProPaywall = false
    @State private var isReordering = false
    @State private var isBusy = false
    @State private var toastMessage: String?

    init(
        viewModel: MeetingViewModel,
        coordinator: MeetingParticipantGroupCoordinator
    ) {
        self.viewModel = viewModel
        self.coordinator = coordinator
        _orderedGroups = State(initialValue: coordinator.groups)
    }

    var body: some View {
        NavigationStack {
            List {
                currentSelectionSection
                savedGroupsSection
            }
            .listStyle(.insetGrouped)
            .environment(\.editMode, .constant(isReordering ? .active : .inactive))
            .navigationTitle(String(localized: "meeting.groups.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                AppToolbarItem(placement: .navigationBarLeading) {
                    AppNavigationIconButton(
                        systemImage: "xmark",
                        accessibilityLabel: String(localized: "common.close"),
                        isEnabled: !isBusy,
                        action: { dismiss() }
                    )
                }

                if orderedGroups.count > 1 {
                    AppToolbarItem(placement: .navigationBarTrailing) {
                        AppNavigationTextButton(
                            title: String(
                                localized: isReordering
                                    ? "common.done"
                                    : "meeting.groups.reorder"
                            ),
                            isEnabled: !isBusy,
                            action: toggleReordering
                        )
                    }
                }
            }
            .sheet(item: $nameEditorContext) { context in
                ParticipantGroupNameEditorView(
                    initialName: context.initialName,
                    title: context.title,
                    subtitle: context.subtitle,
                    validation: { rawName in
                        nameValidationError(
                            for: rawName,
                            excluding: context.excludedGroupID
                        )
                    },
                    onCancel: {
                        nameEditorContext = nil
                    },
                    onSave: { normalizedName in
                        saveName(normalizedName, for: context)
                    }
                )
            }
            .sheet(isPresented: $isShowingProPaywall) {
                ProPaywallView()
            }
            .alert(
                confirmationTitle,
                isPresented: Binding(
                    get: { confirmationAction != nil },
                    set: { if !$0 { confirmationAction = nil } }
                ),
                presenting: confirmationAction
            ) { action in
                switch action {
                case .update(let group):
                    Button(String(localized: "meeting.groups.confirm.update.action")) {
                        updateMembers(for: group)
                    }
                case .delete(let group):
                    Button(String(localized: "common.delete"), role: .destructive) {
                        delete(group)
                    }
                }
                Button(String(localized: "common.cancel"), role: .cancel) {}
            } message: { action in
                Text(confirmationMessage(for: action))
            }
            .toast(message: $toastMessage)
            .task {
                orderedGroups = coordinator.groups
                do {
                    try await coordinator.loadIfNeeded()
                    orderedGroups = coordinator.groups
                } catch {
                    toastMessage = String(localized: "meeting.groups.load.failed")
                }
            }
            .onChange(of: coordinator.groups) { _, groups in
                orderedGroups = groups
                if groups.count <= 1 {
                    isReordering = false
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isBusy)
    }

    private var currentSelectionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(currentSelectionText)
                    .font(.subheadline)
                    .foregroundStyle(
                        selectedParticipants.isEmpty ? .secondary : .primary
                    )
                    .fixedSize(horizontal: false, vertical: true)

                if !hasEnoughSelectedParticipants {
                    Text(String(localized: "meeting.groups.currentSelection.insufficient"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)

            Button {
                beginCreatingGroup()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                    Text(String(localized: "meeting.groups.create"))
                    if shouldShowFreeLimitBadge {
                        ProBadge(showsText: false)
                    }
                }
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 32)
            }
            .disabled(!hasEnoughSelectedParticipants || isBusy || isReordering)

            Button(role: .destructive) {
                viewModel.clearSelectedParticipants()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "xmark.circle")
                    Text(String(localized: "meeting.groups.currentSelection.clear"))
                }
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 32)
            }
            .disabled(selectedParticipants.isEmpty || isBusy || isReordering)

            if shouldShowFreeLimitHint {
                Text(String(localized: "meeting.groups.freeLimit"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text(String(localized: "meeting.groups.currentSelection.title"))
        }
    }

    private var savedGroupsSection: some View {
        Section {
            if orderedGroups.isEmpty {
                Text(String(localized: "meeting.groups.empty"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else {
                ForEach(orderedGroups) { group in
                    groupRow(group)
                }
                .onMove(perform: moveGroups)
            }
        } header: {
            Text(String(localized: "meeting.groups.saved.title"))
        }
    }

    private func groupRow(
        _ group: MeetingParticipantGroupSnapshot
    ) -> some View {
        let evaluation = viewModel.evaluateParticipantGroup(group)
        let status = statusPresentation(for: evaluation)
        let memberNames = memberDisplayNames(for: group)
        let hasUnavailableMembers = hasUnavailableMembers(in: group)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(group.name)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Text(status.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(status.color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(status.color.opacity(0.12), in: Capsule())
                    .fixedSize()
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(
                    memberNames.isEmpty
                        ? String(localized: "meeting.groups.members.noneAvailable")
                        : memberNames.joined(separator: memberSeparator)
                )
                .font(.subheadline)
                .foregroundStyle(memberNames.isEmpty ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)

                if evaluation.needsUpdate {
                    Text(String(localized: "meeting.groups.members.needsUpdate"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if hasUnavailableMembers {
                    Text(String(localized: "meeting.groups.members.partiallyUnavailable"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !isReordering {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ],
                    spacing: 8
                ) {
                    groupActionButton(
                        title: String(localized: "meeting.groups.action.apply"),
                        systemImage: "checkmark.circle",
                        isEnabled: !evaluation.needsUpdate
                            && !(evaluation.isApplied && !evaluation.isModified)
                    ) {
                        apply(group)
                    }

                    groupActionButton(
                        title: String(localized: "meeting.groups.action.rename"),
                        systemImage: "square.and.pencil"
                    ) {
                        beginRenaming(group)
                    }

                    groupActionButton(
                        title: String(localized: "meeting.groups.action.updateMembers"),
                        systemImage: "person.2",
                        isEnabled: hasEnoughSelectedParticipants
                    ) {
                        confirmationAction = .update(group)
                    }

                    groupActionButton(
                        title: String(localized: "common.delete"),
                        systemImage: "trash",
                        foregroundColor: .red
                    ) {
                        confirmationAction = .delete(group)
                    }
                }
                .disabled(isBusy)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Color(.secondarySystemGroupedBackground))
    }

    private func groupActionButton(
        title: String,
        systemImage: String,
        isEnabled: Bool = true,
        foregroundColor: Color = .accentColor,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 34)
                .foregroundStyle(isEnabled ? foregroundColor : Color.secondary)
                .background(
                    foregroundColor.opacity(isEnabled ? 0.10 : 0.04),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }

    private var selectedParticipants: [MeetingParticipant] {
        viewModel.selectedParticipants
    }

    private var hasEnoughSelectedParticipants: Bool {
        selectedParticipants.count >= MeetingParticipantGroupRules.minimumMemberCount
    }

    private var currentSelectionText: String {
        let names = selectedParticipants.map(participantDisplayName)
        return names.isEmpty
            ? String(localized: "meeting.groups.currentSelection.empty")
            : names.joined(separator: memberSeparator)
    }

    private var memberSeparator: String {
        String(localized: "meeting.groups.members.separator")
    }

    private var shouldShowFreeLimitBadge: Bool {
        !proAccessService.isUnlocked
            && coordinator.groups.count >= MeetingParticipantGroupRules.freeGroupLimit
    }

    private var shouldShowFreeLimitHint: Bool {
        !proAccessService.isUnlocked
            && coordinator.groups.count >= MeetingParticipantGroupRules.freeGroupLimit
    }

    private func participantDisplayName(
        _ participant: MeetingParticipant
    ) -> String {
        CityDisplay.primaryName(
            cityName: participant.cityName,
            cityEn: participant.cityEn,
            customName: participant.customName
        )
    }

    private func memberDisplayNames(
        for group: MeetingParticipantGroupSnapshot
    ) -> [String] {
        let storedIDs = Set(
            group.memberIDs.map(MeetingParticipantGroupRules.canonicalMemberID)
        )
        return viewModel.participants
            .filter { storedIDs.contains($0.id) }
            .map(participantDisplayName)
    }

    private func hasUnavailableMembers(
        in group: MeetingParticipantGroupSnapshot
    ) -> Bool {
        let availableIDs = Set(viewModel.participants.map(\.id))
        return group.memberIDs.contains { memberID in
            let canonicalID = MeetingParticipantGroupRules.canonicalMemberID(memberID)
            return canonicalID != MeetingParticipantGroupRules.localMemberID
                && !availableIDs.contains(canonicalID)
        }
    }

    private func statusPresentation(
        for evaluation: MeetingParticipantGroupEvaluation
    ) -> (title: String, color: Color) {
        if evaluation.needsUpdate {
            return (
                String(localized: "meeting.groups.status.needsUpdate"),
                .orange
            )
        }
        if evaluation.isModified {
            return (
                String(localized: "meeting.groups.status.modified"),
                .accentColor
            )
        }
        if evaluation.isApplied {
            return (
                String(localized: "meeting.groups.status.applied"),
                .green
            )
        }
        return (
            String(localized: "meeting.groups.status.notApplied"),
            .secondary
        )
    }

    private func beginCreatingGroup() {
        guard hasEnoughSelectedParticipants else {
            toastMessage = String(localized: "meeting.groups.currentSelection.insufficient")
            return
        }
        guard proAccessService.isUnlocked
            || coordinator.groups.count < MeetingParticipantGroupRules.freeGroupLimit else {
            isShowingProPaywall = true
            return
        }

        let memberIDs = selectedParticipants.map(\.id)
        nameEditorContext = ParticipantGroupNameEditorContext(
            mode: .create(memberIDs: memberIDs)
        )
    }

    private func beginRenaming(_ group: MeetingParticipantGroupSnapshot) {
        nameEditorContext = ParticipantGroupNameEditorContext(
            mode: .rename(groupID: group.id, originalName: group.name)
        )
    }

    private func nameValidationError(
        for rawName: String,
        excluding excludedGroupID: UUID?
    ) -> ParticipantGroupNameValidationError? {
        guard rawName.rangeOfCharacter(from: .newlines) == nil else {
            return .newline
        }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .empty
        }
        guard trimmed.count <= MeetingParticipantGroupRules.maxNameLength else {
            return .tooLong
        }
        guard let normalizedName = MeetingParticipantGroupRules.normalizedName(rawName) else {
            return .empty
        }
        let hasDuplicate = coordinator.groups.contains { group in
            guard group.id != excludedGroupID else { return false }
            return MeetingParticipantGroupRules.namesAreEqual(
                group.name,
                normalizedName
            )
        }
        return hasDuplicate ? .duplicate : nil
    }

    private func saveName(
        _ normalizedName: String,
        for context: ParticipantGroupNameEditorContext
    ) {
        nameEditorContext = nil
        switch context.mode {
        case .create(let memberIDs):
            createGroup(name: normalizedName, memberIDs: memberIDs)
        case .rename(let groupID, _):
            rename(groupID: groupID, name: normalizedName)
        }
    }

    private func createGroup(
        name: String,
        memberIDs: [String]
    ) {
        guard !isBusy else { return }
        let existingIDs = Set(coordinator.groups.map(\.id))
        isBusy = true
        Task {
            do {
                let batch = try await coordinator.create(
                    name: name,
                    memberIDs: memberIDs,
                    isProUnlocked: proAccessService.isUnlocked
                )
                guard let createdGroup = batch.groups.first(
                    where: { !existingIDs.contains($0.id) }
                ) else {
                    throw MeetingParticipantGroupError.notFound
                }
                guard viewModel.applyParticipantGroup(createdGroup) else {
                    throw MeetingParticipantGroupError.insufficientMembers
                }
                toastMessage = String(
                    format: String(localized: "meeting.groups.create.success"),
                    createdGroup.name
                )
            } catch MeetingParticipantGroupError.freeLimitReached {
                isShowingProPaywall = true
            } catch {
                toastMessage = operationFailureMessage(for: error)
            }
            isBusy = false
        }
    }

    private func rename(groupID: UUID, name: String) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            do {
                _ = try await coordinator.rename(id: groupID, name: name)
                toastMessage = String(localized: "meeting.groups.rename.success")
            } catch {
                toastMessage = operationFailureMessage(for: error)
            }
            isBusy = false
        }
    }

    private func updateMembers(for group: MeetingParticipantGroupSnapshot) {
        guard !isBusy else { return }
        let memberIDs = selectedParticipants.map(\.id)
        guard memberIDs.count >= MeetingParticipantGroupRules.minimumMemberCount else {
            toastMessage = String(localized: "meeting.groups.currentSelection.insufficient")
            return
        }

        isBusy = true
        Task {
            do {
                let batch = try await coordinator.updateMembers(
                    id: group.id,
                    memberIDs: memberIDs
                )
                guard let updatedGroup = batch.groups.first(
                    where: { $0.id == group.id }
                ) else {
                    throw MeetingParticipantGroupError.notFound
                }
                guard viewModel.applyParticipantGroup(updatedGroup) else {
                    throw MeetingParticipantGroupError.insufficientMembers
                }
                toastMessage = String(localized: "meeting.groups.update.success")
            } catch {
                toastMessage = operationFailureMessage(for: error)
            }
            isBusy = false
        }
    }

    private func apply(_ group: MeetingParticipantGroupSnapshot) {
        guard viewModel.applyParticipantGroup(group) else {
            toastMessage = String(localized: "meeting.groups.apply.needsUpdate")
            return
        }
        toastMessage = String(
            format: String(localized: "meeting.groups.apply.success"),
            group.name
        )
    }

    private func delete(_ group: MeetingParticipantGroupSnapshot) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            do {
                let batch = try await coordinator.delete(id: group.id)
                viewModel.reconcileAppliedGroup(with: batch.groups)
                toastMessage = String(
                    format: String(localized: "meeting.groups.delete.success"),
                    group.name
                )
            } catch {
                toastMessage = operationFailureMessage(for: error)
            }
            isBusy = false
        }
    }

    private func moveGroups(
        from source: IndexSet,
        to destination: Int
    ) {
        guard !isBusy else { return }
        var reordered = orderedGroups
        reordered.move(fromOffsets: source, toOffset: destination)
        orderedGroups = reordered
        isBusy = true

        Task {
            do {
                let batch = try await coordinator.reorder(
                    orderedIDs: reordered.map(\.id)
                )
                orderedGroups = batch.groups
                viewModel.reconcileAppliedGroup(with: batch.groups)
            } catch {
                orderedGroups = coordinator.groups
                toastMessage = String(localized: "meeting.groups.reorder.failed")
            }
            isBusy = false
        }
    }

    private func toggleReordering() {
        withAnimation(.snappy(duration: 0.2)) {
            isReordering.toggle()
        }
    }

    private var confirmationTitle: String {
        switch confirmationAction {
        case .update:
            return String(localized: "meeting.groups.confirm.update.title")
        case .delete:
            return String(localized: "meeting.groups.confirm.delete.title")
        case nil:
            return ""
        }
    }

    private func confirmationMessage(
        for action: ParticipantGroupConfirmationAction
    ) -> String {
        switch action {
        case .update(let group):
            return String(
                format: String(localized: "meeting.groups.confirm.update.message"),
                group.name,
                selectedParticipants.count
            )
        case .delete(let group):
            return String(
                format: String(localized: "meeting.groups.confirm.delete.message"),
                group.name
            )
        }
    }

    private func operationFailureMessage(for error: Error) -> String {
        guard let groupError = error as? MeetingParticipantGroupError else {
            return String(localized: "meeting.groups.operation.failed")
        }
        switch groupError {
        case .invalidName:
            return String(localized: "meeting.groups.name.empty")
        case .duplicateName:
            return String(localized: "meeting.groups.name.duplicate")
        case .insufficientMembers:
            return String(localized: "meeting.groups.currentSelection.insufficient")
        case .invalidMembers:
            return String(localized: "meeting.groups.members.invalid")
        case .freeLimitReached:
            return String(localized: "meeting.groups.freeLimit")
        case .notFound:
            return String(localized: "meeting.groups.notFound")
        case .invalidOrder:
            return String(localized: "meeting.groups.reorder.failed")
        case .databaseError, .storeUnavailable:
            return String(localized: "meeting.groups.operation.failed")
        }
    }
}

private struct ParticipantGroupNameEditorContext: Identifiable {
    enum Mode {
        case create(memberIDs: [String])
        case rename(groupID: UUID, originalName: String)
    }

    let id = UUID()
    let mode: Mode

    var initialName: String {
        switch mode {
        case .create:
            return ""
        case .rename(_, let originalName):
            return originalName
        }
    }

    var excludedGroupID: UUID? {
        switch mode {
        case .create:
            return nil
        case .rename(let groupID, _):
            return groupID
        }
    }

    var title: String {
        switch mode {
        case .create:
            return String(localized: "meeting.groups.editor.create.title")
        case .rename:
            return String(localized: "meeting.groups.editor.rename.title")
        }
    }

    var subtitle: String {
        switch mode {
        case .create(let memberIDs):
            return String(
                format: String(localized: "meeting.groups.editor.create.subtitle"),
                memberIDs.count
            )
        case .rename(_, let originalName):
            return String(
                format: String(localized: "meeting.groups.editor.rename.subtitle"),
                originalName
            )
        }
    }
}

private enum ParticipantGroupConfirmationAction {
    case update(MeetingParticipantGroupSnapshot)
    case delete(MeetingParticipantGroupSnapshot)
}

private struct ParticipantGroupNameEditorView: View {
    @State private var text: String
    @State private var hasEdited = false
    @FocusState private var isTextFieldFocused: Bool

    let title: String
    let subtitle: String
    let originalName: String?
    let validation: (String) -> ParticipantGroupNameValidationError?
    let onCancel: () -> Void
    let onSave: (String) -> Void

    init(
        initialName: String,
        title: String,
        subtitle: String,
        validation: @escaping (String) -> ParticipantGroupNameValidationError?,
        onCancel: @escaping () -> Void,
        onSave: @escaping (String) -> Void
    ) {
        _text = State(initialValue: initialName)
        self.title = title
        self.subtitle = subtitle
        self.originalName = initialName.isEmpty ? nil : initialName
        self.validation = validation
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            topActionBar
            header

            TextField(
                String(localized: "meeting.groups.name.placeholder"),
                text: $text
            )
            .font(.body)
            .submitLabel(.done)
            .focused($isTextFieldFocused)
            .onSubmit {
                submitIfPossible()
            }
            .onChange(of: text) { _, _ in
                hasEdited = true
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        fieldBorderColor,
                        lineWidth: isTextFieldFocused ? 1.5 : 0.5
                    )
            }
            .accessibilityIdentifier("meeting.groups.name.field")

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if shouldShowError,
                   let validationError {
                    Text(errorMessage(for: validationError))
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Text("\(text.count)/\(MeetingParticipantGroupRules.maxNameLength)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(
                        text.count > MeetingParticipantGroupRules.maxNameLength
                            ? .red
                            : .secondary
                    )
            }

            if !text.isEmpty {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Button {
                        text = ""
                    } label: {
                        Text(String(localized: "common.clear"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("meeting.groups.name.clear")
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .presentationDetents([.height(320)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
        .task {
            isTextFieldFocused = true
        }
    }

    private var topActionBar: some View {
        HStack(spacing: 12) {
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "common.close"))
            .accessibilityIdentifier("meeting.groups.name.cancel")

            Spacer(minLength: 0)

            Button {
                submitIfPossible()
            } label: {
                Text(String(localized: "common.save"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(
                        canSave
                            ? Color.accentColor
                            : Color.secondary.opacity(0.45)
                    )
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .accessibilityIdentifier("meeting.groups.name.save")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)

            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var validationError: ParticipantGroupNameValidationError? {
        validation(text)
    }

    private var shouldShowError: Bool {
        hasEdited || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var normalizedName: String? {
        MeetingParticipantGroupRules.normalizedName(text)
    }

    private var canSave: Bool {
        guard validationError == nil,
              let normalizedName else {
            return false
        }
        return normalizedName != originalName
    }

    private var fieldBorderColor: Color {
        if shouldShowError && validationError != nil {
            return .red.opacity(0.7)
        }
        return isTextFieldFocused
            ? Color.accentColor.opacity(0.75)
            : Color(.separator).opacity(0.5)
    }

    private func submitIfPossible() {
        guard canSave, let normalizedName else { return }
        onSave(normalizedName)
    }

    private func errorMessage(
        for error: ParticipantGroupNameValidationError
    ) -> String {
        switch error {
        case .empty:
            return String(localized: "meeting.groups.name.empty")
        case .newline:
            return String(localized: "meeting.groups.name.newline")
        case .tooLong:
            return String(localized: "meeting.groups.name.tooLong")
        case .duplicate:
            return String(localized: "meeting.groups.name.duplicate")
        }
    }
}
