import SwiftUI
import Network

final class Session: ObservableObject {
    @Published var mixer = Mixer()
    @Published private(set) var status = "Disconnected"
    @Published private(set) var uploadProgress = 0.0
    @Published private(set) var uploadMessage: String?
    private(set) var connectionID = UUID()
    var uploadInProgress: Bool { transfer != nil }
    private var transfer: StillTransfer?
    private var transferID: UInt16 = 0
    @Published private(set) var demoMode = false
    var ready: Bool { demoMode || status == "Connected" }
    private var demoTimer: Timer?
    private var demoTransitions: [Int: (start: TimeInterval, frames: Int)] = [:]
    var canDisconnect: Bool { link != nil }
    private var link: NWConnection?
    private var remoteID: Int?, last = 0, next = 1
    private var established = false
    private var seen = Date(), timer: Timer?
    private struct Sent { var bytes: Bytes; var time: Date; var tries: Int }
    private var pending: [Int: Sent] = [:]

    func setDemoMode(_ enabled: Bool) {
        guard enabled != demoMode else { return }
        close()
        if enabled {
            mixer = Mixer.demoSwitcher()
            status = "Demo Mode"
            demoMode = true
        }
    }

    func close(_ reason: String = "Disconnected") {
        demoTimer?.invalidate()
        demoTimer = nil
        demoTransitions.removeAll()
        demoMode = false
        if transfer != nil { finishUpload("Upload interrupted.") }
        connectionID = UUID()
        timer?.invalidate()
        timer = nil
        let old = link
        link = nil
        old?.cancel()
        remoteID = nil
        established = false
        last = 0
        next = 1
        pending.removeAll()
        mixer = Mixer()
        status = reason
    }
    func connect(_ host: String) {
        guard !demoMode else { return }
        guard !host.isEmpty else { close(); return }
        connect(to: .hostPort(host: NWEndpoint.Host(host), port: 9910))
    }

