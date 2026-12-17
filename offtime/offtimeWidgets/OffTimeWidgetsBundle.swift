import SwiftUI
import WidgetKit

@main
struct OffTimeWidgetsBundle: WidgetBundle {
    var body: some Widget {
        OffTimeWidget()
        OffTimeMediumThreeCitiesWidget()
        OffTimeLargeWidget()
        MeetingLiveActivityWidget()
    }
}
