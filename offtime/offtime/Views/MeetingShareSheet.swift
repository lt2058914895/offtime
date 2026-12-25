import SwiftUI
import Photos
import UIKit

struct MeetingSharePayload: Identifiable {
    let id = UUID()
    let event: MeetingCalendarEvent
    let use24Hour: Bool
    var title: String? = nil
    var notes: String? = nil
}

struct BottomSheetActionCard: View {
    let title: String
    let detail: String
    let systemImage: String
    var isLoading = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Group {
                    if isLoading {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 38, height: 38)
                .background(Color.accentColor, in: Circle())

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }
}

/// 分享日程：只负责分享日历文件和图片，不申请日历或通知权限。
struct MeetingShareSheet: View {
    let payload: MeetingSharePayload
    let showsCalendarFileAction: Bool
    let onEdit: (() -> Void)?
    let liveActivityMeeting: MeetingModel?

    @Environment(\.dismiss) private var dismiss
    @State private var stage: ShareStage = .actions
    @State private var previewImage: UIImage?
    @State private var isPreparingImage = false
    @State private var isSavingImage = false
    @State private var isLiveActivityActive = false
    @State private var isUpdatingLiveActivity = false
    @State private var pendingShare: PendingMeetingShare?
    @State private var shareAlert: MeetingShareAlert?
    @State private var toastMessage: String?

    private enum ShareStage: Equatable {
        case actions
        case imagePreview
    }

    init(
        payload: MeetingSharePayload,
        showsCalendarFileAction: Bool = true,
        onEdit: (() -> Void)? = nil,
        liveActivityMeeting: MeetingModel? = nil
    ) {
        self.payload = payload
        self.showsCalendarFileAction = showsCalendarFileAction
        self.onEdit = onEdit
        self.liveActivityMeeting = liveActivityMeeting
    }

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .actions:
                    optionsContent
                case .imagePreview:
                    imagePreviewContent
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if stage == .imagePreview {
                    AppToolbarItem(placement: .topBarLeading) {
                        AppNavigationIconButton(
                            systemImage: "chevron.left",
                            accessibilityLabel: String(localized: "common.back"),
                            action: backToOptions
                        )
                    }
                }

