import SwiftUI

private struct PermissionWatch: ViewModifier {
    let controller: HostSessionController

    func body(content: Content) -> some View {
        content.task {
            await controller.recheckPermissions()
            while await (try? Task.sleep(for: .seconds(1))) != nil {
                await controller.lookAtPermissions(alsoInANewStart: false)
            }
        }
    }
}

extension View {
    func watchesPermissions(of controller: HostSessionController) -> some View {
        modifier(PermissionWatch(controller: controller))
    }
}
