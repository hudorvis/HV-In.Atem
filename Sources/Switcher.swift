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
struct Bank {
    var program = -1, preview = -1, style = 0, layers = 1, position = 0, keys = 0
    var mixRate = 25
}
struct DSK { var tie = false, air = false }
struct AudioChannel {
    var input: Int, source: Bytes, mode: Int, supported: Int
    var gainDB: Double = 0
    var id: String { "\(input)-\(source)" }
    var fairlight: Bool { !source.isEmpty }
}
struct Mixer {
    var name = ""
    var inputs: [Int: Input] = [:], banks: [Int: Bank] = [:], dsks: [Int: DSK] = [:]
    var aux: [Int: Int] = [:], windows: [Int: Int] = [:], macros: [Int: String] = [:]
    var channels: [String: AudioChannel] = [:]
    var stillCount = 0, players: [Int: Int] = [:]
    var streaming: Int?
    var boxes: [Int: Bool] = [:]
    var modern = false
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
            banks[i, default: Bank()].style = Int(b[3])
            banks[i, default: Bank()].layers = Int(b[4])
        case "TrPs" where b.count >= 6: banks[i, default: Bank()].position = b.word(4)
        case "TMxP" where b.count >= 2: banks[i, default: Bank()].mixRate = Int(b[1])
        case "DskP" where b.count >= 2: dsks[i, default: DSK()].tie = b[1] != 0
        case "DskS" where b.count >= 2: dsks[i, default: DSK()].air = b[1] != 0
        case "AuxS" where b.count >= 4: aux[i] = b.word(2)
        case "MvIn" where b.count >= 4: windows[i * 256 + Int(b[1])] = b.word(2)
        case "MPrp" where b.count >= 8:
            let n = b.word(0)
            macros[n] = b[2] == 0 ? nil : b.label(8, b.word(4))
        case "_mpl" where b.count >= 2: stillCount = i
        case "MPCE" where b.count >= 4: players[i] = b[1] == 1 ? Int(b[2]) : -1
        case "StRS" where b.count >= 2: streaming = b.word(0)
        case "SSBP" where b.count >= 12:
            boxes[modern ? i * 256 + Int(b[1]) : i] = b[modern ? 2 : 1] != 0
        case "AMIP" where b.count >= 14:
            var c = AudioChannel(input: b.word(0), source: [], mode: Int(b[8]), supported: 7)
            c.gainDB = b.word(10) == 0 ? -60 : 20 * log10(Double(b.word(10)) / 32768)
            channels[c.id] = c
        case "FASP" where b.count >= 50:
            var c = AudioChannel(input: b.word(0), source: Array(b[8..<16]), mode: Int(b[49]), supported: Int(b[48]))
            let raw = UInt32(b.word(44)) << 16 | UInt32(b.word(46))
            c.gainDB = Double(Int32(bitPattern: raw)) / 100
            channels[c.id] = c
        case "FASD" where b.count >= 16:
            channels.removeValue(forKey: AudioChannel(input: b.word(0), source: Array(b[8..<16]), mode: 0, supported: 0).id)
        default: break
        }
    }
}
