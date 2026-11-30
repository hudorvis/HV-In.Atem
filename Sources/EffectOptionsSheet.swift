import SwiftUI

enum EffectOptions: Identifiable {
    case key(bank: Int, key: Int)
    case transition(bank: Int, style: TransitionStyle)

    var id: String {
        switch self {
        case let .key(bank, key): "key-\(bank)-\(key)"
        case let .transition(bank, style): "transition-\(bank)-\(style.rawValue)"
        }
    }

    var title: String {
        switch self {
        case let .key(_, key): "Upstream Key \(key + 1)"
        case let .transition(_, style): "\(style.title) Transition"
        }
    }
}

struct EffectOptionsSheet: View {
    let options: EffectOptions
    @ObservedObject var session: Session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !session.ready {
                    Text("Connect to an ATEM to edit settings.").foregroundStyle(.secondary)
                } else {
                    switch options {
                    case let .key(bank, key):
                        let id = bank * 4 + key
                        if let data = session.mixer.effectReports["KeBP"]?[id] {
                            KeyEditor(bank: bank, key: key, base: data, session: session)
                        } else { unavailable }
                    case let .transition(bank, style):
                        if let data = session.mixer.effectReports[style.ratePacket]?[bank] {
                            TransitionEditor(bank: bank, style: style, data: data, session: session)
                        } else { unavailable }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(options.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    private var unavailable: some View {
        Text("Settings are unavailable on this switcher.").foregroundStyle(.secondary)
    }
}

private struct KeyEditor: View {
    let bank: Int
    let key: Int
    let base: Bytes
    @ObservedObject var session: Session
    private var ids: Bytes { [UInt8(bank), UInt8(key)] }
    private var reportID: Int { bank * 4 + key }

    var body: some View {
        Section("Sources") {
            Picker("Key Type", selection: Binding(get: { Int(base[2]) }, set: {
                session.command("CKTp", [1] + ids + [UInt8($0), 0, 0, 0, 0])
            })) {
                ForEach(Array(["Luma", "Chroma", "Pattern", "DVE"].enumerated()), id: \.offset) { value in
                    Text(value.element).tag(value.offset)
                }
            }
            FillSourcePicker(title: "Fill Source", inputs: session.mixer.inputs, selection: Binding(
                get: { base.word(6) }, set: { session.command("CKeF", ids + wordBytes($0)) }))
            if base[2] == 0 {
                FillSourcePicker(title: "Key Source", inputs: session.mixer.inputs, selection: Binding(
                    get: { base.word(8) }, set: { session.command("CKeC", ids + wordBytes($0)) }))
            }
        }
        if let live = session.mixer.banks[bank]?.keyOnAir[key] {
            Section {
                Toggle("On Air", isOn: Binding(get: { live }, set: {
                    session.command("CKOn", ids + [$0 ? 1 : 0, 0])
                }))
            }
        }
        switch base[2] {
        case 0:
            if let b = session.mixer.effectReports["KeLm"]?[reportID] {
                KeyParameterEditor(title: "Luma", layout: .luma, ids: ids, report: b, session: session)
            }
        case 1:
            if let b = session.mixer.effectReports["KACk"]?[reportID] {
                KeyParameterEditor(title: "Advanced Chroma", layout: .advanced, ids: ids, report: b, session: session)
            } else if let b = session.mixer.effectReports["KeCk"]?[reportID] {
                KeyParameterEditor(title: "Chroma", layout: .chroma, ids: ids, report: b, session: session)
            }
        case 2:
            if let b = session.mixer.effectReports["KePt"]?[reportID] {
                KeyParameterEditor(title: "Pattern", layout: .pattern, ids: ids, report: b, session: session)
            }
        case 3:
            if let b = session.mixer.effectReports["KeDV"]?[reportID] {
                KeyParameterEditor(title: "DVE Position", layout: .dve, ids: ids, report: b, session: session)
            }
        default: EmptyView()
        }
    }
}

private struct FillSourcePicker: View {
    let title: String
    let inputs: [Int: Input]
    @Binding var selection: Int
    var body: some View {
        Picker(title, selection: $selection) {
            let options = inputs.keys.sorted()
            if !options.contains(selection) { Text("Source \(selection)").tag(selection) }
            ForEach(options, id: \.self) { id in Text(inputs[id]?.name ?? "Source \(id)").tag(id) }
        }
    }
}

private struct KeyParameterEditor: View {
    enum Layout { case luma, chroma, advanced, pattern, dve }
    let title: String
    let layout: Layout
    let ids: Bytes
    let report: Bytes
    @ObservedObject var session: Session
    @State private var draft: Bytes?

    var body: some View {
        Section(title) {
            switch layout {
            case .luma:
                Toggle("Pre-multiplied", isOn: flag(2))
                slider("Clip", 4, 0...1000, divisor: 10)
                slider("Gain", 6, 0...1000, divisor: 10)
                Toggle("Invert", isOn: flag(8))
            case .chroma:
                slider("Hue", 2, 0...3599, divisor: 10)
                slider("Gain", 4, 0...1000, divisor: 10)
                slider("Y Suppression", 6, 0...1000, divisor: 10)
                slider("Lift", 8, 0...1000, divisor: 10)
                Toggle("Narrow", isOn: flag(10))
            case .advanced:
                slider("Foreground", 2, 0...1000, divisor: 10)
                slider("Background", 4, 0...1000, divisor: 10)
                slider("Edge", 6, 0...1000, divisor: 10)
                slider("Spill Suppression", 8, 0...1000, divisor: 10)
                slider("Flare Suppression", 10, 0...1000, divisor: 10)
            case .pattern:
                Picker("Pattern", selection: byte(2)) {
                    let names = ["Horizontal", "Vertical", "Horizontal Barn Door", "Vertical Barn Door",
                                 "Four Corners", "Rectangle", "Diamond", "Circle", "Top Left Box",
                                 "Top Right Box", "Bottom Right Box", "Bottom Left Box", "Top Centre Box",
                                 "Right Centre Box", "Bottom Centre Box", "Left Centre Box",
                                 "Top Left Diagonal", "Top Right Diagonal"]
                    ForEach(Array(names.enumerated()), id: \.offset) { value in Text(value.element).tag(value.offset) }
                }
                slider("Size", 4, 0...10000, divisor: 100)
                slider("Symmetry", 6, 0...10000, divisor: 100)
                slider("Softness", 8, 0...10000, divisor: 100)
                slider("X Position", 10, 0...10000, divisor: 100)
                slider("Y Position", 12, 0...10000, divisor: 100)
                Toggle("Invert Pattern", isOn: flag(14))
            case .dve:
                NumberSlider(title: "Size X", value: long(4), range: 0...2000, divisor: 10, suffix: "%")
                NumberSlider(title: "Size Y", value: long(8), range: 0...2000, divisor: 10, suffix: "%")
                NumberSlider(title: "Position X", value: long(12), range: -48000...48000, divisor: 1000)
                NumberSlider(title: "Position Y", value: long(16), range: -27000...27000, divisor: 1000)
                Toggle("Border", isOn: flag(24))
                Toggle("Shadow", isOn: flag(25))
            }
            Button("Apply") { if let draft { apply(draft) } }
                .disabled(draft == nil)
        }
    }

    private func apply(_ b: Bytes) {
        switch layout {
        case .luma:
            session.command("CKLm", [15] + ids + [b[2]] + Array(b[4..<9]) + [0, 0, 0])
        case .chroma:
            session.command("CKCk", [31] + ids + [0] + Array(b[2..<11]) + [0, 0, 0])
        case .advanced:
            session.command("CACK", [0, 31] + ids + Array(b[2..<12]) + Bytes(repeating: 0, count: 14))
        case .pattern:
            session.command("CKPt", [127] + ids + [b[2]] + Array(b[4..<15]) + [0])
        case .dve:
            var payload = Bytes(repeating: 0, count: 64)
            payload.replaceSubrange(0..<6, with: [0, 0, 0, 0x6f] + ids)
            payload.replaceSubrange(8..<24, with: b[4..<20])
            payload.replaceSubrange(28..<30, with: b[24..<26])
            session.command("CKDV", payload)
        }
        draft = nil
    }

    private func slider(_ name: String, _ offset: Int, _ range: ClosedRange<Int>, divisor: Double) -> some View {
        NumberSlider(title: name, value: Binding(get: { (draft ?? report).word(offset) },
            set: { update(offset, wordBytes($0)) }), range: range, divisor: divisor)
    }

    private func byte(_ offset: Int) -> Binding<Int> {
        Binding(get: { Int((draft ?? report)[offset]) }, set: { update(offset, [UInt8($0)]) })
    }

    private func long(_ offset: Int) -> Binding<Int> {
        Binding(get: { signedLong(draft ?? report, offset) }, set: { update(offset, longBytes($0)) })
    }

    private func flag(_ offset: Int) -> Binding<Bool> {
        Binding(get: { (draft ?? report)[offset] != 0 }, set: { update(offset, [$0 ? 1 : 0]) })
    }

    private func update(_ offset: Int, _ bytes: Bytes) {
        var state = draft ?? report
        state.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        draft = state
    }
}

private struct TransitionEditor: View {
    let bank: Int
    let style: TransitionStyle
    let data: Bytes
    @ObservedObject var session: Session
    @State private var draft: Bytes?

    var body: some View {
        if style == .dve {
            Section("General") {
                Picker("Effect", selection: byte(3)) {
                    let directions = ["Top Left", "Top", "Top Right", "Left", "Right", "Bottom Left", "Bottom", "Bottom Right"]
                    let spins = ["Top Left", "Top Right", "Bottom Left", "Bottom Right"]
                    ForEach(0..<35) { value in
                        let title = value < 8 ? "Swoosh \(directions[value])"
                            : value < 12 ? "Clockwise Spin \(spins[value - 8])"
                            : value < 16 ? "Counterclockwise Spin \(spins[value - 12])"
                            : value < 24 ? "Squeeze \(directions[value - 16])"
                            : value < 32 ? "Push \(directions[value - 24])"
                            : ["Graphic Clockwise Spin", "Graphic Counterclockwise Spin", "Graphic Logo Wipe"][value - 32]
                        Text(title).tag(value)
                    }
                }
                NumberSlider(title: "Rate", value: byte(1), range: 1...250, suffix: " frames")
            }
            Section("Direction") {
                Toggle("Reverse", isOn: flag(15))
                Toggle("Flip Flop", isOn: flag(16))
            }
            Section("Graphic Key") {
                FillSourcePicker(title: "Fill Source", inputs: session.mixer.inputs, selection: word(4))
                FillSourcePicker(title: "Key Source", inputs: session.mixer.inputs, selection: word(6))
                Toggle("Enable Key", isOn: flag(8))
                Toggle("Pre-multiplied", isOn: flag(9))
                NumberSlider(title: "Clip", value: word(10), range: 0...1000, divisor: 10)
                NumberSlider(title: "Gain", value: word(12), range: 0...1000, divisor: 10)
                Toggle("Invert Key", isOn: flag(14))
            }
        } else {
            Section("Timing") {
                Picker("Media Player", selection: byte(1)) {
                    let players = session.mixer.players.keys.sorted().map { $0 + 1 }
                    ForEach(Set(players + [Int((draft ?? data)[1])]).sorted(), id: \.self) { player in
                        Text(player == 0 ? "None" : "Media Player \(player)").tag(player)
                    }
                }
                NumberSlider(title: "Pre-roll", value: word(10), range: 0...250, suffix: " frames")
                NumberSlider(title: "Clip Duration", value: word(12), range: 1...1000, suffix: " frames")
                NumberSlider(title: "Trigger Point", value: word(14), range: 0...1000, suffix: " frames")
                NumberSlider(title: "Mix Rate", value: word(16), range: 1...250, suffix: " frames")
            }
            Section("Key") {
                Toggle("Pre-multiplied", isOn: flag(2))
                NumberSlider(title: "Clip", value: word(4), range: 0...1000, divisor: 10)
                NumberSlider(title: "Gain", value: word(6), range: 0...1000, divisor: 10)
                Toggle("Invert", isOn: flag(8))
            }
        }
        Section {
            if !validTiming { Text("Trigger point plus mix rate must fit within the clip.").foregroundStyle(.secondary) }
            Button("Apply") { if let draft { apply(draft) } }.disabled(draft == nil || !validTiming)
        }
    }

    private var validTiming: Bool {
        let b = draft ?? data
        return style == .dve || b.word(14) + b.word(16) <= b.word(12)
    }

    private func apply(_ b: Bytes) {
        if style == .dve {
            session.command("CTDv", [0x0f, 0xfd, UInt8(bank)] + Array(b[1..<17]) + [0])
        } else {
            session.command("CTSt", [1, 255, UInt8(bank)] + Array(b[1..<18]))
        }
        draft = nil
    }

    private func byte(_ offset: Int) -> Binding<Int> {
        Binding(get: { Int((draft ?? data)[offset]) }, set: { update(offset, [UInt8($0)]) })
    }

    private func word(_ offset: Int) -> Binding<Int> {
        Binding(get: { (draft ?? data).word(offset) }, set: { update(offset, wordBytes($0)) })
    }

    private func flag(_ offset: Int) -> Binding<Bool> {
        Binding(get: { (draft ?? data)[offset] != 0 }, set: { update(offset, [$0 ? 1 : 0]) })
    }

    private func update(_ offset: Int, _ bytes: Bytes) {
        var state = draft ?? data
        state.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
        draft = state
    }
}
