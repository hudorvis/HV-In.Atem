import SwiftUI

struct Functions: View {
    let page: String
    @ObservedObject var session: Session
    @State private var confirmStream = false
    private var m: Mixer { session.mixer }
    private func name(_ id: Int) -> String { m.inputs[id]?.name ?? "Input \(id)" }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(page).font(.headline)
            switch page {
            case "Outputs":
                ForEach(m.aux.keys.sorted(), id: \.self) { id in
                    route("AUX \(id + 1)", current: m.aux[id] ?? 0, mask: 1) {
                        session.command("CAuS", [1,UInt8(id)] + wordBytes($0))
                    }
                }
            case "Multiview":
                ForEach(m.windows.keys.sorted(), id: \.self) { id in
                    route("MV \(id / 256 + 1) · Window \(id % 256 + 1)", current: m.windows[id] ?? 0, mask: 2) {
                        session.command("CMvI", wordBytes(id) + wordBytes($0))
                    }
                }
            case "Macros":
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))]) {
                    ForEach(m.macros.keys.sorted(), id: \.self) { id in
                        Button((m.macros[id] ?? "").isEmpty ? "Macro \(id + 1)" : m.macros[id]!) {
                            session.command("MAct", wordBytes(id) + [0,0])
                        }.frame(maxWidth: .infinity, minHeight: 48).background(Color.purple.opacity(0.55), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
            case "Audio":
                if m.channels.isEmpty { Text("No audio channels available.").foregroundStyle(.secondary) }
                ForEach(m.channels.values.sorted { $0.id < $1.id }, id: \.id) { c in
                    VStack(alignment: .leading) {
                        Text(name(c.input) + (c.fairlight ? " · \(Int64(bitPattern: c.source.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }))" : ""))
                        LevelFader(channel: c, session: session)
                        HStack {
                            ForEach(0..<3) { i in
                                let value = c.fairlight ? 1 << i : i
                                if !c.fairlight || c.supported & value != 0 {
                                    Cap(title: ["OFF","ON","AFV"][i], colour: c.mode == value ? .yellow : Color(white: 0.88)) {
                                        changeAudio(c, value: value)
                                    }.frame(width: 48)
                                }
                            }
                        }
                    }.padding(8)
                }
            case "Media":
                if m.players.isEmpty { Text("No media players available.").foregroundStyle(.secondary) }
                ForEach(m.players.keys.sorted(), id: \.self) { player in
                    Text("Media Player \(player + 1)").font(.caption)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 52, maximum: 72))]) {
                        ForEach(0..<m.stillCount, id: \.self) { slot in
                            Cap(title: "Still \(slot + 1)", colour: m.players[player] == slot ? .yellow : Color(white: 0.88)) {
                                session.command("MPSS", [3,UInt8(player),1,UInt8(slot),0,0,0,0])
                            }
                        }
                    }
                }
            case "Camera":
                let inputs = m.inputs.keys.sorted().filter { (1..<255).contains($0) && m.inputs[$0]?.isExternal == true }
                if inputs.isEmpty {
                    Text("No camera inputs available.").foregroundStyle(.secondary)
                } else {
                    Text("Autofocus requires a compatible camera and lens.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(inputs, id: \.self) { id in
                        HStack {
                            Text(name(id))
                            Spacer()
                            Button("Autofocus") {
                                // Lens category 0, instantaneous autofocus parameter 1, no parameters.
                                let payload: Bytes = [UInt8(id), 0, 1] + Bytes(repeating: 0, count: 13)
                                session.command("CCmd", payload)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Autofocus \(name(id))")
                        }
                    }
                }
            case "SuperSource":
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100))]) {
                    ForEach(m.boxes.keys.sorted(), id: \.self) { id in
                        let on = m.boxes[id] == true
                        Button("SS \(id / 256 + 1) · Box \(id % 256 + 1)\non air: \(on ? "On" : "Off")") {
                            var b = Bytes(repeating: 0, count: 24)
                            b[1] = 1
                            if m.modern { b[2] = UInt8(id / 256) }
                            b[m.modern ? 3 : 2] = UInt8(id % 256)
                            b[m.modern ? 4 : 3] = on ? 0 : 1
                            session.command("CSBP", b)
                        }.frame(maxWidth: .infinity, minHeight: 64).background(on ? Color.green.opacity(0.5) : Color(white: 0.14))
                    }
                }
            case "Streaming":
                if let state = m.streaming {
                    let running = state & 4 != 0
                    Text(state & 32 != 0 ? "Stopping" : running ? "ON AIR" : state & 2 != 0 ? "Connecting" : "Idle").font(.title)
                    Button(running ? "Stop streaming" : "Start streaming") { confirmStream = true }.buttonStyle(.borderedProminent)
                        .disabled(state & 34 != 0)
                        .confirmationDialog(running ? "Stop streaming?" : "Start streaming?", isPresented: $confirmStream) {
                            Button(running ? "Stop" : "Start") { session.command("StrR", [running ? 0 : 1,0,0,0]) }
                        }
                }
            default: EmptyView()
            }
        }.disabled(!session.ready)
    }
    private func route(_ title: String, current: Int, mask: UInt8, action: @escaping (Int) -> Void) -> some View {
        Menu {
            ForEach(m.inputs.keys.sorted().filter { (m.inputs[$0]?.routes ?? 0) & mask != 0 }, id: \.self) { id in Button(name(id)) { action(id) } }
        } label: {
            HStack { Text(title); Spacer(); Text(name(current)); Image(systemName: "chevron.down") }.padding(12).background(Color(white: 0.13), in: RoundedRectangle(cornerRadius: 6))
        }
    }
    private func changeAudio(_ c: AudioChannel, value: Int) {
        var b = Bytes(repeating: 0, count: c.fairlight ? 48 : 12)
        b.replaceSubrange(2..<4, with: wordBytes(c.input))
        b[0] = 1
        if c.fairlight {
            b.replaceSubrange(8..<16, with: c.source)
            b[44] = UInt8(value)
        } else { b[4] = UInt8(value) }
        session.command(c.fairlight ? "CFSP" : "CAMI", b)
    }
}

private struct LevelFader: View {
    let channel: AudioChannel
    let session: Session
    @State private var editing: Double?
    private var value: Double { editing ?? min(6, max(-60, channel.gainDB)) }
    var body: some View {
        HStack {
            Slider(value: Binding(get: { value }, set: { editing = $0 }), in: -60...6, step: 0.5) { Text("Channel level") } onEditingChanged: { dragging in
                if !dragging, let gain = editing {
                    var b = Bytes(repeating: 0, count: channel.fairlight ? 48 : 12)
                    b.replaceSubrange(2..<4, with: wordBytes(channel.input))
                    if channel.fairlight {
                        b[1] = 128
                        b.replaceSubrange(8..<16, with: channel.source)
                        let scaled = Int(gain * 100)
                        b.replaceSubrange(40..<44, with: wordBytes(scaled >> 16) + wordBytes(scaled))
                    } else {
                        b[0] = 2
                        let raw = gain <= -60 ? 0 : min(65535, Int(pow(10, gain / 20) * 32768))
                        b.replaceSubrange(6..<8, with: wordBytes(raw))
                    }
                    session.command(channel.fairlight ? "CFSP" : "CAMI", b)
                    editing = nil
                }
            }
            Text(String(format: "%.1f dB", value)).monospacedDigit().font(.caption)
        }
    }
}
