//
//  TriggerButton.swift
//  AnchoredPopup
//
//  Created by Alisa Mylnikova on 03.07.2026.
//

import SwiftUI

struct TriggerButton<V>: ViewModifier where V: View {
    var id: String
    var params: PopupParameters
    @ViewBuilder var contentBuilder: () -> V

    func body(content: Content) -> some View {
        content
            .background(ScreenMetricsReader())
            // Unlike a preference, this also fires when an ancestor moves the view (a transition, an offset, scrolling) without changing its own size.
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                Task { @MainActor in
                    AnchoredAnimationManager.shared.updateFrame(for: id, frame: frame)
                }
            }
            .simultaneousGesture(
                params.openOnTap ? TapGesture().onEnded { _ in
                    // trigger displaying animation only if popup is hidden
                    let currentState = AnchoredAnimationManager[id]?.state
                    if currentState == .hidden || currentState == nil {
                        hideKeyboard()
                        AnchoredAnimationManager.shared.changeStateForAnimation(for: id, state: .growing)
                    }
                } : nil
            )
            .modifier(PopupPresenter(id: id, params: params, contentBuilder: contentBuilder))
    }
}

struct PopupPresenter<V>: ViewModifier where V: View {
    var id: String
    var params: PopupParameters
    @ViewBuilder var contentBuilder: () -> V

    @State private var showSheet = false

    func body(content: Content) -> some View {
        switch params.displayMode {
        case .sheet:
            content
                .onReceive(AnchoredAnimationManager.shared.statePublisher(for: id)) { animation in
                    if animation?.state == .growing {
                        showSheet = true
                    } else if animation?.state == .hidden {
                        showSheet = false
                    }
                }
                .transparentNonAnimatingFullScreenCover(isPresented: $showSheet, onDismiss: {
                    AnchoredAnimationManager.shared.changeStateForAnimation(for: id, state: .hidden)
                }) {
                    popupWithBackground
                        .environment(\.anchoredPopupDismiss) {
                            AnchoredAnimationManager.shared.changeStateForAnimation(for: id, state: .shrinking)
                        }
                }
        case .window:
            content
                .onReceive(AnchoredAnimationManager.shared.statePublisher(for: id)) { animation in
                    if animation?.state == .growing {
                        WindowManager.showInNewWindow(id: id, closeOnTapOutside: params.closeOnTapOutside, isPassthrough: params.isPassthrough) {
                            popupWithBackground
                        }
                    } else if animation?.state == .hidden {
                        WindowManager.closeWindow(id: id)
                    }
                }
        }
    }

    var popupWithBackground: some View {
        ZStack {
            AnimatedBackgroundView(id: id, background: params.background)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        if params.closeOnTapOutside {
                            // trigger hiding animation
                            AnchoredAnimationManager.shared.changeStateForAnimation(for: id, state: .shrinking)
                        }
                    }
                )
            AnchoredAnimationView(id: id, params: params, contentBuilder: contentBuilder)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}
