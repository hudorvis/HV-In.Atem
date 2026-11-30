import Foundation

typealias Bytes = [UInt8]
extension Array where Element == UInt8 {
    func word(_ i: Int) -> Int { Int(self[i]) << 8 | Int(self[i + 1]) }
    func label(_ start: Int, _ length: Int) -> String {
        String(decoding: dropFirst(start).prefix(length).prefix { $0 != 0 }, as: UTF8.self)
    }
}
func wordBytes(_ n: Int) -> Bytes { [UInt8(truncatingIfNeeded: n >> 8), UInt8(truncatingIfNeeded: n)] }

struct Input {
    var name: String
    var buses: UInt8
    var routes: UInt8
    var isExternal = false
}
enum TransitionStyle: UInt8, CaseIterable {
    case mix = 0, dip = 1, wipe = 2, sting = 4, dve = 3

    var title: String {
        switch self {
        case .mix: "Mix"
        case .dip: "Dip"
        case .wipe: "Wipe"
        case .sting: "Sting"
        case .dve: "DVE"
        }
    }

    var ratePacket: String {
        switch self {
        case .mix: "TMxP"
        case .dip: "TDpP"
        case .wipe: "TWpP"
        case .sting: "TStP"
        case .dve: "TDvP"
        }
    }
}

struct StingerTiming {
    var preroll: Int
    var clipDuration: Int
    var triggerPoint: Int
    var mixRate: Int

    var totalFrames: Int { preroll + clipDuration }
    var allowedFrames: ClosedRange<Int> {
        (preroll + min(Int(UInt16.max), max(1, triggerPoint + mixRate)))...(preroll + Int(UInt16.max))
    }
}

struct Bank {
    var program = -1, preview = -1, layers = 1, position = 0, keys = 0
    var style: TransitionStyle = .mix
    var keyOnAir: [Int: Bool] = [:]
    var previewTransition = false
    private(set) var autoTransitionActive = false
    private(set) var tBarReversed = false
    var rates: [TransitionStyle: Int] = [:]
    var stingerTiming: StingerTiming?

    var transitionRate: Int? {
        style == .sting ? stingerTiming?.totalFrames : rates[style]
    }

    var rateRange: ClosedRange<Int>? {
        style == .sting ? stingerTiming?.allowedFrames : 1...250
    }

    func protocolPosition(for displayPosition: Int) -> Int {
        tBarReversed ? 10000 - displayPosition : displayPosition
    }

    var displayedPosition: Int {
        tBarReversed ? 10000 - position : position
    }

    mutating func updatePosition(active: Bool, remainingFrames: Int, handle: Int) {
        let bounded = min(10000, handle)
        if active {
            autoTransitionActive = autoTransitionActive || remainingFrames > 0
            if autoTransitionActive, bounded == 0, let rate = transitionRate, rate > remainingFrames {
                position = max(position, (rate - remainingFrames) * 10000 / rate)
            } else {
                position = bounded
            }
        } else {
            if autoTransitionActive || (position == 10000 && bounded == 0) {
                tBarReversed.toggle()
                position = 0
            } else {
                position = bounded
            }
            autoTransitionActive = false
        }
    }

    func rateCommand(bank: UInt8, frames: Int) -> (tag: String, payload: Bytes)? {
        guard let rateRange, rateRange.contains(frames) else { return nil }
        switch style {
        case .mix:
            return ("CTMx", [bank, UInt8(frames), 0, 0])
        case .dip:
            return ("CTDp", [1, bank, UInt8(frames), 0, 0, 0, 0, 0])
        case .wipe, .dve:
            let payload: Bytes = [0, 1, bank, UInt8(frames)] + Bytes(repeating: 0, count: 16)
            return (style == .wipe ? "CTWp" : "CTDv", payload)
        case .sting:
            guard let stingerTiming else { return nil }
            let payload: Bytes = [0, 0x40, bank] + Bytes(repeating: 0, count: 11)
                + wordBytes(frames - stingerTiming.preroll) + Bytes(repeating: 0, count: 4)
            return ("CTSt", payload)
        }
    }
}
struct DSK { var tie = false, air = false }
struct StereoLevel {
    let left: Double
    let right: Double
}

struct AudioMaster {
    let fairlight: Bool
    var gain: Double
}

func signedWord(_ b: Bytes, _ offset: Int) -> Int {
    Int(Int16(bitPattern: UInt16(b.word(offset))))
}

