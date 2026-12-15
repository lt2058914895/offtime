import SwiftUI
import Combine
import UIKit

@MainActor
final class AppActionSheetPresenter: ObservableObject {
    @Published var configuration: AppActionSheetConfiguration?

    func present(_ configuration: AppActionSheetConfiguration) {
        withAnimation(.easeOut(duration: 0.22)) {
            self.configuration = configuration
        }
    }

    func dismiss() {
        withAnimation(.easeIn(duration: 0.18)) {
            configuration = nil
        }
    }
}

struct AppActionSheetAction: Identifiable {
    enum Kind {
        case standard
        case destructive
    }

    let id = UUID()
    let title: String
    var kind: Kind = .standard
    let handler: () -> Void
}

struct AppActionSheetConfiguration: Identifiable {
    let id = UUID()
    let title: String
    var message: String? = nil
    let actions: [AppActionSheetAction]
    let cancelTitle: String
}

struct AppActionSheetOverlay: View {
    let configuration: AppActionSheetConfiguration
    let onDismiss: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
                .accessibilityHidden(true)

            VStack(spacing: 8) {
                actionGroup
                cancelButton
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .transition(.move(edge: .bottom))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("appActionSheet")
        .onAppear {
            UIAccessibility.post(notification: .screenChanged, argument: configuration.title)
        }
    }

    private var actionGroup: some View {
        VStack(spacing: 0) {
            VStack(spacing: 3) {
                Text(configuration.title)
                    .font(.footnote.weight(.semibold))

                if let message = configuration.message {
                    Text(message)
                        .font(.footnote)
                        .lineLimit(2)
                }
            }
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)

            ForEach(Array(configuration.actions.enumerated()), id: \.element.id) { index, action in
                Divider()
                actionButton(action)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var cancelButton: some View {
        Button(action: onDismiss) {
            Text(configuration.cancelTitle)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity)
                .frame(height: 57)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("appActionSheet.cancel")
    }

    private func actionButton(_ action: AppActionSheetAction) -> some View {
        Button {
            onDismiss()
            action.handler()
        } label: {
            Text(action.title)
                .font(.title3)
                .foregroundStyle(action.kind == .destructive ? Color.red : Color.accentColor)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 57)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("appActionSheet.action.\(action.title)")
    }
}
