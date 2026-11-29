import SwiftUI
import Network
import UIKit

@main struct InAtemApp: App {
    var body: some Scene { WindowGroup { Panel().preferredColorScheme(.dark) } }
}

struct Cap: View {
    let title: String
    var colour: Color = Color(white: 0.88)
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 4).fill(.black)
                RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [.white.opacity(0.8), colour, .black.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing)).padding(2)
                RoundedRectangle(cornerRadius: 2).fill(colour).padding(5)
                Circle().fill(RadialGradient(colors: [colour.opacity(0.95), colour, .black.opacity(0.17)], center: .center, startRadius: 1, endRadius: 36)).padding(4)
                Circle().strokeBorder(.white.opacity(0.62), lineWidth: 1).padding(4)
                Text(title).font(.system(size: 12, weight: .bold)).foregroundStyle(.black)
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.65).padding(4)
            }
            .aspectRatio(1, contentMode: .fit).opacity(enabled ? 1 : 0.48)
        }.buttonStyle(.plain)
    }
}

struct Panel: View {
    @StateObject private var session = Session()
    @StateObject private var discovery = SwitcherDiscovery()
    @AppStorage("switcherHost") private var host = ""
    @AppStorage("keepAwake") private var awake = true
    @State private var full = false
    @State private var picker = false
    @State private var page = "Switcher"
    @State private var bank = 0
    @State private var draft = ""
    @State private var automaticEndpoint: NWEndpoint?
    @Environment(\.scenePhase) private var phase
    private var mixer: Mixer { session.mixer }
    private var me: Bank { mixer.banks[bank] ?? Bank() }
    private var index: UInt8 { UInt8(bank) }
    private let mainPages = ["Switcher", "Media", "Audio", "Camera"]
    private var additionalPages: [String] {
        var names: [String] = []
        if !mixer.aux.isEmpty { names.append("Outputs") }
        if !mixer.macros.isEmpty { names.append("Macros") }
        if !mixer.boxes.isEmpty { names.append("SuperSource") }
        if !mixer.windows.isEmpty { names.append("Multiview") }
        if mixer.streaming != nil { names.append("Streaming") }
        return names
    }
    private var selected: String { (mainPages + additionalPages).contains(page) ? page : "Switcher" }
    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 760 && geo.size.height >= 500
            let landscape = geo.size.width > geo.size.height
            let isPhone = UIDevice.current.userInterfaceIdiom == .phone
            let columns = isPhone ? (landscape ? 12 : 6) : (landscape ? 8 : 4)
            VStack(spacing: full && landscape ? 0 : 8) {
                if !(full && landscape) { header.opacity(full ? 0 : 1).allowsHitTesting(!full).accessibilityHidden(full) }
                if selected == "Switcher" {
                    bankTabs
                        .padding(.trailing, full && landscape ? 44 : 0)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if selected == "Switcher" {
                            switcher(wide: wide, columns: columns, stretchKeys: isPhone)
                        } else {
                            Functions(page: selected, session: session)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.trailing, full && landscape ? 44 : 0)
            }.padding(full && landscape ? 4 : 12)
        }
        .overlay(alignment: .topLeading) {
            if !full { pageMenu.padding(12) }
        }
        .overlay(alignment: .topTrailing) {
            Button { full.toggle() } label: {
                Image(systemName: full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 44, height: 44)
            }.padding(full ? 4 : 12).accessibilityLabel(full ? "Exit full screen" : "Full screen")
        }
        .buttonStyle(.plain).background(Color(white: 0.035).ignoresSafeArea())
        .sheet(isPresented: $picker) { connection }
        .onChange(of: awake, initial: true) { _, value in UIApplication.shared.isIdleTimerDisabled = value && phase == .active }
        .onChange(of: phase) { _, value in
            UIApplication.shared.isIdleTimerDisabled = awake && value == .active
            if value == .background { session.close() }
        }
        .onChange(of: session.ready) { _, ready in
            if ready { bank = mixer.banks.keys.min() ?? 0 }
        }
    }
    private var pageMenu: some View {
        Menu {
            pageItems(mainPages)
            if !additionalPages.isEmpty {
                Section("Switcher Tools") { pageItems(additionalPages) }
            }
        } label: {
            Image(systemName: "line.3.horizontal")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("ATEM pages")
        .accessibilityValue(selected)
    }

    private func pageItems(_ names: [String]) -> some View {
        ForEach(names, id: \.self) { name in
            Button { page = name } label: {
                if selected == name { Label(name, systemImage: "checkmark") }
                else { Text(name) }
            }
        }
    }

    private var bankTabs: some View {
        HStack(spacing: 4) {
            ForEach(0..<4) { number in
                let available = session.ready ? mixer.banks[number] != nil : number == 0
                Button { bank = number } label: {
                    Text("ME \(number + 1)")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(bank == number ? Color(white: 0.24) : Color(white: 0.11),
                                    in: RoundedRectangle(cornerRadius: 6))
                        .opacity(available ? 1 : 0.45)
                }
                .disabled(!available)
                .accessibilityAddTraits(bank == number ? .isSelected : [])
            }
        }
    }

    private func choose() { draft = host; picker = true }
    private var header: some View {
        VStack(spacing: 8) {
            VStack(spacing: 3) {
                (Text("In") + Text(".").foregroundColor(.yellow) + Text("Atem"))
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                Capsule().fill(LinearGradient(colors: [.yellow, .green], startPoint: .leading, endPoint: .trailing)).frame(width: 74, height: 2)
            }.frame(height: 44).padding(.horizontal, 44)
            HStack {
                Button(action: choose) {
                    HStack(spacing: 6) { Circle().fill(session.ready ? Color.green : Color.red).frame(width: 7, height: 7); Text(session.status).lineLimit(1) }.frame(minHeight: 34)
                }
                Spacer(minLength: 12)
                Button(action: choose) {
                    HStack(spacing: 5) { Text(mixer.name.isEmpty ? "ATEM" : mixer.name).lineLimit(1); Image(systemName: "chevron.down").font(.caption2) }.frame(minHeight: 34)
                }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
    private var connection: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Keep Screen Awake", isOn: $awake)
                    Button("Disconnect", role: .destructive) {
                        session.close()
                        automaticEndpoint = nil
                        picker = false
                    }
                    .disabled(!session.canDisconnect)
                    if !session.ready && session.status != "Disconnected" {
                        Text(session.status).foregroundStyle(.secondary)
                    }
                }

                Section("Automatic Connection") {
                    if discovery.switchers.isEmpty {
                        Text(discovery.status).foregroundStyle(.secondary)
                    }
                    ForEach(discovery.switchers) { device in
                        Button {
                            automaticEndpoint = device.endpoint
                            session.connect(to: device.endpoint)
                        } label: {
                            HStack {
                                Text(device.name)
                                Spacer()
                                if automaticEndpoint == device.endpoint && session.ready {
                                    Image(systemName: "checkmark").accessibilityHidden(true)
                                }
                            }
                        }
                        .disabled(automaticEndpoint == device.endpoint && session.canDisconnect)
                    }
                }

                Section("Manual Connection") {
                    if automaticEndpoint == nil && session.ready {
                        Label(mixer.name.isEmpty ? host : mixer.name, systemImage: "checkmark")
                            .foregroundStyle(Color.accentColor)
                    }
                    TextField("IP address or hostname", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { connect(to: draft) }
                    Button("Connect") { connect(to: draft) }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .listStyle(.insetGrouped)
            .onAppear { discovery.start() }
            .onDisappear { discovery.stop() }
            .navigationTitle("ATEM Switchers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { picker = false }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func connect(to address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        host = trimmed
        automaticEndpoint = nil
        session.connect(trimmed)
        picker = false
    }

    @ViewBuilder private func switcher(wide: Bool, columns: Int, stretchKeys: Bool) -> some View {
        bus("Program", program: true, columns: columns, stretchKeys: stretchKeys)
        bus("Preview", program: false, columns: columns, stretchKeys: stretchKeys)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) { transitions(vertical: wide); dsk }
            VStack(alignment: .leading) { transitions(vertical: false); dsk }
        }.disabled(!session.ready)
    }
    private func bus(_ title: String, program: Bool, columns: Int, stretchKeys: Bool) -> some View {
        let live = mixer.inputs.keys.filter { Int(mixer.inputs[$0]?.buses ?? 0) & (1 << bank) != 0 }.sorted()
        let ids = session.ready ? live : Array(1...8)
        let column = GridItem(.flexible(minimum: 0, maximum: stretchKeys ? .infinity : 64), spacing: 3)
        let layout = Array(repeating: column, count: columns)
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: layout, alignment: .leading, spacing: 3) {
                ForEach(ids, id: \.self) { id in
                    Cap(title: mixer.inputs[id]?.name ?? String(id), colour: (program ? me.program : me.preview) == id ? (program ? .red : .green) : Color(white: 0.88)) {
                        session.command(program ? "CPgI" : "CPvI", [index,0] + wordBytes(id))
                    }
                }
            }.disabled(!session.ready)
        }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 6))
    }
    private func key(_ title: String, lit: Color? = nil, _ action: @escaping () -> Void) -> some View {
        Cap(title: title, colour: lit ?? Color(white: 0.88), action: action).frame(width: 46, height: 46)
    }
    private func transitions(vertical: Bool) -> some View {
        HStack {
        VStack(alignment: .leading, spacing: 6) {
            Text("Next Transition").font(.caption)
            HStack(spacing: 3) {
                ForEach(0...me.keys, id: \.self) { k in
                    key(k == 0 ? "BKGD" : "KEY \(k)", lit: me.layers & (1 << k) == 0 ? nil : .yellow) {
                        let value = me.layers ^ (1 << k)
                        if value != 0 { session.command("CTTp", [2,index,0,UInt8(value)]) }
                    }
                }
            }
            Text("Transition Style").font(.caption)
            HStack(spacing: 3) {
                ForEach(0..<4) { k in
                    key(["MIX","DIP","WIPE","DVE"][k], lit: me.style == k ? .yellow : nil) { session.command("CTTp", [1,index,UInt8(k),0]) }
                }
            }
            HStack(spacing: 3) {
                key("CUT") { session.command("DCut", [index,0,0,0]) }
                key("AUTO") { session.command("DAut", [index,0,0,0]) }
                if me.style == 0 {
                    Menu("\(me.mixRate) frames") {
                        ForEach([5,10,12,15,20,25,30,50,60], id: \.self) { rate in
                            Button("\(rate) frames") { session.command("CTMx", [index,UInt8(rate),0,0]) }
                        }
                    }.font(.caption).padding(.leading, 6)
                }
            }
            if !vertical { Text("T-Bar").font(.caption); bar.frame(width: 195) }
        }
        if vertical {
            VStack {
                Text("T-Bar").font(.caption)
                bar.frame(width: 148).rotationEffect(.degrees(-90)).frame(width: 38, height: 148)
            }
        }
        }.padding(8).background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 6))
    }
    private var bar: some View {
        Slider(value: Binding(get: { Double(me.position) }, set: { pos in
            session.command("CTPs", [index,0] + wordBytes(Int(pos)))
        }), in: 0...10000).accessibilityLabel("Transition position")
    }
    private var dsk: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(mixer.dsks.keys.sorted(), id: \.self) { id in
                if let item = mixer.dsks[id] {
                    Text("DSK \(id + 1)").font(.caption)
                    HStack(spacing: 3) {
                        key("TIE", lit: item.tie ? .yellow : nil) { session.command("CDsT", [UInt8(id),item.tie ? 0 : 1,0,0]) }
                        key("ON AIR", lit: item.air ? .red : nil) { session.command("CDsL", [UInt8(id),item.air ? 0 : 1,0,0]) }
                    }
                }
            }
        }.padding(8)
    }
}