func signedLong(_ b: Bytes, _ offset: Int) -> Int {
    Int(Int32(bitPattern: UInt32(b.word(offset)) << 16 | UInt32(b.word(offset + 2))))
}

func longBytes(_ value: Int) -> Bytes { wordBytes(value >> 16) + wordBytes(value) }

struct AudioChannel {
    var input: Int, source: Bytes, mode: Int, supported: Int
    var gainDB: Double = 0
    var inputGain = 0
    var balance = 0
    var equalizer = false
    var id: String { "\(input)-\(source)" }
    var fairlight: Bool { !source.isEmpty }
}
struct GeneratorColour {
    var hue: Int
    var saturation: Int
    var luma: Int

    var payload: Bytes { wordBytes(hue) + wordBytes(saturation) + wordBytes(luma) }
}

struct SuperSourceBox {
    var enabled: Bool
    var source: Int
    var x: Int
    var y: Int
    var size: Int
    var cropped: Bool
    var top: Int
    var bottom: Int
    var left: Int
    var right: Int

    func command(id: Int, modern: Bool, fields: Int = 0x3ff) -> Bytes {
        let header: Bytes = modern
            ? [UInt8(id / 256), UInt8(id % 256), enabled ? 1 : 0, 0]
            : [UInt8(id % 256), enabled ? 1 : 0]
        let position = wordBytes(source) + wordBytes(x) + wordBytes(y) + wordBytes(size)
        let crop: Bytes = [cropped ? 1 : 0, 0] + wordBytes(top) + wordBytes(bottom) + wordBytes(left) + wordBytes(right)
        let payload = wordBytes(fields) + header + position + crop
        return payload + Bytes(repeating: 0, count: 24 - payload.count)
    }
}

struct Mixer {
    var name = ""
    var inputs: [Int: Input] = [:], banks: [Int: Bank] = [:], dsks: [Int: DSK] = [:]
    var aux: [Int: Int] = [:], windows: [Int: Int] = [:], macros: [Int: String] = [:]
    var channels: [String: AudioChannel] = [:]
    var audioMaster: AudioMaster?
    var masterLevel: StereoLevel?
    var audioLevels: [String: StereoLevel] = [:]
    var effectReports: [String: [Int: Bytes]] = [:]
    var stillCount = 0, players: [Int: Int] = [:]
    var streaming: Int?
    var boxes: [Int: SuperSourceBox] = [:]
    var colours: [Int: GeneratorColour] = [:]
    var stills: [Int: String] = [:]
    var videoMode: Int?
    var modern = false
    static let utilitySources: [(id: Int, title: String)] = [
        (1000, "BARS"), (0, "BLK"), (2001, "COL 1"), (2002, "COL 2"),
        (3010, "MP 1"), (3020, "MP 2"), (6000, "SSRC")
    ]

    func sourceIDs(forBank bank: Int) -> [Int] {
        let mask = 1 << bank
        return inputs.keys.filter { id in Int(inputs[id]?.buses ?? 0) & mask != 0 }.sorted()
    }

