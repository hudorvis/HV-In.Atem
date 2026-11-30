import SwiftUI

struct MediaPoolPage: View {
    @ObservedObject var session: Session
    @State private var search = ""
    @State private var showUpload = false

    private var stillIDs: [Int] {
        session.mixer.stills.keys.sorted().filter { id in
            (0...255).contains(id) && (search.isEmpty
                || stillName(id).localizedCaseInsensitiveContains(search)
                || String(id + 1) == search)
        }
    }

    var body: some View {
        VStack(spacing: 7) {
        HStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Media", text: $search).autocorrectionDisabled()
            }
            .padding(9)
            .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 7))
            Button { showUpload = true } label: {
                Image(systemName: "plus").frame(width: 38, height: 38)
                    .background(Color.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 7))
            }
            .foregroundStyle(.yellow)
            .accessibilityLabel("Upload photo")
            .disabled(session.demoMode || session.mixer.stillCount == 0)
        }
        if stillIDs.isEmpty {
            Text(search.isEmpty ? "No loaded stills." : "No matching stills.")
                .foregroundStyle(.secondary)
        }
        ForEach(stillIDs, id: \.self) { id in
            Menu {
                ForEach(session.mixer.players.keys.sorted(), id: \.self) { player in
                    Button {
                        session.command("MPSS", [3, UInt8(player), 1, UInt8(id), 0, 0, 0, 0])
                    } label: {
                        if session.mixer.players[player] == id {
                            Label("Media Player \(player + 1)", systemImage: "checkmark")
                        } else {
                            Text("Media Player \(player + 1)")
                        }
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Text(String(id + 1)).font(.system(.caption, design: .monospaced).weight(.semibold))
                        .frame(width: 26, height: 26)
                        .background(Color.yellow.opacity(0.14), in: Circle())
                        .foregroundStyle(.yellow)
                    Text(stillName(id)).foregroundStyle(Color.primary).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .padding(8)
                .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 7))
            }
            .disabled(session.mixer.players.isEmpty)
        }
        }
        .sheet(isPresented: $showUpload) {
            NavigationStack {
                List { StillUploadControls(session: session).disabled(!session.ready) }
                    .listStyle(.insetGrouped)
                    .navigationTitle("Upload Still")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showUpload = false } } }
            }
        }
    }

    private func stillName(_ id: Int) -> String {
        let name = session.mixer.stills[id] ?? ""
        return name.isEmpty ? "Still \(id + 1)" : name
    }
}
