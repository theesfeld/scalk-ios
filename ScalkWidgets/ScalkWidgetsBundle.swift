import SwiftUI
import WidgetKit

@main
struct ScalkWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ScalkQuickWidget()
        ScalkControlWidget()
        ScalkCopyControlWidget()
        ScalkQuickCalcControlWidget()
        ScalkLiveActivity()
    }
}