                AppToolbarItem(placement: .topBarTrailing) {
                    AppNavigationIconButton(
                        systemImage: "xmark",
                        accessibilityLabel: String(localized: "common.close"),
                        action: { dismiss() }
                    )
                }
            }
            .sheet(item: $pendingShare) { share in
                ShareSheet(items: share.items) {
                    share.cleanup?()
                    pendingShare = nil
                }
            }
            .alert(
                shareAlert?.title ?? "",
                isPresented: Binding(
                    get: { shareAlert != nil },
                    set: { if !$0 { shareAlert = nil } }
                ),
                presenting: shareAlert
            ) { alert in
                if alert.showsSettingsAction {
                    Button(String(localized: "meeting.share.save.settings.action")) {
                        openSettings()
                    }
                }
                Button(String(localized: "common.ok"), role: .cancel) {}
            } message: { alert in
                Text(alert.message)
            }
            .toast(message: $toastMessage)
            .task(id: liveActivityMeeting?.id) {
                guard let liveActivityMeeting else {
                    isLiveActivityActive = false
                    return
                }
                isLiveActivityActive = MeetingLiveActivityService.shared.isActive(
                    for: liveActivityMeeting.id
                )
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var navigationTitle: String {
        switch stage {
        case .actions:
            return String(localized: "meeting.actions.title")
        case .imagePreview:
            return String(localized: "meeting.share.preview.title")
        }
    }

    private var optionsContent: some View {
        ScrollView {
            VStack(spacing: 10) {
                if showsCalendarFileAction {
                    BottomSheetActionCard(
                        title: String(localized: "meeting.share.ics.action"),
                        detail: String(localized: "meeting.share.ics.hint"),
                        systemImage: "calendar.badge.plus"
                    ) {
                        shareCalendarFile()
                    }
                }

                BottomSheetActionCard(
                    title: String(localized: "meeting.share.image.action"),
                    detail: String(localized: "meeting.share.image.hint"),
                    systemImage: "photo.on.rectangle",
                    isLoading: isPreparingImage
                ) {
                    showImagePreview()
                }

                if let liveActivityMeeting {
                    BottomSheetActionCard(
                        title: String(
                            localized: isLiveActivityActive
                                ? "meeting.liveActivity.action.stop"
                                : "meeting.liveActivity.action.start"
                        ),
                        detail: String(
                            localized: isLiveActivityActive
                                ? "meeting.liveActivity.detail.stop"
                                : "meeting.liveActivity.detail.start"
                        ),
                        systemImage: isLiveActivityActive
                            ? "timer.circle.fill"
                            : "timer",
                        isLoading: isUpdatingLiveActivity
                    ) {
                        toggleLiveActivity(for: liveActivityMeeting)
                    }
                }

                if let onEdit {
                    BottomSheetActionCard(
                        title: String(localized: "meeting.list.action.edit"),
                        detail: String(localized: "meeting.list.action.edit.hint"),
                        systemImage: "square.and.pencil"
                    ) {
                        onEdit()
                        dismiss()
                    }
                }
            }
            .padding(.vertical, 16)
            .appCentered(
                maxWidth: AppPageWidth.content,
                iphoneMaxWidth: 760,
                horizontalPadding: 16
            )
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var imagePreviewContent: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let previewImage {
                    Image(uiImage: previewImage)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: Color.black.opacity(0.08), radius: 10, y: 4)
                        .accessibilityLabel(Text(String(localized: "meeting.share.preview.title")))
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .frame(height: 380)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
            .appCentered(
                maxWidth: AppPageWidth.content,
                iphoneMaxWidth: 760,
                horizontalPadding: 16
            )
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            imageShareBar
        }
    }

    private var imageShareBar: some View {
        HStack(spacing: 10) {
            Button {
                saveImageToPhotos()
            } label: {
                HStack(spacing: 7) {
                    if isSavingImage {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.blue)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                    }

                    Text(
                        String(
                            localized: isSavingImage
                                ? "meeting.share.save.saving"
                                : "meeting.share.save.action"
                        )
                    )
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.blue)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(
                    Color(uiColor: .systemBackground),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.blue.opacity(0.55), lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
            .disabled(isSavingImage)

            Button {
                shareImage()
            } label: {
                Text(String(localized: "meeting.share.image.action"))
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.blue, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 10)
        .padding(.bottom, 12)
        .appCentered(
            maxWidth: AppPageWidth.content,
            iphoneMaxWidth: 760,
            horizontalPadding: 16
        )
        .background(.bar)
    }

    private func showImagePreview() {
        guard !isPreparingImage else { return }

        if previewImage != nil {
            withAnimation(.easeInOut(duration: 0.2)) {
                stage = .imagePreview
            }
            return
        }

        isPreparingImage = true
        Task { @MainActor in
            await Task.yield()
            let image = MeetingShareImageRenderer.makeImage(payload: payload)
            isPreparingImage = false

            guard let image else {
                stage = .actions
                shareAlert = MeetingShareAlert(
                    title: String(localized: "meeting.share.failed.title"),
                    message: String(localized: "meeting.share.image.failed.message")
                )
                return
            }

            previewImage = image
            withAnimation(.easeInOut(duration: 0.2)) {
                stage = .imagePreview
            }
        }
    }

    private func backToOptions() {
        withAnimation(.easeInOut(duration: 0.2)) {
            stage = .actions
        }
    }

    private func shareImage() {
        guard let previewImage else {
            shareAlert = MeetingShareAlert(
                title: String(localized: "meeting.share.failed.title"),
                message: String(localized: "meeting.share.image.failed.message")
            )
            return
        }

        pendingShare = PendingMeetingShare(items: [previewImage])
    }

    private func saveImageToPhotos() {
        guard let previewImage, !isSavingImage else { return }

        isSavingImage = true
        Task { @MainActor in
            defer { isSavingImage = false }

            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                shareAlert = MeetingShareAlert(
                    title: String(localized: "meeting.share.save.permission.title"),
                    message: AppDisplay.text(
                        "meeting.share.save.permission.message",
                        AppDisplay.name
                    ),
                    showsSettingsAction: true
                )
                return
            }

            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: previewImage)
                }
                toastMessage = String(localized: "meeting.share.save.success")
            } catch {
                shareAlert = MeetingShareAlert(
                    title: String(localized: "meeting.share.save.failed.title"),
                    message: String(localized: "meeting.share.save.failed.message")
                )
            }
        }
    }

    private func shareCalendarFile() {
        do {
            let url = try MeetingCalendarExportService.makeTemporaryFile(event: payload.event)
            pendingShare = PendingMeetingShare(items: [url]) {
                MeetingCalendarExportService.removeTemporaryFile(at: url)
            }
        } catch {
            stage = .actions
            shareAlert = MeetingShareAlert(
                title: String(localized: "meeting.share.failed.title"),
                message: String(localized: "meeting.share.failed.message")
            )
        }
    }

    private func toggleLiveActivity(for meeting: MeetingModel) {
        guard !isUpdatingLiveActivity else { return }
        isUpdatingLiveActivity = true
        Task { @MainActor in
            defer { isUpdatingLiveActivity = false }

            if isLiveActivityActive {
                await MeetingLiveActivityService.shared.end(for: meeting.id)
                isLiveActivityActive = false
                toastMessage = String(localized: "meeting.liveActivity.stopped")
                return
            }

            do {
                try await MeetingLiveActivityService.shared.start(for: meeting)
                isLiveActivityActive = true
                toastMessage = String(localized: "meeting.liveActivity.started")
            } catch let error as MeetingLiveActivityError {
                shareAlert = MeetingShareAlert(
                    title: String(localized: "meeting.liveActivity.failed.title"),
                    message: error.localizedDescription,
                    showsSettingsAction: error.requiresSettingsAction
                )
            } catch {
                shareAlert = MeetingShareAlert(
                    title: String(localized: "meeting.liveActivity.failed.title"),
                    message: String(localized: "meeting.liveActivity.error.failed")
                )
            }
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

private struct PendingMeetingShare: Identifiable {
    let id = UUID()
    let items: [Any]
    var cleanup: (() -> Void)?
}

private struct MeetingShareAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var showsSettingsAction = false
}

@MainActor
private enum MeetingShareImageRenderer {
    static func makeImage(payload: MeetingSharePayload) -> UIImage? {
        let renderer = ImageRenderer(
            content: MeetingShareCardView(payload: payload)
                .environment(\.colorScheme, .light)
        )
        renderer.scale = 3
        renderer.isOpaque = false
        guard let image = renderer.uiImage else { return nil }
        return flattenedImage(image)
    }

    private static func flattenedImage(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true

        let bounds = CGRect(origin: .zero, size: image.size)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            UIColor(red: 0.95, green: 0.95, blue: 0.97, alpha: 1).setFill()
            context.fill(bounds)
            image.draw(in: bounds)
        }
    }
}