    mutating func read(_ tag: String, _ b: Bytes) {
        let i = Int(b.first ?? 0)
        switch tag {
        case "_ver" where b.count >= 4: modern = (b.word(0) << 16 | b.word(2)) >= 0x2001c
        case "_pin": name = b.label(0, 40)
        case "InPr" where b.count >= 36:
            let id = b.word(0), short = b.label(22, 4)
            inputs[id] = Input(name: short.isEmpty ? b.label(2, 20) : short,
                               buses: b[35], routes: b[34], isExternal: b[32] == 0)
        case "_MeC" where b.count >= 2: banks[i, default: Bank()].keys = min(Int(b[1]), 4)
        case "PrgI" where b.count >= 4: banks[i, default: Bank()].program = b.word(2)
        case "PrvI" where b.count >= 4: banks[i, default: Bank()].preview = b.word(2)
        case "TrSS" where b.count >= 5:
            banks[i, default: Bank()].style = TransitionStyle(rawValue: b[3]) ?? .mix
            banks[i, default: Bank()].layers = Int(b[4])
        case "TrPs" where b.count >= 6:
            banks[i, default: Bank()].updatePosition(active: b[1] != 0, remainingFrames: Int(b[2]), handle: b.word(4))
        case "KeOn" where b.count >= 3 && b[1] < 4:
            banks[i, default: Bank()].keyOnAir[Int(b[1])] = b[2] != 0
        case "TrPr" where b.count >= 2:
            banks[i, default: Bank()].previewTransition = b[1] != 0
        case "TMxP", "TDpP", "TWpP", "TDvP":
            if tag == "TDvP", b.count >= 17 { effectReports[tag, default: [:]][i] = b }
            if b.count >= 2, let style = TransitionStyle.allCases.first(where: { $0.ratePacket == tag }) {
                banks[i, default: Bank()].rates[style] = Int(b[1])
            }
        case "TStP" where b.count >= 18:
            effectReports[tag, default: [:]][i] = b
            banks[i, default: Bank()].stingerTiming = StingerTiming(
                preroll: b.word(10), clipDuration: b.word(12), triggerPoint: b.word(14), mixRate: b.word(16))
        case "DskP" where b.count >= 2: dsks[i, default: DSK()].tie = b[1] != 0
        case "DskS" where b.count >= 2: dsks[i, default: DSK()].air = b[1] != 0
        case "AuxS" where b.count >= 4: aux[i] = b.word(2)
        case "MvIn" where b.count >= 4: windows[i * 256 + Int(b[1])] = b.word(2)
        case "MPrp" where b.count >= 8:
            let n = b.word(0)
            macros[n] = b[2] == 0 ? nil : b.label(8, b.word(4))
        case "_mpl" where b.count >= 2: stillCount = i
        case "MPCE" where b.count >= 4: players[i] = b[1] == 1 ? Int(b[2]) : -1
        case "MPfe" where b.count >= 24 && i == 0:
            let slot = b.word(2)
            stills[slot] = b[4] == 1 ? b.label(24, Int(b[23])) : nil
        case "VidM" where !b.isEmpty: videoMode = i
        case "ColV" where b.count >= 8:
            colours[i] = GeneratorColour(hue: b.word(2), saturation: b.word(4), luma: b.word(6))
        case "StRS" where b.count >= 2: streaming = b.word(0)
        case "SSBP" where b.count >= (modern ? 22 : 20):
            let offset = modern ? 2 : 0
            let id = modern ? i * 256 + Int(b[1]) : i
            boxes[id] = SuperSourceBox(
                enabled: b[modern ? 2 : 1] != 0, source: b.word(offset + 2),
                x: Int(Int16(bitPattern: UInt16(b.word(offset + 4)))),
                y: Int(Int16(bitPattern: UInt16(b.word(offset + 6)))),
                size: b.word(offset + 8), cropped: b[offset + 10] != 0,
                top: b.word(offset + 12), bottom: b.word(offset + 14),
                left: b.word(offset + 16), right: b.word(offset + 18))
        case "KeBP", "KeLm", "KeCk", "KePt", "KACk", "KeDV":
            let minimum = ["KeBP": 20, "KeLm": 9, "KeCk": 11, "KePt": 15, "KACk": 12, "KeDV": 26]
            if b.count >= (minimum[tag] ?? 20), i < 4, b[1] < 4 {
                effectReports[tag, default: [:]][i * 4 + Int(b[1])] = b
            }
        case "AMMO" where b.count >= 2:
            audioMaster = AudioMaster(fairlight: false, gain: Self.levelDB(Double(b.word(0)) / 32768))
        case "FAMP" where b.count >= 16:
            audioMaster = AudioMaster(fairlight: true, gain: Double(signedLong(b, 12)) / 100)
        case "FDLv" where b.count >= 24:
            masterLevel = StereoLevel(left: Double(signedWord(b, 20)) / 100, right: Double(signedWord(b, 22)) / 100)
        case "FMLv" where b.count >= 36:
            let c = AudioChannel(input: b.word(8), source: Array(b[0..<8]), mode: 0, supported: 0)
            audioLevels[c.id] = StereoLevel(left: Double(signedWord(b, 32)) / 100, right: Double(signedWord(b, 34)) / 100)
        case "AMLv" where b.count >= 36:
            readClassicLevels(b)
        case "AMIP" where b.count >= 14:
            var c = AudioChannel(input: b.word(0), source: [], mode: Int(b[8]), supported: 7)
            c.gainDB = Self.levelDB(Double(b.word(10)) / 32768)
            c.balance = signedWord(b, 12)
            channels[c.id] = c
        case "FASP" where b.count >= 50:
            var c = AudioChannel(input: b.word(0), source: Array(b[8..<16]), mode: Int(b[49]), supported: Int(b[48]))
            let raw = UInt32(b.word(44)) << 16 | UInt32(b.word(46))
            c.gainDB = Double(Int32(bitPattern: raw)) / 100
            c.inputGain = signedLong(b, 20)
            c.balance = signedWord(b, 40)
            c.equalizer = b[29] != 0
            channels[c.id] = c
        case "FASD" where b.count >= 16:
            channels.removeValue(forKey: AudioChannel(input: b.word(0), source: Array(b[8..<16]), mode: 0, supported: 0).id)
        default: break
        }
    }

