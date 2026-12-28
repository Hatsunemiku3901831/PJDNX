import SwiftUI

@main struct ManagerApp: App {
    @NSApplicationDelegateAdaptor(ManagerDelegate.self) private var delegate

    var body: some Scene { ManagerScene(model: delegate.model) }
}
