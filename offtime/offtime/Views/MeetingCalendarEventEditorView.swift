import EventKitUI
import SwiftUI

/// 使用系统原生编辑器创建日历事件，保存与重复规则处理均由系统完成。
struct MeetingCalendarEventEditorView: UIViewControllerRepresentable {
    let editorContext: MeetingCalendarEditorContext
    let onSaved: () -> Void
    let onCanceled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onSaved: onSaved,
            onCanceled: onCanceled
        )
    }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let controller = EKEventEditViewController()
        controller.eventStore = editorContext.eventStore
        controller.event = editorContext.event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(
        _ uiViewController: EKEventEditViewController,
        context: Context
    ) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onSaved: () -> Void
        let onCanceled: () -> Void

        init(
            onSaved: @escaping () -> Void,
            onCanceled: @escaping () -> Void
        ) {
            self.onSaved = onSaved
            self.onCanceled = onCanceled
        }

        func eventEditViewController(
            _ controller: EKEventEditViewController,
            didCompleteWith action: EKEventEditViewAction
        ) {
            let completion = action == .saved ? onSaved : onCanceled
            controller.dismiss(animated: true) {
                completion()
            }
        }
    }
}
