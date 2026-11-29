import SwiftUI
import Network

final class Session: ObservableObject {
    @Published var mixer = Mixer()
    @Published private(set) var status = "Disconnected"
    var ready: Bool { status == "Connected" }
    var canDisconnect: Bool { link != nil }
    private var link: NWConnection?
    private var remoteID: Int?, last = 0, next = 1
    private var established = false
    private var seen = Date(), timer: Timer?
    private struct Sent { var bytes: Bytes; var time: Date; var tries: Int }
    private var pending: [Int: Sent] = [:]

    func close(_ reason: String = "Disconnected") {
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
        guard !host.isEmpty else { close(); return }
        connect(to: .hostPort(host: NWEndpoint.Host(host), port: 9910))
    }

    func connect(to endpoint: NWEndpoint) {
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
        guard ready, tag.utf8.count == 4, pending.count < 64 else { return }
        let id = next
        next = (id + 1) % 32768
        var p = frame(1, size: 20 + payload.count)
        p.replaceSubrange(10..<12, with: wordBytes(id))
        p += wordBytes(8 + payload.count) + [0,0] + Array(tag.utf8) + payload
        pending[id] = Sent(bytes: p, time: Date(), tries: 0)
        send(p)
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
            mixer.read(tag, Array(p[(index + 8)..<(index + size)]))
            if tag == "InCm" { status = "Connected" }
            index += size
        }
        last = id
        ack()
    }
}
