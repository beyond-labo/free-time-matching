@preconcurrency import EventKitUI
import SwiftUI

/// The system's「新規イベント」sheet, filled in with the plan.
/// It runs outside the app on iOS 17 and later, so the app needs no calendar permission and reads no events.
struct CalendarEventEditor: UIViewControllerRepresentable {
    let plan: PlanHandoff
    let onFinish: (_ saved: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = plan.title
        event.startDate = plan.start
        event.endDate = plan.end
        event.location = plan.area?.rawValue
        event.notes = plan.calendarNotes
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, @preconcurrency EKEventEditViewDelegate {
        private let onFinish: (Bool) -> Void

        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            onFinish(action == .saved)
        }
    }
}