private struct MeetingShareCardView: View {
    let payload: MeetingSharePayload

    private var event: MeetingCalendarEvent {
        payload.event
    }

    private var endDate: Date {
        event.startDate.addingTimeInterval(Double(event.durationMinutes) * 60)
    }

    private var localTimezone: TimeZone {
        TimeZone(identifier: event.localTimezoneId) ?? .current
    }

    private var cityTitle: String {
        let names = event.participants.map {
            CityDisplay.primaryName(
                cityName: $0.cityName,
                cityEn: $0.cityEn,
                customName: $0.customName
            )
        }
        guard !names.isEmpty else {
            return String(localized: "meeting.ics.summary.empty")
        }
        return names.joined(separator: String(localized: "meeting.slots.constraints.join"))
    }

    private var displayTitle: String {
        let custom = payload.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? cityTitle : custom
    }

    private var localDateText: String {
        DateDisplayFormat.dateWithWeekday(event.startDate, timezone: localTimezone)
    }

    private var localTimeText: String {
        DateDisplayFormat.timeRange(
            start: event.startDate,
            end: endDate,
            timezone: localTimezone,
            use24Hour: payload.use24Hour
        )
    }

    private var cityRows: [MeetingShareCityRow] {
        event.participants.enumerated().map { index, participant in
            let timezone = participant.timezoneId.flatMap(TimeZone.init(identifier:))
            return MeetingShareCityRow(
                id: index,
                cityName: CityDisplay.primaryName(
                    cityName: participant.cityName,
                    cityEn: participant.cityEn,
                    customName: participant.customName
                ),
                secondaryCityName: CityDisplay.secondaryName(
                    cityName: participant.cityName,
                    cityEn: participant.cityEn,
                    customName: participant.customName
                ),
                dateText: timezone.map {
                    DateDisplayFormat.dateWithWeekday(event.startDate, timezone: $0)
                },
                timeText: timezone.map {
                    DateDisplayFormat.timeRange(
                        start: event.startDate,
                        end: endDate,
                        timezone: $0,
                        use24Hour: payload.use24Hour
                    )
                }
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(displayTitle)
                .font(.headline)
                .foregroundStyle(Color.black)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let notesText {
                Text(notesText)
                    .font(.subheadline)
                    .foregroundStyle(Color(white: 0.22))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .center, spacing: 8) {
                Text(localDateText)
                    .font(.headline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(localTimeText)
                    .font(.headline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)

                Spacer(minLength: 0)
            }

            if let recurrence = event.recurrence {
                HStack(spacing: 5) {
                    Image(systemName: "repeat")
                        .font(.caption.weight(.semibold))
                    Text(recurrence.frequency.localizedTitle)
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.blue)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.blue.opacity(0.10), in: Capsule())
            }

            if !cityRows.isEmpty {
                Divider()

                VStack(spacing: 8) {
                    ForEach(cityRows) { row in
                        cityRow(row)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: 390, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: Color.black.opacity(0.04), radius: 4, y: 2)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
        }
        .padding(20)
        .background(Color(red: 0.95, green: 0.95, blue: 0.97))
    }

    private func cityRow(_ row: MeetingShareCityRow) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.cityName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color(white: 0.42))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let secondaryCityName = row.secondaryCityName {
                    Text(secondaryCityName)
                        .font(.caption2)
                        .foregroundStyle(Color(white: 0.52))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 8)

            if let dateText = row.dateText, let timeText = row.timeText {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(dateText)
                            .font(.caption)
                            .foregroundStyle(Color(white: 0.42))
                            .lineLimit(1)

                        Text(timeText)
                            .font(.caption)
                            .foregroundStyle(Color(white: 0.42))
                            .lineLimit(1)
                    }

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(dateText)
                            .font(.caption)
                            .foregroundStyle(Color(white: 0.42))
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)

                        Text(timeText)
                            .font(.caption)
                            .foregroundStyle(Color(white: 0.42))
                            .lineLimit(1)
                    }
                }
            } else {
                Text(verbatim: "—")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(white: 0.42))
            }
        }
    }

    private var notesText: String? {
        let trimmed = payload.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

}

private struct MeetingShareCityRow: Identifiable {
    let id: Int
    let cityName: String
    let secondaryCityName: String?
    let dateText: String?
    let timeText: String?
}
