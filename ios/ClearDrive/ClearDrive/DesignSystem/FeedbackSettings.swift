//
//  FeedbackSettings.swift
//  ClearDrive
//
//  Two toggles for a Settings form. Switching one on lets you feel or hear it.
//

import SwiftUI

struct FeedbackSettings: View {
    @AppStorage(Feedback.hapticsKey) private var haptics = true
    @AppStorage(Feedback.soundsKey) private var sounds = true

    var body: some View {
        Group {
            ToggleRow(title: "Haptics", detail: "A touch you feel with the needle and the buttons", isOn: $haptics)
                .onChange(of: haptics) { _, on in if on { Feedback.center.previewHaptics() } }
            ToggleRow(title: "Sounds", detail: "Quiet, and silent with the ring switch", isOn: $sounds)
                .onChange(of: sounds) { _, on in if on { Feedback.center.previewSounds() } }
        }
    }
}

#Preview {
    VStack(spacing: 20) { FeedbackSettings() }
        .padding(20)
        .frame(maxHeight: .infinity)
        .background(Palette.page)
}
