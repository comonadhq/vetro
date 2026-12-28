import SwiftUI
import WidgetKit

@main
struct VetroWidgetsBundle: WidgetBundle {
    var body: some Widget {
        VetroHostWidget()
        VetroStatusWidget()
        ConnectionLiveActivity()
        VetroControlCenterWidget()
        VetroControlCenterPowerWidget()
    }
}
