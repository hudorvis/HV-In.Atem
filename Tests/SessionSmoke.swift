import Foundation

// The companion Python fixture runs on loopback on the CI runner.
@main enum SessionSmoke {
    static func main() {
        let session = Session()
        session.connect("127.0.0.1")
        var sent = false
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            guard session.ready else { continue }
            if !sent {
                precondition(session.mixer.name == "Fixture ATEM")
                precondition(session.mixer.inputs[2]?.name == "CAM2")
                precondition(session.mixer.banks[0]?.preview == 1)
                session.command("CPvI", [0,0,0,2])
                sent = true
            } else if session.mixer.banks[0]?.preview == 2 {
                session.close()
                precondition(!session.ready && session.mixer.banks.isEmpty)
                print("Handshake, ordered state, hardware feedback and disconnect passed")
                return
            }
        }
        fatalError("No switcher feedback: \(session.status)")
    }
}
