import SwiftUI
import PipePlayerCore

/// HIG: a slider shows its range with icons, like Music's. Snaps to 10%
/// marks. SwiftUI makes the icons buttons for VoiceOver, so they need names.
struct LevelSlider: View {
    let title: String
    @Binding var value: Double

    init(_ title: String, value: Binding<Double>) {
        self.title = title
        _value = value
    }

    var body: some View {
        Slider(value: $value, in: 0...1, step: 0.1) {
            Text(title)
        } minimumValueLabel: {
            Image(systemName: "speaker.fill").foregroundStyle(.secondary).accessibilityLabel("Lower \(title)")
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary).accessibilityLabel("Raise \(title)")
        }
        .accessibilityValue("\(Int((value * 100).rounded()))%")
    }
}
