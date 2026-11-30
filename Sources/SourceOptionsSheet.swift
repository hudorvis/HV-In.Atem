import PhotosUI
import SwiftUI

enum SourceOptions: Int, Identifiable {
    case colour1 = 2001, colour2 = 2002, media1 = 3010, media2 = 3020, superSource = 6000

    init?(source: Int) { self.init(rawValue: source) }
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .colour1: "Colour 1"
        case .colour2: "Colour 2"
        case .media1: "Media Player 1"
        case .media2: "Media Player 2"
        case .superSource: "SuperSource"
        }
    }

    var index: Int { self == .colour2 || self == .media2 ? 1 : 0 }
}

struct SourceOptionsSheet: View {
    let options: SourceOptions
    @ObservedObject var session: Session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !session.ready {
                    Text("Connect to an ATEM to edit this source.").foregroundStyle(.secondary)
                } else {
                    switch options {
                    case .colour1, .colour2:
                        if let colour = session.mixer.colours[options.index] {
                            ColourEditor(colour: colour) { value in
                                session.command("CClV", [7, UInt8(options.index)] + value.payload)
                            }
                        } else {
                            Text("Colour settings are unavailable.").foregroundStyle(.secondary)
                        }
                    case .media1, .media2:
                        MediaSourceEditor(player: options.index, session: session)
                    case .superSource:
                        SuperSourceSettings(session: session)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(options.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

private struct ColourEditor: View {
    @State var colour: GeneratorColour
    let apply: (GeneratorColour) -> Void

    var body: some View {
        Section("Colour Generator") {
            RoundedRectangle(cornerRadius: 6)
                .fill(preview)
                .frame(height: 42)
                .accessibilityHidden(true)
            NumberSlider(title: "Hue", value: $colour.hue, range: 0...3599, divisor: 10, suffix: "°")
            NumberSlider(title: "Saturation", value: $colour.saturation, range: 0...1000, divisor: 10, suffix: "%")
            NumberSlider(title: "Luminance", value: $colour.luma, range: 0...1000, divisor: 10, suffix: "%")
            Button("Apply Colour") { apply(colour) }
        }
    }

    private var preview: Color {
        let l = Double(colour.luma) / 1000
        let chroma = Double(colour.saturation) / 1000 * min(l, 1 - l)
        let brightness = l + chroma
        return Color(hue: Double(colour.hue) / 3600,
                     saturation: brightness > 0 ? 2 * chroma / brightness : 0,
                     brightness: brightness)
    }
}

struct NumberSlider: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var divisor: Double = 1
    var suffix = ""

    var body: some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: (Double(value) / divisor).formatted(.number.precision(.fractionLength(0...2))) + suffix)
            Slider(value: Binding(get: { Double(min(range.upperBound, max(range.lowerBound, value))) },
                                  set: { value = Int($0) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
            .accessibilityLabel(title)
        }
    }
}

struct SuperSourceSettings: View {
    @ObservedObject var session: Session
    @State private var boxID = 0
    private var ids: [Int] { session.mixer.boxes.keys.filter { $0 / 256 == 0 }.sorted() }
    private var selected: Int? { ids.contains(boxID) ? boxID : ids.first }

    var body: some View {
        if let selected, let box = session.mixer.boxes[selected] {
            Section("Layout") {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let height = geometry.size.height
                    ZStack {
                        RoundedRectangle(cornerRadius: 5).fill(.black)
                        ForEach(ids, id: \.self) { id in
                            if let box = session.mixer.boxes[id], box.enabled {
                                Text("\(id + 1) · \(session.mixer.inputs[box.source]?.name ?? String(box.source))")
                                    .font(.caption2.weight(.semibold))
                                    .padding(2)
                                    .frame(width: width * CGFloat(box.size) / 1000,
                                           height: height * CGFloat(box.size) / 1000)
                                    .background((id == selected ? Color.yellow : Color.indigo).opacity(0.65))
                                    .position(x: width * (0.5 + CGFloat(box.x) / 3200),
                                              y: height * (0.5 - CGFloat(box.y) / 1800))
                            }
                        }
                        RoundedRectangle(cornerRadius: 5).strokeBorder(Color(white: 0.3))
                    }
                    .clipped()
                }
                .aspectRatio(16.0 / 9, contentMode: .fit)
                .accessibilityLabel("SuperSource box layout")
                Picker("Box", selection: Binding(get: { selected }, set: { boxID = $0 })) {
                    ForEach(ids, id: \.self) { id in Text("Box \(id + 1)").tag(id) }
                }.pickerStyle(.segmented)
            }
            SuperSourceEditor(id: selected, box: box, session: session).id(selected)
        } else {
            Text("No SuperSource boxes available.").foregroundStyle(.secondary)
        }
    }
}

private struct SuperSourceEditor: View {
    let id: Int
    @State var box: SuperSourceBox
    @ObservedObject var session: Session

    var body: some View {
        Section("Box \(id % 256 + 1)") {
            Toggle("Enabled", isOn: $box.enabled)
            Picker("Source", selection: $box.source) {
                let sources = session.mixer.inputs.keys.sorted().filter {
                    (session.mixer.inputs[$0]?.routes ?? 0) & 8 != 0
                }
                if !sources.contains(box.source) { Text(sourceName(box.source)).tag(box.source) }
                ForEach(sources, id: \.self) { source in Text(sourceName(source)).tag(source) }
            }
            NumberSlider(title: "X Position", value: $box.x, range: -4800...4800, divisor: 100)
            NumberSlider(title: "Y Position", value: $box.y, range: -2700...2700, divisor: 100)
            NumberSlider(title: "Size", value: $box.size, range: 70...1000, divisor: 10, suffix: "%")
            Toggle("Crop", isOn: $box.cropped)
            if box.cropped {
                NumberSlider(title: "Top", value: $box.top, range: 0...18000, divisor: 1000)
                NumberSlider(title: "Bottom", value: $box.bottom, range: 0...18000, divisor: 1000)
                NumberSlider(title: "Left", value: $box.left, range: 0...32000, divisor: 1000)
                NumberSlider(title: "Right", value: $box.right, range: 0...32000, divisor: 1000)
            }
            Button("Apply Box \(id % 256 + 1)") {
                session.command("CSBP", box.command(id: id, modern: session.mixer.modern))
            }
        }
    }

    private func sourceName(_ id: Int) -> String {
        session.mixer.inputs[id]?.name ?? "Source \(id)"
    }
}

private struct MediaSourceEditor: View {
    let player: Int
    @ObservedObject var session: Session
    var body: some View {
        Section("Loaded Stills") {
            let stills = session.mixer.stills
            if stills.isEmpty {
                Text("No loaded stills.").foregroundStyle(.secondary)
            }
            ForEach(stills.keys.sorted().filter { (0...255).contains($0) }, id: \.self) { id in
                Button {
                    session.command("MPSS", [3, UInt8(player), 1, UInt8(id), 0, 0, 0, 0])
                } label: {
                    HStack {
                        Text(slotName(id))
                        Spacer()
                        if session.mixer.players[player] == id { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        StillUploadControls(session: session)
    }

    private func slotName(_ id: Int) -> String {
        let name = session.mixer.stills[id] ?? ""
        return name.isEmpty ? "Still \(id + 1)" : "\(id + 1) · \(name)"
    }

}

struct StillUploadControls: View {
    @ObservedObject var session: Session
    @State private var slot: Int?
    @State private var photo: PhotosPickerItem?
    @State private var preparing = false
    @State private var error: String?

    var body: some View {
        Section("Upload from Photos") {
            let empty = (0..<session.mixer.stillCount).filter { session.mixer.stills[$0] == nil }
            if session.demoMode {
                Text("Connect to an ATEM to upload photos.").foregroundStyle(.secondary)
            } else if empty.isEmpty {
                Text("No empty still slots.").foregroundStyle(.secondary)
            } else {
                Picker("Empty Slot", selection: $slot) {
                    Text("Select a slot").tag(nil as Int?)
                    ForEach(empty, id: \.self) { id in Text("Still \(id + 1)").tag(Optional(id)) }
                }
                PhotosPicker(selection: $photo, matching: .images) { Text("Choose Photo and Upload") }
                    .disabled(slot.map { !empty.contains($0) } ?? true)
                    .disabled(preparing || session.uploadInProgress || session.mixer.videoMode == nil)
            }
            if preparing { ProgressView("Preparing image…") }
            if session.uploadInProgress { ProgressView(value: session.uploadProgress) }
            if let message = error ?? session.uploadMessage { Text(message).foregroundStyle(.secondary) }
        }
        .onChange(of: photo) { _, item in
            guard let item, let slot else { return }
            Task { await upload(item, to: slot) }
        }
    }

    @MainActor private func upload(_ item: PhotosPickerItem, to slot: Int) async {
        guard let mode = session.mixer.videoMode else { return }
        let connection = session.connectionID
        preparing = true
        error = nil
        defer { preparing = false; photo = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                error = "The photo could not be read."
                return
            }
            let frame = try await Task.detached { try StillFrame.prepare(data, mode: mode) }.value
            session.uploadStill(frame, slot: slot, mode: mode, connection: connection)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
