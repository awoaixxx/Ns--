import SwiftUI

// MARK: - Scroll chrome (top category bar hide + bottom tab bar shrink)
//
// Root cause of the 1.0 bug: the offset probe was a GeometryReader inside
// the LazyVStack. Once it scrolled offscreen the lazy stack destroyed it,
// the preference value reset to the default 0, and handleScroll treated
// that as "back at top" and re-expanded — before the 70pt accumulation
// threshold could ever be reached. Chrome never hid.
//
// Fix: state lives in one controller owned by RootView; each tab's main
// list reports its offset via onScrollGeometryChange (iOS 18+), with a
// preference probe overlaid on the whole content stack (never lazy-
// destroyed) as the iOS 17 fallback.

@MainActor
final class ScrollChromeController: ObservableObject {
    @Published var hidden = false
    var keyboardUp = false

    private var lastOffset: [String: CGFloat] = [:]
    private var accum: [String: CGFloat] = [:]
    private var suppressUntil = Date.distantPast

    /// offsetY: 0 at top, grows as the user scrolls down (content moves up).
    func handle(id: String, offsetY: CGFloat) {
        let last = lastOffset[id] ?? offsetY
        lastOffset[id] = offsetY
        if keyboardUp { accum[id] = 0; return }
        if offsetY < 40 {            // top / pull-refresh zone: stay expanded
            accum[id] = 0
            setHidden(false)
            return
        }
        if Date() < suppressUntil { accum[id] = 0; return }
        let delta = offsetY - last
        var acc = accum[id] ?? 0
        if (delta > 0 && acc < 0) || (delta < 0 && acc > 0) { acc = 0 }
        acc += delta
        if acc > 24 && offsetY > 80 {          // scrolled down ~24pt
            setHidden(true)
            acc = 0
        } else if acc < -12 {                   // scrolled up ~12pt
            setHidden(false)
            acc = 0
        }
        accum[id] = acc
    }

    func expand(suppressShrink: Bool = false) {
        if suppressShrink { suppressUntil = Date().addingTimeInterval(1.2) }
        accum.removeAll()
        setHidden(false)
    }

    func reset() {
        lastOffset.removeAll()
        accum.removeAll()
        setHidden(false)
    }

    private func setHidden(_ value: Bool) {
        guard hidden != value else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
            hidden = value
        }
    }
}

struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct ScrollChromeModifier: ViewModifier {
    @ObservedObject var chrome: ScrollChromeController
    let id: String

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, newOffset in
                chrome.handle(id: id, offsetY: newOffset)
            }
        } else {
            content
                .coordinateSpace(name: "chromeScroll-\(id)")
                .onPreferenceChange(ScrollOffsetPreferenceKey.self) { values in
                    if let minY = values[id] {
                        chrome.handle(id: id, offsetY: -minY)
                    }
                }
        }
    }
}

extension View {
    /// Apply to a tab's main ScrollView.
    func scrollChrome(_ chrome: ScrollChromeController, id: String) -> some View {
        modifier(ScrollChromeModifier(chrome: chrome, id: id))
    }

    /// iOS 17 fallback probe: overlay on the scroll content stack itself
    /// (not inside the lazy rows, so it is never destroyed while scrolling).
    func scrollChromeTracker(id: String) -> some View {
        overlay(alignment: .top) {
            Color.clear.frame(height: 1)
                .background(GeometryReader { g in
                    Color.clear.preference(
                        key: ScrollOffsetPreferenceKey.self,
                        value: [id: g.frame(in: .named("chromeScroll-\(id)")).minY])
                })
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Swipe-back (interactive pop) for every pushed page
//
// SwiftUI disables the edge swipe-back gesture when the navigation bar is
// hidden (home does hide it). This bridge scans the window for navigation
// controllers and re-enables interactivePopGestureRecognizer with a
// delegate that only lets it begin when there is a page to pop to, so the
// root page never triggers it and list/category horizontal scrolling is
// untouched (edge pan only, no simultaneous recognition).

import UIKit

final class SwipeBackDelegate: NSObject, UIGestureRecognizerDelegate {
    static let shared = SwipeBackDelegate()
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let nav = gestureRecognizer.view as? UINavigationController
                ?? (gestureRecognizer.view?.superview as? UINavigationController) else {
            // The gesture's view is the navigation controller's view; walk up
            // via the responder chain to find its controller.
            var responder: UIResponder? = gestureRecognizer.view
            while let r = responder {
                if let nav = r as? UINavigationController {
                    return nav.viewControllers.count > 1
                }
                responder = r.next
            }
            return false
        }
        return nav.viewControllers.count > 1
    }
}

struct SwipeBackEnabler: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        DispatchQueue.main.async { Self.enable(in: view.window) }
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        DispatchQueue.main.async { Self.enable(in: uiView.window) }
    }
    private static func enable(in window: UIWindow?) {
        guard let window else { return }
        var stack: [UIViewController] = [window.rootViewController].compactMap { $0 }
        while let vc = stack.popLast() {
            if let nav = vc as? UINavigationController,
               let gesture = nav.interactivePopGestureRecognizer {
                gesture.isEnabled = true
                gesture.delegate = SwipeBackDelegate.shared
            }
            stack.append(contentsOf: vc.children)
            if let presented = vc.presentedViewController { stack.append(presented) }
        }
    }
}
