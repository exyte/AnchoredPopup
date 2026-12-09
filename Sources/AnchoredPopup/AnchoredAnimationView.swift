//
//  AnchoredAnimationView.swift
//  AnchoredPopup
//
//  Created by Alisa Mylnikova on 03.07.2026.
//

import SwiftUI

struct AnchoredAnimationView<V>: View where V: View {
    @ObservedObject private var metrics = AnchoredPopupMetrics.shared

    var id: String
    var params: PopupParameters
    var contentBuilder: () -> V

    @State private var animatableOpacity: CGFloat = 0
    @State private var animatableScale: CGSize = .zero
    @State private var animatableOffset: CGSize = .zero

    @State private var triggerButtonFrame: CGRect = .zero
    @State private var contentSize: CGSize = .zero

    @State private var isAnimating = false

    var body: some View {
        VStack {
            contentBuilder()
                .overlay(GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            Task { @MainActor in
                                contentSize = geo.size
                                if let animation = AnchoredAnimationManager.shared.animations.first(where: { $0.id == id }) {
                                    setupAndLaunchAnimation(animation)
                                }
                            }
                        }
                        .onChange(of: geo.size) { _, newSize in
                            contentSize = newSize
                            refreshDisplayedLayoutIfNeeded()
                        }
                })
                .scaleEffect(animatableScale)
                .offset(animatableOffset)
                .offset(x: triggerButtonFrame.midX - windowBounds.width / 2,
                        y: triggerButtonFrame.midY - windowBounds.height / 2)
                .opacity(animatableOpacity)
                .simultaneousGesture(
                    TapGesture().onEnded { gesture in
                        if params.closeOnTap {
                            // trigger hiding animation
                            AnchoredAnimationManager.shared.changeStateForAnimation(for: id, state: .shrinking)
                        }
                    }
                )
        }
        .onReceive(AnchoredAnimationManager.shared.framePublisher(for: id)) { animation in
            if let animation, triggerButtonFrame != animation.buttonFrame {
                triggerButtonFrame = animation.buttonFrame
                refreshDisplayedLayoutIfNeeded()
            }
        }
        .onReceive(AnchoredAnimationManager.shared.statePublisher(for: id)) { animation in
            if let animation {
                setupAndLaunchAnimation(animation)
            }
        }
        .onChange(of: metrics.contentSize) { _, _ in refreshDisplayedLayoutIfNeeded() }
        .onChange(of: metrics.safeAreaInsets) { _, _ in refreshDisplayedLayoutIfNeeded() }
    }

    /// Window size, safe area, trigger position and content size can all change independently
    /// (rotation, fold-state changes) while the popup just sits there - re-snap it to where it
    /// should be instead of leaving it frozen at whatever was true when it last animated.
    private func refreshDisplayedLayoutIfNeeded() {
        guard !isAnimating,
              let animation = AnchoredAnimationManager.shared.animations.first(where: { $0.id == id }),
              animation.state == .displayed else { return }

        setDisplayedState()
    }

    private func setupAndLaunchAnimation(_ animation: AnchoredAnimationManager.AnimationItem) {
        if contentSize == .zero || triggerButtonFrame == .zero { return }

        // ignore repeated growing requests while growing animation is in progress
        // but allow shrinking to interrupt growing
        if isAnimating && animation.state == .growing { return }

        switch animation.state {
        case .growing:
            isAnimating = true
            setHiddenState()

            withAnimation(params.animation) {
                setDisplayedState()
            } completion: {
                // only update state if in growing state and not interrupted by shrinking
                let currentState = AnchoredAnimationManager.shared.animations.first(where: { $0.id == id })?.state
                if currentState == .growing {
                    AnchoredAnimationManager.shared.changeStateForAnimation(for: id, state: .displayed)
                }
                isAnimating = false
            }

        case .shrinking:
            isAnimating = true
            withAnimation(params.animation) {
                switch params.disappearStyle {
                case .shrinkToAnchor: setHiddenState()
                case .fade: animatableOpacity = 0
                }
            } completion: {
                AnchoredAnimationManager.shared.changeStateForAnimation(for: id, state: .hidden)
                isAnimating = false
            }

        case .displayed:
            // a view that mounts after another instance already finished growing
            // (e.g. a previous instance is still tearing down when a new one appears)
            // needs to snap straight to the displayed state instead of staying hidden
            setDisplayedState()

        case .hidden:
            setHiddenState()
        }
    }

    private func setHiddenState() {
        animatableOffset = .zero
        animatableScale = calculateHiddenScale()
        animatableOpacity = 0
    }

    private func setDisplayedState() {
        animatableOffset = calculateDisplayedOffset()
        animatableScale = CGSize(width: 1, height: 1)
        animatableOpacity = 1
    }

    /// start with popup matching trigger's position and size
    private func calculateHiddenScale() -> CGSize {
        let tw = triggerButtonFrame.width
        let th = triggerButtonFrame.height
        let pw = contentSize.width
        let ph = contentSize.height
        return CGSize(width: tw/pw, height: th/ph)
    }

    /// starting position is center of the trigger
    private func calculateDisplayedOffset() -> CGSize {
        let cw = contentSize.width
        let ch = contentSize.height

        switch params.position {
        case .anchorRelative(let p, let boundsMode):
            let baseOffset = anchorRelativeBaseOffset(point: p, contentWidth: cw, contentHeight: ch)
            guard boundsMode != .free else { return baseOffset }
            return clampedOffsetKeepingPopupInBounds(
                baseOffset: baseOffset,
                contentWidth: cw,
                contentHeight: ch,
                bounds: bounds(for: boundsMode)
            )

        case .auto:
            let bounds = safeAreaBounds()
            let autoPoint = autoAnchorPoint(contentWidth: cw, contentHeight: ch, bounds: bounds)
            let baseOffset = anchorRelativeBaseOffset(point: autoPoint, contentWidth: cw, contentHeight: ch)
            return clampedOffsetKeepingPopupInBounds(
                baseOffset: baseOffset,
                contentWidth: cw,
                contentHeight: ch,
                bounds: bounds
            )

        case .screenRelative(let p, let boundsMode):
            let bounds = bounds(for: boundsMode)
            let tx = triggerButtonFrame.midX
            let ty = triggerButtonFrame.midY

            // normalization: (0, 1) -> (1, -1)
            let px = -2 * p.x + 1
            let py = -2 * p.y + 1

            // the content view center is currently same as anchor view
            // -tx: put middle of popup into (0,0)
            // bounds.minX + bounds.width * p.x: put middle of popup into required unit point of the bounds
            // cw/2 * px: align required unit point of popup with the bounds
            let rawOffset = CGSize(width: -tx + bounds.minX + bounds.width * p.x + cw/2 * px, height: -ty + bounds.minY + bounds.height * p.y + ch/2 * py)
            guard boundsMode != .free else { return rawOffset }
            return clampedOffsetKeepingPopupInBounds(
                baseOffset: rawOffset,
                contentWidth: cw,
                contentHeight: ch,
                bounds: bounds
            )

        case .absolute(let point, let position):
            let tx = triggerButtonFrame.midX
            let ty = triggerButtonFrame.midY

            // normalization: (0, 1) -> (1, -1)
            let px = -2 * point.x + 1
            let py = -2 * point.y + 1

            // the content view center is currently same as anchor view
            // -tx: put middle of popup into (0,0)
            // position.x: put middle of popup into the exact screen position
            // cw/2 * px: align the specified unit point of popup with that position
            return CGSize(width: -tx + position.x + cw/2 * px, height: -ty + position.y + ch/2 * py)
        }
    }

    private func anchorRelativeBaseOffset(
        point p: UnitPoint,
        contentWidth cw: CGFloat,
        contentHeight ch: CGFloat
    ) -> CGSize {
        let tw = triggerButtonFrame.width
        let th = triggerButtonFrame.height

        // difference between centers
        let w = cw/2 - tw/2
        let h = ch/2 - th/2

        // normalization: (0, 1) -> (1, -1)
        let px = -2 * p.x + 1
        let py = -2 * p.y + 1

        // the content view center is currently same as anchor view
        // +/- the difference between centers
        return CGSize(width: w * px, height: h * py)
    }

    private func clampedOffsetKeepingPopupInBounds(
        baseOffset: CGSize,
        contentWidth cw: CGFloat,
        contentHeight ch: CGFloat,
        bounds: CGRect
    ) -> CGSize {
        let triggerCenter = CGPoint(x: triggerButtonFrame.midX, y: triggerButtonFrame.midY)
        let desiredCenter = CGPoint(x: triggerCenter.x + baseOffset.width, y: triggerCenter.y + baseOffset.height)

        let halfW = cw / 2
        let halfH = ch / 2

        // If popup is larger than bounds, keep as much visible as possible by clamping using bounds half-size
        let clampedHalfW = min(halfW, bounds.width / 2)
        let clampedHalfH = min(halfH, bounds.height / 2)

        let minCenterX = bounds.minX + clampedHalfW
        let maxCenterX = bounds.maxX - clampedHalfW
        let minCenterY = bounds.minY + clampedHalfH
        let maxCenterY = bounds.maxY - clampedHalfH

        let clampedCenter = CGPoint(
            x: min(max(desiredCenter.x, minCenterX), maxCenterX),
            y: min(max(desiredCenter.y, minCenterY), maxCenterY)
        )

        return CGSize(width: clampedCenter.x - triggerCenter.x, height: clampedCenter.y - triggerCenter.y)
    }

    private func autoAnchorPoint(contentWidth cw: CGFloat, contentHeight ch: CGFloat, bounds: CGRect) -> UnitPoint {
        let candidates: [UnitPoint] = [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing]
        let triggerCenter = CGPoint(x: triggerButtonFrame.midX, y: triggerButtonFrame.midY)

        // Stay on the same side of the screen as the anchor
        let preferredX: CGFloat = triggerCenter.x < bounds.midX ? 0 : 1
        let preferredY: CGFloat = triggerCenter.y < bounds.midY ? 0 : 1

        func overflowScore(for point: UnitPoint) -> CGFloat {
            let baseOffset = anchorRelativeBaseOffset(point: point, contentWidth: cw, contentHeight: ch)
            let center = CGPoint(x: triggerCenter.x + baseOffset.width, y: triggerCenter.y + baseOffset.height)
            let frame = CGRect(x: center.x - cw/2, y: center.y - ch/2, width: cw, height: ch)

            let overflowLeft = max(bounds.minX - frame.minX, 0)
            let overflowRight = max(frame.maxX - bounds.maxX, 0)
            let overflowTop = max(bounds.minY - frame.minY, 0)
            let overflowBottom = max(frame.maxY - bounds.maxY, 0)

            // Minimize how much of the popup goes outside bounds
            let overflow = overflowLeft + overflowRight + overflowTop + overflowBottom

            // Choose the closest corner for the anchor
            let tieBreaker = abs(point.x - preferredX) * 0.001 + abs(point.y - preferredY) * 0.001
            return overflow + tieBreaker
        }

        return candidates.min(by: { overflowScore(for: $0) < overflowScore(for: $1) }) ?? .bottomLeading
    }

    private var windowBounds: CGRect {
        CGRect(origin: .zero, size: metrics.contentSize)
    }

    private func safeAreaBounds() -> CGRect {
        // never query UIWindow.safeAreaInsets imperatively - it's unreliable on foldables like iPhone Duo.
        // `metrics` is measured live at the app's real window root, so it stays correct across rotation.
        let insets = metrics.safeAreaInsets
        return windowBounds.inset(by: UIEdgeInsets(top: insets.top, left: insets.leading, bottom: insets.bottom, right: insets.trailing))
    }

    private func bounds(for boundsMode: AnchoredPopupBoundsMode) -> CGRect {
        switch boundsMode {
        case .screen, .free: windowBounds
        case .safeArea: safeAreaBounds()
        }
    }
}
