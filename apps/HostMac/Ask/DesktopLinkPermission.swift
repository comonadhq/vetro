import AgentHook

extension DesktopLink {
    enum Permission: String {
        case images = "Allow window image requests"
        case actions = "Allow proposals for actions"
        case destinations = "Open apps and HTTPS links"
        case drawing = "Draw inside a canvas"

        var refusal: String {
            "Stopped. This needs the switch “\(rawValue)”. The person disconnects the assistant, connects it again and "
                + "turns the switch on."
        }
    }

    var reviewNotice: String {
        if let reportedClient { return "An assistant says that it is \(reportedClient.rawValue). "
            + "Check what it will receive or change."
        }
        return "Request of an assistant · Check what it will receive or change."
    }

    func missingPermission(for call: DesktopTool) -> Permission? {
        switch call {
        case .look, .inspect(_, .text), .inspect(_, .menus), .inspect(_, .window), .stop: nil
        case .screenshot: options.images ? nil : .images
        case .click, .type, .scroll, .press: readOnly ? .actions : nil
        case .open: readOnly ? .actions : options.destinations ? nil : .destinations
        case .drag, .inspect(_, .drawings): readOnly ? .actions : options.drawing ? nil : .drawing
        }
    }
}
