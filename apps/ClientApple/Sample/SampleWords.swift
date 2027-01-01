struct SampleWords: Equatable, Sendable {
    var photos = "Photos"
    var budget = "Budget"
    var tripPlan = "Trip Plan"
    var share = "Share"
    var headline = "Four days by the sea"
    var detail = "Leave on Friday morning, back on Monday night."
    var expenses = ["Train", "Hotel", "Bikes", "Food"]
    var total = "Total"
    var stay = "Where we stay"
    var stayDetail = "A small hotel above the harbor."
    var menus = ["File", "Edit", "View", "Window", "Help"]
    var clock = "Fri 9:41"

    func title(of window: SampleDesktop.Window) -> String {
        switch window {
        case .photos: photos
        case .budget: budget
        case .tripPlan: tripPlan
        }
    }
}
