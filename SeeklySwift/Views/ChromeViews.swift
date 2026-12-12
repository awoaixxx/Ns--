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

// Ported from zhihu-minus-minus (huamurui/zhihu-minus-minus, GPL-3.0)
// src/hooks/useCollapsibleChromeScroll.ts + its use in src/app/(tabs)/index.tsx:
// top and bottom bars have SEPARATE offsets (topOffset / bottomOffset),
// each accumulated from the same scroll delta and clamped to its own hide
// distance (top: safe-area top + TOP_NAV_HEIGHT 50; bottom: safe-area
// bottom + BOTTOM_NAV_HEIGHT 64). lastScrollY is always updated to the
// newest position, so scrolling further while fully hidden stores no
// extra distance and reversing direction brings the bars back on the
// first frame. At the very top both offsets reset to 0. The top bar is
// translated up by topOffset with opacity = 1 - topOffset/hideDistance;
// the bottom bar in the original slides down by bottomOffset — here the
// same bottomOffset drives our shrink-to-small-capsule instead.
// No shared-progress value drives both bars anymore. See NOTICE.md.
@MainActor
final class ScrollChromeController: ObservableObject {
    /// One shared instance: RootView owns it as @StateObject, and the
    /// parameterless hidesBottomBar() modifier (used by pushed pages in
    /// other files) reaches the same controller through here.
    static let shared = ScrollChromeController()

    @Published var topOffset: CGFloat = 0
    @Published var bottomOffset: CGFloat = 0
    /// Number of pushed pages currently on screen (see hidesBottomBar()).
    /// RootView shows the bottom bar only while this is 0, i.e. on the
    /// five tab root pages.
    @Published var pushedDepth: Int = 0
    var keyboardUp = false

    // insets.top (~59) + TOP_NAV_HEIGHT (50); insets.bottom (~34) + BOTTOM_NAV_HEIGHT (64)
    let topHideDistance: CGFloat = 109
    let bottomHideDistance: CGFloat = 98
    var bottomProgress: CGFloat { min(1, max(0, bottomOffset / bottomHideDistance)) }
    var topVisibility: CGFloat { min(1, max(0, 1 - topOffset / topHideDistance)) }

    /// Bottom-bar latch: once scrolling down has shrunk the bar all the
    /// way to the small capsule, scrolling (either direction) no longer
    /// changes bottomOffset. Only tapping the capsule
    /// (expandBottomBar) or switching tab (reset) releases it.
    private var bottomLocked = false
    private var lastScrollY: [String: CGFloat] = [:]
    private var suppressBottomUntil = Date.distantPast

    /// offsetY: 0 at top, grows as the user scrolls down (content moves up).
    func handle(id: String, offsetY: CGFloat) {
        let currentY = offsetY
        if keyboardUp {
            // Keyboard up: pause all chrome accumulation, change nothing.
            // In particular do NOT expand a shrunk bottom bar.
            lastScrollY[id] = currentY
            return
        }
        if currentY <= 0 {
            // Back at the top the TOP bar always shows. The bottom bar
            // does not auto-expand here either: a shrunk/locked capsule
            // stays shrunk until tapped.
            topOffset = 0
            lastScrollY[id] = currentY
            return
        }
        if let last = lastScrollY[id] {
            let delta = currentY - last
            // Top bar: follows the scroll both ways (down hides, up shows).
            topOffset = min(topHideDistance, max(0, topOffset + delta))
            // Bottom bar: while locked, scroll deltas never move it.
            // Before the latch engages it still follows both ways; once
            // it reaches the fully-shrunk capsule it latches.
            if !bottomLocked {
                let suppressingShrink = delta > 0 && Date() < suppressBottomUntil
                if !suppressingShrink {
                    bottomOffset = min(bottomHideDistance, max(0, bottomOffset + delta))
                    if bottomOffset >= bottomHideDistance { bottomLocked = true }
                }
            }
        }
        // Always take the newest position as the next frame's baseline:
        // fully hidden + more scrolling accumulates nothing extra, and
        // scrolling back up starts restoring the top bar on the first frame.
        lastScrollY[id] = currentY
    }

    /// Show the TOP bar only (refresh, category switch, ...). This used
    /// to expand both bars; it must not release a locked bottom capsule,
    /// which only a manual capsule tap may expand.
    func expand() {
        guard topOffset != 0 else { return }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
            topOffset = 0
        }
    }

    /// Manual capsule tap: the ONLY scroll-independent way to expand the
    /// bottom bar. Releases the latch and suppresses re-shrinking for a
    /// short window so the still-moving list does not immediately
    /// shrink it again; after that, scrolling down shrinks (and
    /// re-latches) it as usual. The top bar is left to the scroll.
    func expandBottomBar(suppressShrink: Bool = true) {
        bottomLocked = false
        if suppressShrink { suppressBottomUntil = Date().addingTimeInterval(1.2) }
        guard bottomOffset != 0 else { return }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
            bottomOffset = 0
        }
    }

    /// Tab switch: the new tab's root page starts with both bars shown
    /// and no pushed pages. This is not scroll auto-expand; it is the
    /// root-page state. Also the safety net for pushedDepth: any count
    /// leaked by a destroyed navigation stack is cleared here, and a
    /// late onDisappear from the old stack is clamped at 0 below.
    func reset() {
        lastScrollY.removeAll()
        bottomLocked = false
        suppressBottomUntil = .distantPast
        pushedDepth = 0
        guard topOffset != 0 || bottomOffset != 0 else { return }
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
            topOffset = 0
            bottomOffset = 0
        }
    }

    func pushedPageAppeared() { pushedDepth += 1 }
    func pushedPageDisappeared() { pushedDepth = max(0, pushedDepth - 1) }
}

/// Marks a pushed (non-tab-root) page: while any such page is on screen
/// RootView hides the bottom bar. Apply to the root view of every page
/// reached by navigationDestination / NavigationLink push. Sheets do
/// not need it (they cover the bar themselves).
///
/// Counting: @State counted makes appear/disappear strictly paired per
/// view instance, so push A->B (B appears +1, A disappears -1), pop
/// (A appears +1, B disappears -1), sheet over a pushed page, and tab
/// switches (reset() zeroes, late disappearances clamp at 0) can never
/// leak the count and strand the bar hidden on a tab root page.
struct HideBottomBarModifier: ViewModifier {
    @State private var counted = false
    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !counted else { return }
                counted = true
                ScrollChromeController.shared.pushedPageAppeared()
            }
            .onDisappear {
                guard counted else { return }
                counted = false
                ScrollChromeController.shared.pushedPageDisappeared()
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
    /// Apply to a pushed page's root view to hide the bottom tab bar
    /// while it (or anything pushed above it) is on screen.
    func hidesBottomBar() -> some View {
        modifier(HideBottomBarModifier())
    }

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
