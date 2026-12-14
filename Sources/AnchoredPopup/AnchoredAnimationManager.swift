//
//  AnchoredAnimationManager.swift
//
//  Created by Alisa Mylnikova on 23.10.2024.
//

import SwiftUI
import Combine

/// this manager stores states for all the paired growing/shrinking animations
@MainActor
class AnchoredAnimationManager: ObservableObject {
    static let shared = AnchoredAnimationManager()

    enum GrowingViewState {
        case hidden, growing, displayed, shrinking
    }

    struct AnimationItem: Equatable {
        var id: String
        var buttonFrame: CGRect
        var state: GrowingViewState
    }

    private var items: [String: AnimationItem] = [:]

    private var statePublishers: [String: CurrentValueSubject<AnimationItem?, Never>] = [:]
    private var framePublishers: [String: CurrentValueSubject<AnimationItem?, Never>] = [:]

    static subscript(id: String) -> AnimationItem? {
        shared.items[id]
    }

    func changeStateForAnimation(for id: String, state: GrowingViewState) {
        guard var item = items[id], item.state != state else { return }

        item.state = state
        items[id] = item
        statePublishers[id]?.send(item)
    }

    func updateFrame(for id: String, frame: CGRect) {
        guard var item = items[id] else {
            let item = AnimationItem(id: id, buttonFrame: frame, state: .hidden)
            items[id] = item
            statePublishers[id]?.send(item)
            framePublishers[id]?.send(item)
            return
        }

        guard item.buttonFrame != frame else { return }

        item.buttonFrame = frame
        items[id] = item
        framePublishers[id]?.send(item)
    }

    func statePublisher(for id: String) -> CurrentValueSubject<AnimationItem?, Never> {
        if let publisher = statePublishers[id] {
            return publisher
        }

        let subject = CurrentValueSubject<AnimationItem?, Never>(items[id])
        statePublishers[id] = subject
        return subject
    }

    func framePublisher(for id: String) -> CurrentValueSubject<AnimationItem?, Never> {
        if let publisher = framePublishers[id] {
            return publisher
        }

        let subject = CurrentValueSubject<AnimationItem?, Never>(items[id])
        framePublishers[id] = subject
        return subject
    }

}
