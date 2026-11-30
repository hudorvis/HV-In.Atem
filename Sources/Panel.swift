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
    @State private var showRateEditor = false
    @State private var rateDraft = ""
    @State private var editingRateStyle: TransitionStyle?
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
            let landscape = geo.size.width > geo.size.height
            let isPhone = UIDevice.current.userInterfaceIdiom == .phone
            let columns = isPhone ? (landscape ? 16 : 8) : (landscape ? 8 : 4)
            VStack(spacing: full ? 4 : 8) {
                if !full { header }
                if full {
                    HStack(spacing: 6) {
                        if selected == "Switcher" { bankTabs }
                        else { Spacer() }
                        fullScreenButton
                    }
                } else if selected == "Switcher" {
                    bankTabs
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: full ? 5 : 10) {
                        if selected == "Switcher" {
                            switcher(columns: columns, stretchKeys: isPhone)
                        } else {
                            Functions(page: selected, session: session)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(full ? 4 : 12)
        }
        .overlay(alignment: .topLeading) {
            if !full { pageMenu.padding(12) }
        }
        .overlay(alignment: .topTrailing) {
            if !full { fullScreenButton.padding(12) }
        }
        .buttonStyle(.plain).background(Color(white: 0.035).ignoresSafeArea())
        .sheet(isPresented: $picker) { connection }
        .alert("Transition Rate", isPresented: $showRateEditor) {
            TextField("Frames", text: $rateDraft).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Apply") {
                if let command = editedRateCommand {
                    session.command(command.tag, command.payload)
                }
            }
            .disabled(editedRateCommand == nil)
        } message: {
            if let range = me.rateRange {
                Text("Enter the number of frames (\(range.lowerBound)–\(range.upperBound)).")
            }
        }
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

    private var fullScreenButton: some View {
        Button { full.toggle() } label: {
            Image(systemName: full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .frame(width: 44, height: full ? 32 : 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(full ? "Exit full screen" : "Full screen")
    }

    private var bankTabs: some View {
        HStack(spacing: 4) {
            ForEach(0..<4) { number in
                let available = session.ready ? mixer.banks[number] != nil : number == 0
                Button { bank = number } label: {
                    Text("ME \(number + 1)")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 22)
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

    @ViewBuilder private func switcher(columns: Int, stretchKeys: Bool) -> some View {
        bus("Program", program: true, columns: columns, stretchKeys: stretchKeys)
        bus("Preview", program: false, columns: columns, stretchKeys: stretchKeys)
        Group {
            transitionStyle
            transitions
            nextTransition
            dsk
        }
        .disabled(!session.ready)
    }
    private func bus(_ title: String, program: Bool, columns: Int, stretchKeys: Bool) -> some View {
        let available = mixer.sourceIDs(forBank: bank)
        let numbered = session.ready ? available.filter { mixer.inputs[$0]?.isExternal == true } : Array(1...8)
        let other = available.filter { id in
            mixer.inputs[id]?.isExternal != true && !Mixer.utilitySources.contains { $0.id == id }
        }
        let column = GridItem(.flexible(minimum: 0, maximum: stretchKeys ? .infinity : 64), spacing: 3)
        let layout = Array(repeating: column, count: columns)
        let utilityLayout = Array(repeating: column, count: max(columns, Mixer.utilitySources.count))

        return VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: layout, alignment: .leading, spacing: 3) {
                ForEach(numbered, id: \.self) { id in
                    sourceKey(id, title: mixer.inputs[id]?.name ?? String(id), program: program)
                }
            }
            LazyVGrid(columns: utilityLayout, alignment: .leading, spacing: 3) {
                ForEach(Mixer.utilitySources, id: \.id) { source in
                    sourceKey(source.id, title: source.title, program: program)
                        .disabled(!available.contains(source.id))
                }
            }
            if !other.isEmpty {
                LazyVGrid(columns: layout, alignment: .leading, spacing: 3) {
                    ForEach(other, id: \.self) { id in
                        sourceKey(id, title: mixer.inputs[id]?.name ?? String(id), program: program)
                    }
                }
            }
        }
        .disabled(!session.ready)
        .padding(full ? 5 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 6))
    }

    private func sourceKey(_ id: Int, title: String, program: Bool) -> some View {
        let selected = (program ? me.program : me.preview) == id
        return Cap(title: title, colour: selected ? (program ? .red : .green) : Color(white: 0.88)) {
            session.command(program ? "CPgI" : "CPvI", [index, 0] + wordBytes(id))
        }
    }

    private func key(_ title: String, lit: Color? = nil, _ action: @escaping () -> Void) -> some View {
        Cap(title: title, colour: lit ?? Color(white: 0.88), action: action).frame(width: 46, height: 46)
    }
    private func transitionBox<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: full ? 4 : 8) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content()
        }
        .padding(full ? 5 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 6))
    }

    private var nextTransition: some View {
        transitionBox("Next Transition") {
            HStack(alignment: .bottom, spacing: 5) {
                layerKey(0)
                ForEach(1...4, id: \.self) { number in
                    let keyIndex = number - 1
                    let onAir = me.keyOnAir[keyIndex] ?? false
                    VStack(spacing: 5) {
                        transitionKey("On Air", lit: onAir ? .red : nil) {
                            session.command("CKOn", [index, UInt8(keyIndex), onAir ? 0 : 1, 0])
                        }
                        .accessibilityLabel("Key \(number) On Air")
                        .accessibilityValue(onAir ? "On" : "Off")
                        .disabled(number > me.keys || me.keyOnAir[keyIndex] == nil)
                        layerKey(number)
                    }
                }
            }
        }
    }

    private func layerKey(_ number: Int) -> some View {
        let mask = 1 << number
        let selected = me.layers & mask != 0
        return transitionKey(number == 0 ? "BKGD" : "Key \(number)", lit: selected ? .yellow : nil) {
            let layers = me.layers ^ mask
            if layers != 0 { session.command("CTTp", [2, index, 0, UInt8(layers)]) }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(number > me.keys)
    }

    private var transitionColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0, maximum: full ? 48 : 56), spacing: 5), count: 5)
    }

    private var transitionStyle: some View {
        transitionBox("Transition Style") {
            LazyVGrid(columns: transitionColumns, alignment: .leading) {
                ForEach(TransitionStyle.allCases, id: \.self) { style in
                    transitionKey(style.title, lit: style == me.style ? .yellow : nil) {
                        session.command("CTTp", [1, index, style.rawValue, 0])
                    }
                    .accessibilityAddTraits(style == me.style ? .isSelected : [])
                    .disabled(!supports(style))
                }
            }
        }
    }

    private func supports(_ style: TransitionStyle) -> Bool {
        switch style {
        case .mix, .dip, .wipe: true
        case .dve: me.rates[style] != nil
        case .sting: me.stingerTiming != nil
        }
    }

    private func transitionKey(_ title: String, lit: Color? = nil, _ action: @escaping () -> Void) -> some View {
        Cap(title: title, colour: lit ?? Color(white: 0.88), action: action)
            .frame(maxWidth: full ? 48 : 56, maxHeight: full ? 48 : 56)
            .frame(maxWidth: .infinity)
    }

    private var editedRateCommand: (tag: String, payload: Bytes)? {
        guard session.ready, editingRateStyle == me.style, let frames = Int(rateDraft) else { return nil }
        return me.rateCommand(bank: index, frames: frames)
    }

    private var transitions: some View {
        transitionBox("Transitions") {
            LazyVGrid(columns: transitionColumns, alignment: .leading) {
                transitionKey("Prev Trans", lit: me.previewTransition ? .yellow : nil) {
                    session.command("CTPr", [index, me.previewTransition ? 0 : 1, 0, 0])
                }
                .accessibilityValue(me.previewTransition ? "On" : "Off")
                Color.clear.frame(height: 1).accessibilityHidden(true)
                transitionKey("Cut") { session.command("DCut", [index, 0, 0, 0]) }
                transitionKey("Auto", lit: me.autoTransitionActive ? .red : nil) {
                    session.command("DAut", [index, 0, 0, 0])
                }
                Button {
                    editingRateStyle = me.style
                    rateDraft = me.transitionRate.map { String($0) } ?? ""
                    showRateEditor = true
                } label: {
                    VStack(spacing: 3) {
                        Text("Trans Rate").font(.caption2)
                        Text(me.transitionRate.map { String($0) } ?? "—")
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(.black, in: RoundedRectangle(cornerRadius: 4))
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 36)
                }
                .accessibilityValue(me.transitionRate.map { "\($0) frames" } ?? "Unavailable")
                .disabled(me.rateRange == nil)
            }
            TransitionBar(position: me.displayedPosition, compact: full) { displayPosition in
                let position = me.protocolPosition(for: displayPosition)
                session.command("CTPs", [index, 0] + wordBytes(position))
            }
            .id(bank)
            .disabled(me.style == .sting || me.autoTransitionActive)
        }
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

private struct TransitionBar: View {
    let position: Int
    let compact: Bool
    let send: (Int) -> Void
    @State private var dragged: Int?
    @State private var lastSent: Int?
    @State private var lastSendTime = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    private var slider: some View {
        Slider(value: Binding(
            get: { Double(dragged ?? min(position, 10000)) },
            set: { value in
                let target = Int(value.rounded())
                if dragged == nil {
                    send(target)
                } else {
                    dragged = target
                    let now = ProcessInfo.processInfo.systemUptime
                    if target != lastSent && now - lastSendTime >= 1.0 / 30 {
                        send(target)
                        lastSent = target
                        lastSendTime = now
                    }
                }
            }
        ), in: 0...10000, onEditingChanged: { editing in
            if editing {
                dragged = min(position, 10000)
                lastSent = dragged
                lastSendTime = 0
            } else {
                if let dragged, dragged != lastSent { send(dragged) }
                dragged = nil
            }
        })
        .accessibilityLabel("T-Bar")
    }

    var body: some View {
        slider
            .opacity(0.02)
            .frame(height: compact ? 38 : 50)
            .overlay {
                GeometryReader { geometry in
                    let thumb: CGFloat = compact ? 27 : 32
                    let travel = max(0, geometry.size.width - thumb)
                    let fraction = CGFloat(dragged ?? position) / 10000
                    let segmentCount = max(12, Int(travel / 12))
                    ZStack(alignment: .leading) {
                        VStack(spacing: 7) {
                            Capsule().fill(.black.opacity(0.45)).frame(height: 3)
                            HStack(spacing: 0) {
                                ForEach(0..<segmentCount, id: \.self) { segment in
                                    let level = min(1, max(0, fraction * CGFloat(segmentCount) - CGFloat(segment)))
                                    Capsule()
                                        .fill(Color(white: 0.30))
                                        .overlay {
                                            Capsule().fill(Color.green).opacity(Double(level))
                                        }
                                        .shadow(color: Color.green.opacity(Double(level) * 0.5), radius: 3)
                                        .frame(width: 4, height: 13)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            Capsule().fill(.black.opacity(0.45)).frame(height: 3)
                        }
                        .padding(.horizontal, thumb / 2)

                        Circle()
                            .fill(Color(white: 0.92))
                            .frame(width: thumb, height: thumb)
                            .shadow(color: .black.opacity(0.7), radius: 3, y: 2)
                            .offset(x: travel * fraction)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .animation(dragged == nil && !reduceMotion ? .linear(duration: 0.055) : nil,
                               value: position)
                }
                .opacity(enabled ? 1 : 0.7)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}
