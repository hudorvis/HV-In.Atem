import SwiftUI

struct AudioMixerPage: View {
    @ObservedObject var session: Session
    @State private var details: String?
    private var channels: [AudioChannel] {
        session.mixer.channels.values.sorted {
            if $0.input != $1.input { return $0.input < $1.input }
            return $0.id < $1.id
        }
    }

    var body: some View {
        VStack(spacing: 9) {
            if let master = session.mixer.audioMaster {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Master").font(.subheadline.weight(.semibold))
                    StereoMeter(level: session.mixer.masterLevel, demoSignal: session.demoMode)
                    GainSlider(title: "Master Gain", gain: master.gain, apply: setMaster)
                }.audioCard()
            }
            if channels.isEmpty {
                Text("No audio channels available.").foregroundStyle(.secondary)
            }
            ForEach(channels, id: \.id) { channel in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(channelName(channel)).font(.subheadline.weight(.semibold))
                        Spacer()
                        mixButtons(channel)
                        Button { details = channel.id } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 30, height: 30)
                        }
                        .accessibilityLabel("\(channelName(channel)) audio settings")
                    }
                    StereoMeter(level: session.mixer.audioLevels[channel.id],
                                demoSignal: session.demoMode && channel.mode != 0)
                    GainSlider(title: "Fader Gain", gain: channel.gainDB) { setFader(channel, db: $0) }
                }.audioCard()
            }
        }
        .onChange(of: session.ready, initial: true) { _, ready in
            if ready { requestMeters(true) }
        }
        .onDisappear { requestMeters(false) }
        .sheet(isPresented: Binding(get: { details != nil }, set: { if !$0 { details = nil } })) {
            NavigationStack {
                List {
                    if let channel = channels.first(where: { $0.id == details }) {
                        Section {
                            StereoMeter(level: session.mixer.audioLevels[channel.id],
                                        demoSignal: session.demoMode && channel.mode != 0)
                            HStack { Text("Mix Option"); Spacer(); mixButtons(channel) }
                        }
                        Section("Fader") {
                            GainSlider(title: "Fader Gain", gain: channel.gainDB) { setFader(channel, db: $0) }
                            GainSlider(title: "Pan", gain: Double(channel.balance) / (channel.fairlight ? 100 : 200),
                                       range: channel.fairlight ? -100...100 : -50...50, unit: "") { pan in
                                let value = Int(pan * (channel.fairlight ? 100 : 200))
                                setChannel(channel, mask: channel.fairlight ? 64 : 4,
                                           offset: channel.fairlight ? 36 : 8, bytes: wordBytes(value))
                            }
                        }
                        if channel.fairlight {
                            Section("Input") {
                                GainSlider(title: "Input Gain", gain: Double(channel.inputGain) / 100) {
                                    setChannel(channel, mask: 2, offset: 20, bytes: longBytes(Int($0 * 100)))
                                }
                                Toggle("Equalizer Enabled", isOn: Binding(get: { channel.equalizer }, set: {
                                    setChannel(channel, mask: 8, offset: 26, bytes: [$0 ? 1 : 0])
                                }))
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .navigationTitle(channels.first(where: { $0.id == details }).map { channelName($0) } ?? "Audio")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { details = nil } } }
            }
        }
    }

    private func requestMeters(_ enabled: Bool) {
        guard session.ready, !session.demoMode else { return }
        if let master = session.mixer.audioMaster {
            session.command(master.fairlight ? "SFLN" : "SALN", [enabled ? 1 : 0, 0, 0, 0])
        }
    }

    private func channelName(_ channel: AudioChannel) -> String {
        let name = session.mixer.inputs[channel.input]?.name ?? "Input \(channel.input)"
        let siblings = channels.filter { $0.input == channel.input }
        if siblings.count <= 1 { return name }
        return "\(name) \((siblings.firstIndex(where: { $0.id == channel.id }) ?? 0) + 1)"
    }

    private func mixButtons(_ channel: AudioChannel) -> some View {
        HStack(spacing: 6) {
            ForEach([2, 1, 0], id: \.self) { option in
                let mode = channel.fairlight ? 1 << option : option
                if !channel.fairlight || channel.supported & mode != 0 {
                    Button(["Off","On","AFV"][option]) {
                        setChannel(channel, mask: channel.fairlight ? 256 : 1,
                                   offset: channel.fairlight ? 44 : 4, bytes: [UInt8(mode)])
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(channel.mode == mode ? Color.yellow : Color.secondary)
                    .frame(minWidth: 25, minHeight: 30)
                    .accessibilityAddTraits(channel.mode == mode ? .isSelected : [])
                }
            }
        }
    }

    private func setMaster(_ db: Double) {
        guard let master = session.mixer.audioMaster else { return }
        if master.fairlight {
            session.command("CFMP", [8] + Bytes(repeating: 0, count: 11) + longBytes(Int(db * 100)) + [0, 0, 0, 0])
        } else {
            session.command("CAMM", [1, 0] + classicGain(db) + [0, 0, 0, 0])
        }
    }

    private func setFader(_ channel: AudioChannel, db: Double) {
        if channel.fairlight {
            setChannel(channel, mask: 128, offset: 40, bytes: longBytes(Int(db * 100)))
        } else {
            setChannel(channel, mask: 2, offset: 6, bytes: classicGain(db))
        }
    }

    private func classicGain(_ db: Double) -> Bytes {
        wordBytes(db <= -60 ? 0 : min(65535, Int(pow(10, db / 20) * 32768)))
    }

    private func setChannel(_ channel: AudioChannel, mask: Int, offset: Int, bytes: Bytes) {
        var payload = Bytes(repeating: 0, count: channel.fairlight ? 48 : 12)
        if channel.fairlight {
            payload.replaceSubrange(0..<2, with: wordBytes(mask))
            payload.replaceSubrange(8..<16, with: channel.source)
        } else {
            payload[0] = UInt8(mask)
        }
        payload.replaceSubrange(2..<4, with: wordBytes(channel.input))
        payload.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        session.command(channel.fairlight ? "CFSP" : "CAMI", payload)
    }
}

private extension View {
    func audioCard() -> some View {
        padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct GainSlider: View {
    let title: String
    let gain: Double
    var range: ClosedRange<Double> = -60...6
    var unit = " dB"
    let apply: (Double) -> Void
    @State private var editing: Double?
    @State private var dragging = false

    private var value: Double { editing ?? min(range.upperBound, max(range.lowerBound, gain)) }

    var body: some View {
        VStack(spacing: 3) {
            LabeledContent(title, value: String(format: "%.1f", value) + unit)
                .font(.caption).monospacedDigit()
            Slider(value: Binding(get: { value }, set: { newValue in
                if dragging { editing = newValue }
                else { apply(newValue) }
            }), in: range, step: 0.5) {
                Text(title)
            } onEditingChanged: { active in
                dragging = active
                if !active, let editing {
                    apply(editing)
                    self.editing = nil
                }
            }
            .tint(.yellow)
        }
    }
}

private struct StereoMeter: View {
    let level: StereoLevel?
    let demoSignal: Bool

    var body: some View {
        if demoSignal {
            TimelineView(.periodic(from: .now, by: 0.15)) { context in
                let time = context.date.timeIntervalSinceReferenceDate
                lanes(left: -18 + 4 * sin(time * 3), right: -20 + 3 * cos(time * 3))
            }
        } else {
            lanes(left: level?.left ?? -60, right: level?.right ?? -60)
        }
    }

    private func lanes(left: Double, right: Double) -> some View {
        VStack(spacing: 3) {
            meter(left)
            meter(right)
            HStack {
                Text("−60"); Spacer(); Text("−40"); Spacer(); Text("−20"); Spacer(); Text("0 dB")
            }.font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary)
        }
        .accessibilityLabel("Stereo level")
        .accessibilityValue(level.map { "\(Int($0.left)) left, \(Int($0.right)) right dB" } ?? "No level reading")
    }

    private func meter(_ db: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<36) { i in
                let threshold = -60.0 + 60.0 * Double(i + 1) / 36
                let tone: Color = threshold >= -3 ? .red : threshold >= -18 ? .yellow : .green
                RoundedRectangle(cornerRadius: 1)
                    .fill(tone.opacity(db >= threshold ? 1 : 0.13))
                    .frame(height: 8)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(2)
        .background(.black, in: RoundedRectangle(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}
