import SwiftUI
import UIKit

/// Coda's page slide timing, shared by SwiftUI and Core Animation so every
/// push matches the bottom tab bar.
enum CodaPageTransition {
    static let duration: TimeInterval = 0.38
    static var timing: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
    }
    static var animation: Animation {
        .timingCurve(0.32, 0.72, 0, 1, duration: duration)
    }
}

/// The native iOS 26 TabView swaps pages without motion. A system push
/// transition on its page container slides the next page in and out while
/// the floating tab bar and bottom accessory stay put.
@MainActor
enum NativeTabPush {
    static func push(forward: Bool) {
        guard let container = pageContainer() else { return }
        let transition = CATransition()
        transition.type = .push
        transition.subtype = forward ? .fromRight : .fromLeft
        transition.duration = CodaPageTransition.duration
        transition.timingFunction = CodaPageTransition.timing
        container.layer.add(transition, forKey: "claria.tabPush")
    }

    private static weak var cachedContainer: UIView?
    private static weak var cachedTabs: UITabBarController?

    private static func pageContainer() -> UIView? {
        if let view = cachedContainer, let tabs = cachedTabs,
           view.window?.isKeyWindow == true, view.superview === tabs.viewIfLoaded,
           !view.isHidden, view.bounds.size == tabs.view.bounds.size {
            return view
        }
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .filter(\.isKeyWindow)
        for window in windows {
            guard let controller = tabBarController(in: window.rootViewController) else { continue }
            let container = controller.view.subviews.first { view in
                !view.isHidden && view.bounds.size == controller.view.bounds.size
                    && !controller.tabBar.isDescendant(of: view)
            }
            if let container {
                cachedTabs = controller
                cachedContainer = container
                return container
            }
        }
        return nil
    }

    private static func tabBarController(in controller: UIViewController?) -> UITabBarController? {
        guard let controller else { return nil }
        if let tabs = controller as? UITabBarController { return tabs }
        for child in controller.children {
            if let tabs = tabBarController(in: child) { return tabs }
        }
        return nil
    }
}