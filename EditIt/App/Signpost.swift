import os

/// Launch and loading milestones, visible as Points of Interest in Instruments.
nonisolated enum Signpost {
    private static let signposter = OSSignposter(subsystem: "app.editit.EditIt", category: .pointsOfInterest)

    static func event(_ name: StaticString) {
        signposter.emitEvent(name)
    }
}
