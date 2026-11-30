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
                AudioMixerPage(session: session)
            case "Media":
                MediaPoolPage(session: session)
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
                SuperSourceSettings(session: session)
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
}