    private static func levelDB(_ amplitude: Double) -> Double {
        amplitude > 0 ? 20 * log10(amplitude) : -60
    }

    private mutating func readClassicLevels(_ b: Bytes) {
        let count = b.word(0)
        let start = (36 + count * 2 + 3) / 4 * 4
        guard start + count * 16 <= b.count else { return }
        func channelLevel(_ offset: Int) -> Double {
            let raw = UInt32(b.word(offset)) << 16 | UInt32(b.word(offset + 2))
            return Self.levelDB(Double(raw) / 8388608)
        }
        masterLevel = StereoLevel(left: channelLevel(4), right: channelLevel(8))
        for row in 0..<count {
            let c = AudioChannel(input: b.word(36 + row * 2), source: [], mode: 0, supported: 0)
            let offset = start + row * 16
            audioLevels[c.id] = StereoLevel(left: channelLevel(offset), right: channelLevel(offset + 4))
        }
    }

}


extension Mixer {
    static func demoSwitcher() -> Mixer {
        var mixer = Mixer()
        mixer.name = "Demo Switcher"
        mixer.modern = true
        mixer.videoMode = 12
        for id in 1...8 {
            mixer.inputs[id] = Input(name: "CAM \(id)", buses: 15, routes: 8, isExternal: true)
        }
        for utility in utilitySources {
            mixer.inputs[utility.id] = Input(name: utility.title, buses: 15, routes: 8)
        }
        for id in 0..<4 {
            var bank = Bank()
            bank.program = 1
            bank.preview = 2
            bank.keys = 4
            bank.keyOnAir = [0: false, 1: false, 2: false, 3: false]
            bank.rates = [.mix: 25, .dip: 25, .wipe: 25, .dve: 25]
            bank.stingerTiming = StingerTiming(preroll: 0, clipDuration: 30, triggerPoint: 15, mixRate: 1)
            mixer.banks[id] = bank
            mixer.boxes[id] = SuperSourceBox(enabled: true, source: id + 1,
                x: id.isMultiple(of: 2) ? -800 : 800, y: id < 2 ? 450 : -450,
                size: 500, cropped: false, top: 0, bottom: 0, left: 0, right: 0)
        }
        mixer.dsks = [0: DSK(), 1: DSK()]
        mixer.audioMaster = AudioMaster(fairlight: false, gain: 0)
        for input in 1...8 {
            let channel = AudioChannel(input: input, source: [], mode: input == 1 ? 1 : 0, supported: 7)
            mixer.channels[channel.id] = channel
        }
        for bank in 0..<4 {
            for key in 0..<4 {
                mixer.read("KeBP", [UInt8(bank), UInt8(key), 0, 0, 0, 0, 0, UInt8(key + 1)]
                    + Bytes(repeating: 0, count: 12))
                mixer.read("KeLm", [UInt8(bank), UInt8(key)] + Bytes(repeating: 0, count: 10))
            }
            mixer.read("TDvP", [UInt8(bank), 25, 25, 27] + Bytes(repeating: 0, count: 16))
            mixer.read("TStP", [UInt8(bank), 1] + Bytes(repeating: 0, count: 10) + [0, 30, 0, 15, 0, 1])
        }
        mixer.colours = [0: GeneratorColour(hue: 350, saturation: 900, luma: 500),
                         1: GeneratorColour(hue: 1950, saturation: 800, luma: 450)]
        mixer.stillCount = 8
        mixer.players = [0: 0, 1: 1]
        mixer.stills = [0: "Demo Title", 1: "Demo Slate"]
        return mixer
    }