    func connect(to endpoint: NWEndpoint) {
        guard !demoMode else { return }
        close()
        let c = NWConnection(to: endpoint, using: .udp)
        link = c
        status = "Connecting"
        seen = Date()
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c, self.link === c else { return }
            switch state {
            case .ready:
                self.send([0x10,20,0x53,0xab,0,0,0,0,0,0x3a,0,0,1,0,0,0,0,0,0,0])
                self.receive(c)
            case .failed(let error): self.close(error.localizedDescription)
            default: break
            }
        }
        c.start(queue: .main)
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.tick() }
    }
    private func tick() {
        if Date().timeIntervalSince(seen) > 5 { close("Connection timed out"); return }
        if let transfer, Date().timeIntervalSince(transfer.activity) > 12 {
            finishUpload("Media pool upload timed out.")
        }
        drainUpload()
        for id in pending.keys.sorted() {
            if let packet = pending[id], Date().timeIntervalSince(packet.time) > 0.25 { retry(id) }
        }
    }
    private func retry(_ id: Int) {
        guard var p = pending[id] else { return }
        guard p.tries < 5 else { close("Connection lost"); return }
        p.time = Date()
        p.tries += 1
        p.bytes[0] |= 0x20
        pending[id] = p
        send(p.bytes)
    }
    private func send(_ b: Bytes) {
        guard let c = link else { return }
        c.send(content: Data(b), completion: .contentProcessed { [weak self, weak c] error in
            if let error, let c, self?.link === c { self?.close(error.localizedDescription) }
        })
    }
    private func frame(_ flags: Int, size: Int = 12) -> Bytes {
        wordBytes((flags << 11) | size) + wordBytes(remoteID ?? 0) + Bytes(repeating: 0, count: 8)
    }
    func command(_ tag: String, _ payload: Bytes) {
        if demoMode {
            demoCommand(tag, payload)
            return
        }
        guard ready, tag.utf8.count == 4, pending.count < 64 else { return }
        let id = next
        next = (id + 1) % 32768
        var p = frame(1, size: 20 + payload.count)
        p.replaceSubrange(10..<12, with: wordBytes(id))
        p += wordBytes(8 + payload.count) + [0,0] + Array(tag.utf8) + payload
        pending[id] = Sent(bytes: p, time: Date(), tries: 0)
        send(p)
    }
    private func demoCommand(_ tag: String, _ payload: Bytes) {
        guard let first = payload.first else { return }
        let bank = Int(first)
        if tag == "DAut", let state = mixer.banks[bank], demoTransitions[bank] == nil {
            let frames = max(1, state.transitionRate ?? 25)
            let now = ProcessInfo.processInfo.systemUptime
            demoTransitions[bank] = (now, frames)
            mixer.banks[bank]?.updatePosition(active: true, remainingFrames: frames, handle: 0)
            if demoTimer == nil {
                demoTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                    self?.advanceDemoTransitions()
                }
            }
        } else if demoTransitions[bank] == nil || (tag != "DCut" && tag != "CTPs") {
            mixer.applyDemoCommand(tag, payload)
        }
    }

    private func advanceDemoTransitions() {
        let now = ProcessInfo.processInfo.systemUptime
        for (bank, transition) in demoTransitions {
            let elapsed = Int((now - transition.start) * 30)
            let remaining = transition.frames - elapsed
            if remaining > 0 {
                mixer.banks[bank]?.updatePosition(active: true, remainingFrames: remaining,
                                                   handle: elapsed * 10000 / transition.frames)
            } else {
                mixer.banks[bank]?.updatePosition(active: false, remainingFrames: 0, handle: 0)
                mixer.completeDemoTransition(bank)
                demoTransitions[bank] = nil
            }
        }
        if demoTransitions.isEmpty {
            demoTimer?.invalidate()
            demoTimer = nil
        }
    }

    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self, weak c] data, _, _, error in
            guard let self, let c, self.link === c else { return }
            if let error { self.close(error.localizedDescription); return }
            if let data { self.packet(Array(data)) }
            if self.link === c { self.receive(c) }
        }
    }
    private func ack() {
        var p = frame(16)
        p.replaceSubrange(4..<6, with: wordBytes(last))
        send(p)
    }
    private func packet(_ p: Bytes) {
        guard p.count >= 12, (p.word(0) & 2047) == p.count else { return }
        let flags = Int(p[0]) >> 3, id = p.word(10), session = p.word(2)
        if flags & 2 != 0 {
            if established { close("Switcher restarted"); return }
            seen = Date()
            remoteID = session
            last = id
            status = "Synchronising"
            ack()
            return
        }
        guard remoteID != nil else { return }
        if established && remoteID != session { return }
        remoteID = session
        established = true
        seen = Date()
        if flags & 16 != 0 {
            let acknowledged = p.word(4)
            pending = pending.filter { ((acknowledged - $0.key + 32768) % 32768) >= 16384 }
            drainUpload()
        }
        if flags & 8 != 0 {
            let start = p.word(6)
            for key in pending.keys.sorted(by: { ($0-start+32768)%32768 < ($1-start+32768)%32768 }) {
                if (key-start+32768)%32768 < 16384 { retry(key) }
            }
        }
        guard flags & 1 != 0 else { return }
        guard id == (last + 1) % 32768 else {
            if (id-last+32768)%32768 < 16384 && id != last {
                var request = frame(8)
                request.replaceSubrange(6..<8, with: wordBytes((last + 1) % 32768))
                send(request)
            }
            ack()
            return
        }
        var index = 12
        while index < p.count {
            guard index + 8 <= p.count else { close("Incomplete state"); return }
            let size = p.word(index)
            guard size >= 8, index + size <= p.count else { close("Invalid state"); return }
            let tag = p.label(index + 4, 4)
            let body = Array(p[(index + 8)..<(index + size)])
            if !handleUpload(tag, body) { mixer.read(tag, body) }
            if tag == "InCm" { status = "Connected" }
            index += size
        }
        last = id
        ack()
    }
    func uploadStill(_ frame: StillFrame, slot: Int, mode: Int, connection: UUID) {
        guard transfer == nil else { return }
        guard ready, !demoMode, connection == connectionID, mixer.videoMode == mode,
              (0..<mixer.stillCount).contains(slot), mixer.stills[slot] == nil else {
            uploadMessage = "The connection, video mode or still slot changed. Select an empty slot and try again."
            return
        }
        transferID &+= 1
        transfer = StillTransfer(id: Int(transferID), slot: slot, mode: mode, frame: frame)
        uploadProgress = 0
        uploadMessage = "Waiting for the media pool…"
        command("LOCK", [0, 0, 1, 0])
    }

    private func handleUpload(_ tag: String, _ body: Bytes) -> Bool {
        switch tag {
        case "LKOB" where body.count >= 2 && body.word(0) == 0:
            guard let transfer else {
                command("LOCK", [0, 0, 0, 0])
                return true
            }
            guard !transfer.locked else { return true }
            transfer.locked = true
            guard mixer.stills[transfer.slot] == nil, mixer.videoMode == transfer.mode else {
                finishUpload("The still slot or video mode changed during upload.")
                return true
            }
            transfer.activity = Date()
            let size = wordBytes(transfer.frame.rawSize >> 16) + wordBytes(transfer.frame.rawSize)
            let request = wordBytes(transfer.id) + [0, 0, 0, 0] + wordBytes(transfer.slot)
            command("FTSD", request + size + [0, 1, 0, 0])
        case "LKST" where body.count >= 3 && body.word(0) == 0:
            if body[2] == 0, transfer?.locked == true { finishUpload("The ATEM released the media pool lock.") }
        case "FTCD" where body.count >= 10:
            guard let transfer, transfer.locked, transfer.id == body.word(0) else { return true }
            let size = min(body.word(6), 2000) / 8 * 8
            guard size >= 24 else { finishUpload("The ATEM requested an invalid upload block."); return true }
            transfer.budgets.append(StillTransfer.Budget(size: size, count: body.word(8)))
            transfer.activity = Date()
            uploadMessage = "Uploading to Still \(transfer.slot + 1)…"
            drainUpload()
        case "FTDC" where body.count >= 2:
            if let transfer, transfer.id == body.word(0), transfer.offset == transfer.frame.encoded.count {
                finishUpload("Uploaded to Still \(transfer.slot + 1).", complete: true)
            }
        case "FTDE" where body.count >= 3:
            if transfer?.id == body.word(0) { finishUpload("The ATEM declined the upload (code \(body[2])).") }
        default:
            return false
        }
        return true
    }

    private func drainUpload() {
        guard let transfer, transfer.locked, !transfer.budgets.isEmpty, pending.count < 32 else { return }
        if !transfer.descriptionSent {
            var description = Bytes(repeating: 0, count: 212)
            description.replaceSubrange(0..<2, with: wordBytes(transfer.id))
            let name = Array("iPhone Still \(transfer.slot + 1)".utf8)
            description.replaceSubrange(2..<(2 + name.count), with: name)
            description.replaceSubrange(194..<210, with: transfer.frame.hash)
            command("FTFD", description)
            transfer.descriptionSent = true
        }
        let encoded = transfer.frame.encoded
        while pending.count < 32 && !transfer.budgets.isEmpty && transfer.offset < encoded.count {
            if transfer.budgets[0].count == 0 {
                transfer.budgets.removeFirst()
                continue
            }
            let offset = transfer.offset
            var end = min(encoded.count, offset + transfer.budgets[0].size)
            if end < encoded.count {
                if transfer.isMarker(at: end - 8) { end -= 8 }
                else if transfer.isMarker(at: end - 16) { end -= 16 }
            }
            let header = wordBytes(transfer.id) + wordBytes(end - offset)
            command("FTDa", header + Array(encoded[offset..<end]))
            transfer.offset = end
            transfer.budgets[0].count -= 1
        }
        uploadProgress = Double(transfer.offset) / Double(encoded.count)
    }

    private func finishUpload(_ message: String, complete: Bool = false) {
        let hadLock = transfer?.locked == true
        transfer = nil
        if hadLock { command("LOCK", [0, 0, 0, 0]) }
        uploadProgress = complete ? 1 : 0
        uploadMessage = message
    }

}

private final class StillTransfer {
    struct Budget { let size: Int; var count: Int }
    let id: Int
    let slot: Int
    let mode: Int
    let frame: StillFrame
    var locked = false
    var activity = Date()
    var descriptionSent = false
    var offset = 0
    var budgets: [Budget] = []

    init(id: Int, slot: Int, mode: Int, frame: StillFrame) {
        self.id = id
        self.slot = slot
        self.mode = mode
        self.frame = frame
    }

    func isMarker(at index: Int) -> Bool {
        frame.encoded[index..<(index + 8)].allSatisfy { $0 == 0xfe }
    }
}
