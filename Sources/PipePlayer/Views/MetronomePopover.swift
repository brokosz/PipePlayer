import SwiftUI

/// The metronome's settings, opened from the chevron beside its button.
/// They're shared by every tab; the button itself is each tab's own.
struct MetronomePopover: View {
    @ObservedObject var settings: MetronomeSettings
    /// The meter at the playhead: how many beats there are to set.
    let meter: Meter

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 14) {
            row("Subdivision") {
                Picker("Subdivision", selection: $settings.pattern.subdivision) {
                    Text("Beat").tag(Subdivision.beat)
                    Text("Halves").tag(Subdivision.halves)
                    Text("Triplets").tag(Subdivision.triplets)
                    Text("Quarters").tag(Subdivision.quarters)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("Clicks between the beats: two, three or four to the beat")
            }
            row("Accents") {
                Picker("Accents", selection: $settings.pattern.accents) {
                    Text("First beat").tag(AccentMode.firstBeat)
                    Text("All equal").tag(AccentMode.allEqual)
                    Text("Strong-weak").tag(AccentMode.strongWeak)
                    Text("Custom").tag(AccentMode.custom)
                }
                .labelsHidden()
                .fixedSize()
            }
            row("Beats") {
                HStack(spacing: 6) {
                    ForEach(Array(settings.pattern.beatSounds(for: meter).enumerated()), id: \.offset) { index, sound in
                        Button {
                            settings.pattern.tapBeat(index + 1, in: meter)
                        } label: {
                            Image(systemName: Self.symbol(for: sound))
                                .font(.title2)
                                .foregroundStyle(sound == nil ? Color.secondary : Color.accentColor)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Beat \(index + 1), \(Self.name(for: sound))")
                        .help("Click to change this beat: normal, accent or off")
                    }
                }
            }
            row("Count-in") {
                Picker("Count-in", selection: $settings.countIn) {
                    Text("Off").tag(CountIn.off)
                    Text("1 bar").tag(CountIn.oneBar)
                    Text("2 bars").tag(CountIn.twoBars)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("Clicks before the tune or set starts, even with the metronome off")
            }
            row("Sound") {
                Picker("Sound", selection: $settings.voice) {
                    Text("Click").tag(ClickVoice.click)
                    Text("Beep").tag(ClickVoice.beep)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            row("Click volume") {
                Slider(value: $settings.volume, in: 0...1, step: 0.1) {
                    Text("Click volume")
                } minimumValueLabel: {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                } maximumValueLabel: {
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
                .labelsHidden()
                .accessibilityLabel("Click volume")
                .help("Only the metronome. The volume slider in the main window is only the tune.")
            }
        }
        .padding(16)
        .frame(width: 380)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
                .accessibilityHidden(true)
            content()
        }
    }

    private static func symbol(for sound: ClickSound?) -> String {
        switch sound {
        case .strong: return "circle.fill"
        case .medium: return "circle.lefthalf.filled"
        case .weak, .subdivision: return "circle"
        case nil: return "circle.dashed"
        }
    }

    private static func name(for sound: ClickSound?) -> String {
        switch sound {
        case .strong: return "accent"
        case .medium: return "medium"
        case .weak, .subdivision: return "normal"
        case nil: return "off"
        }
    }
}