    mutating func completeDemoTransition(_ id: Int) {
        guard var bank = banks[id], !bank.previewTransition else { return }
        if bank.layers & 1 != 0 {
            let previous = bank.program
            bank.program = bank.preview
            bank.preview = previous
        }
        for key in 0..<bank.keys where bank.layers & (1 << (key + 1)) != 0 {
            bank.keyOnAir[key] = !(bank.keyOnAir[key] ?? false)
        }
        banks[id] = bank
    }

    mutating func applyDemoCommand(_ tag: String, _ b: Bytes) {
        guard let first = b.first else { return }
        let index = Int(first)
        switch tag {
        case "CPgI", "CPvI", "CTPr", "CKOn", "CTMx", "CDsT", "CDsL":
            let reports = ["CPgI": "PrgI", "CPvI": "PrvI", "CTPr": "TrPr", "CKOn": "KeOn",
                           "CTMx": "TMxP", "CDsT": "DskP", "CDsL": "DskS"]
            if let report = reports[tag] { read(report, b) }
        case "CTTp" where b.count >= 4:
            if b[0] & 1 != 0, let style = TransitionStyle(rawValue: b[2]) { banks[Int(b[1])]?.style = style }
            if b[0] & 2 != 0 { banks[Int(b[1])]?.layers = Int(b[3]) }
        case "CTDp" where b.count >= 3:
            banks[Int(b[1])]?.rates[.dip] = Int(b[2])
        case "CTWp", "CTDv":
            if b.count >= 4, b[1] & 1 != 0 { banks[Int(b[2])]?.rates[tag == "CTWp" ? .wipe : .dve] = Int(b[3]) }
            if tag == "CTDv", b.count >= 19, b[0] != 0 {
                read("TDvP", [b[2]] + Array(b[3..<19]))
            }
        case "CTSt" where b.count >= 16:
            if b.count >= 20, b[0] & 1 != 0 {
                read("TStP", [b[2]] + Array(b[3..<20]))
            } else {
                banks[Int(b[2])]?.stingerTiming?.clipDuration = b.word(14)
                effectReports["TStP"]?[Int(b[2])]?.replaceSubrange(12..<14, with: b[14..<16])
            }
        case "DCut":
            completeDemoTransition(index)
        case "CTPs" where b.count >= 4:
            let position = b.word(2)
            banks[index]?.updatePosition(active: true, remainingFrames: 0, handle: position)
            if position == 10000 {
                banks[index]?.updatePosition(active: false, remainingFrames: 0, handle: 0)
                completeDemoTransition(index)
            }
        case "CKTp" where b.count >= 4:
            let id = Int(b[1]) * 4 + Int(b[2])
            effectReports["KeBP"]?[id]?[2] = b[3]
        case "CKeF", "CKeC":
            if b.count >= 4 {
                let id = Int(b[0]) * 4 + Int(b[1])
                let offset = tag == "CKeF" ? 6 : 8
                effectReports["KeBP"]?[id]?.replaceSubrange(offset..<(offset + 2), with: b[2..<4])
            }
        case "CKLm" where b.count >= 9:
            read("KeLm", [b[1], b[2], b[3], 0] + Array(b[4..<9]))
        case "CAMI" where b.count >= 10:
            let id = AudioChannel(input: b.word(2), source: [], mode: 0, supported: 0).id
            if b[0] & 1 != 0 { channels[id]?.mode = Int(b[4]) }
            if b[0] & 2 != 0 { channels[id]?.gainDB = Self.levelDB(Double(b.word(6)) / 32768) }
            if b[0] & 4 != 0 { channels[id]?.balance = signedWord(b, 8) }
        case "CAMM" where b.count >= 4:
            audioMaster?.gain = Self.levelDB(Double(b.word(2)) / 32768)
        case "CClV" where b.count >= 8:
            read("ColV", [b[1], 0] + Array(b[2..<8]))
        case "MPSS" where b.count >= 5:
            read("MPCE", Array(b[1..<5]))
        case "CSBP" where b.count == 24:
            let id = Int(b[2]) * 256 + Int(b[3])
            guard let existing = boxes[id] else { return }
            if b.word(0) == 1 {
                var box = existing
                box.enabled = b[4] != 0
                boxes[id] = box
            } else {
                read("SSBP", [b[2], b[3], b[4], 0] + Array(b[6..<24]))
            }
        default: break
        }
    }
}
