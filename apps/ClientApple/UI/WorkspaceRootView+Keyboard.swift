import SwiftUI

struct PulledKeys: ViewModifier {
    let pull: KeyboardPull?
    let way: CGFloat
    var areReady = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let share = pull?.shownShare ?? 1
        content
            .allowsHitTesting(areReady)
            .overlay {
                if !areReady {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture {}
                        .accessibilityHidden(true)
                }
            }
            .offset(y: reduceMotion ? 0 : (1 - share) * way)
            .opacity(reduceMotion ? share : 1)
    }
}

extension WorkspaceRootView {
    func phoneKeyboardHeight(on screen: CGSize) -> CGFloat {
        store.screenState.phoneKeyboardHeights[screen.isLandscape]
            ?? FoldGeometryAdapter.likelyPhoneKeyboardHeight(for: screen, isPad: isPadIdiom)
    }

    func keysToShow(in snapshot: FoldGeometrySnapshot) -> KeyboardPlacement? {
        var withKeys = snapshot
        let isPhoneKeyboard = store.keyboardToShow == .phone
        withKeys.isKeyboardShown = !isPhoneKeyboard
        withKeys.phoneKeyboardHeight = isPhoneKeyboard ? phoneKeyboardHeight(on: snapshot.containerSize) : nil
        return FoldGeometryAdapter.computeLayout(for: withKeys).keyboard
    }

    @ViewBuilder
    func keyboardHandles(places: SessionPlaces) -> some View {
        if !isToolFanOpen {
            handle(.firstHandle, places: places)
            handle(.secondHandle, places: places)
        }
        ForEach(store.thumbRest.rings, id: \.x) { place in
            ThumbRestRing()
                .position(place)
                .transition(.opacity)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func handle(_ handle: SessionOverlay, places: SessionPlaces) -> some View {
        if places.frame(of: handle) != nil, let keys = places.keys {
            KeyboardHandle { store.moveKeyboard(isShown: false) }
                .accessibilityHidden(handle == .secondHandle)
                .gesture(PalmGuard(store: store))
                .modifier(KeyboardPullGesture(
                    goal: .hide,
                    isOn: true,
                    isPalm: { store.isPalmOnControls },
                    pull: $keyboardPull,
                    keysHeight: { keys.frame.height },
                    onGoal: { store.moveKeyboard(isShown: false) }
                ))
                .modifier(PulledKeys(pull: keyboardPull, way: places.snapshot.containerSize.height - keys.frame.minY))
                .placed(handle, in: places)
                .transition(.opacity)
        }
    }
}
