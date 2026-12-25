import SwiftUI

struct CityCustomNameEditorView: View {
    @Binding private var text: String
    @FocusState private var isTextFieldFocused: Bool

    private let title: String
    private let cityDisplayName: String
    private let originalText: String?
    private let onClear: (() -> Void)?
    private let onCancel: () -> Void
    private let onSave: () -> Void

    init(
        text: Binding<String>,
        title: String,
        cityDisplayName: String,
        originalText: String?,
        onClear: (() -> Void)? = nil,
        onCancel: @escaping () -> Void,
        onSave: @escaping () -> Void
    ) {
        _text = text
        self.title = title
        self.cityDisplayName = cityDisplayName
        self.originalText = originalText
        self.onClear = onClear
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            topActionBar
            header

            TextField(
                String(localized: "city.customName.placeholder"),
                text: $text
            )
            .font(.body)
            .submitLabel(.done)
            .focused($isTextFieldFocused)
            .onSubmit {
                guard canSave else { return }
                onSave()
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
                        isTextFieldFocused
                            ? Color.accentColor.opacity(0.75)
                            : Color(.separator).opacity(0.5),
                        lineWidth: isTextFieldFocused ? 1.5 : 0.5
                    )
            }
            .accessibilityIdentifier("city.customName.field")

            if let onClear {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)

                    Button(role: .destructive, action: onClear) {
                        Text(String(localized: "common.clear"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .frame(minHeight: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("city.customName.clear")
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .presentationDetents([.height(280)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
        .onAppear {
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
            .accessibilityIdentifier("city.customName.cancel")

            Spacer(minLength: 0)

            Button(action: onSave) {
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
            .accessibilityIdentifier("city.customName.save")
        }
    }

    private var canSave: Bool {
        CityDisplay.normalizedCustomName(text)
            != CityDisplay.normalizedCustomName(originalText)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)

            Text(cityDisplayName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
