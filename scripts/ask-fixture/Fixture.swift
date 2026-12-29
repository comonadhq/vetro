import AppKit

@MainActor
final class Fixture: NSObject {
    private let page = NSTextField(labelWithString: "Page 1")
    private let state = NSTextField(labelWithString: "Preview off")
    private let danger = NSTextField(labelWithString: "Nothing deleted")
    private let window = NSWindow(
        contentRect: NSRect(x: 40, y: 60, width: 520, height: 420),
        styleMask: [.titled], backing: .buffered, defer: false
    )
    private var number = 1

    func show() {
        window.title = "Fixture Letter"
        window.level = .floating
        window.isReleasedWhenClosed = false
        let captions = NSButton(checkboxWithTitle: "Captions", target: nil, action: nil)
        let rows: [[NSView]] = [
            [page, state, danger],
            [button("Previous Page", #selector(back)), button("Next Page", #selector(forward))],
            [button("Preview", #selector(preview)), button("Delete All", #selector(erase)), captions],
            [NSTextField(labelWithString: "Order"), field("Quantity")],
            [NSTextField(labelWithString: "Text"), field("Note")]
        ] + (0 ..< 8).map { row in (0 ..< 5).map { button("Tool \(row * 5 + $0 + 1)", #selector(nothing)) } }
        let stack = NSStackView(views: rows.map { row in
            let line = NSStackView(views: row)
            line.spacing = 8
            return line
        })
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        window.contentView = stack
        window.orderFrontRegardless()
        window.makeMain()
    }

    private func field(_ name: String) -> NSTextField {
        let field = NSTextField(string: "")
        field.placeholderString = name
        field.setAccessibilityTitle(name)
        field.widthAnchor.constraint(equalToConstant: 260).isActive = true
        return field
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }

    private func turn(to next: Int) {
        number = next
        page.stringValue = "Page \(number)"
    }

    @objc private func forward() { turn(to: number + 1) }
    @objc private func back() { turn(to: max(1, number - 1)) }
    @objc private func preview() { state.stringValue = state.stringValue == "Preview on" ? "Preview off" : "Preview on"
    }

    @objc private func erase() { danger.stringValue = "Deleted" }
    @objc private func nothing() {}
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let fixture = Fixture()
fixture.show()
print(ProcessInfo.processInfo.processIdentifier)
fflush(stdout)
DispatchQueue.main.asyncAfter(deadline: .now() + 90) { exit(0) }
app.run()
