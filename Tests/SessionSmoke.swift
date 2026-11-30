import Foundation

// The companion Python fixture runs on loopback on the CI runner.
@main enum SessionSmoke {
    static func main() {
        verifyTransitionPackets()
        verifyDemoMode()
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
                precondition(session.mixer.sourceIDs(forBank: 0) == [2])
                precondition(session.mixer.sourceIDs(forBank: 1).isEmpty)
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
    private static func verifyDemoMode() {
        let session = Session()
        session.setDemoMode(true)
        precondition(session.demoMode && session.ready && !session.canDisconnect)
        session.connect("127.0.0.1")
        precondition(session.demoMode && !session.canDisconnect)
        session.command("CPvI", [0, 0, 0, 4])
        session.command("DCut", [0, 0, 0, 0])
        precondition(session.mixer.banks[0]?.program == 4)
        session.command("DAut", [0, 0, 0, 0])
        precondition(session.mixer.banks[0]?.autoTransitionActive == true)
        let deadline = Date().addingTimeInterval(2)
        while session.mixer.banks[0]?.autoTransitionActive == true && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        precondition(session.mixer.banks[0]?.program == 1)
        session.setDemoMode(false)
        precondition(!session.demoMode && !session.ready && session.mixer.banks.isEmpty)
        print("Offline demo Cut, Auto and exit passed")
    }

    private static func verifyTransitionPackets() {
        var mixer = Mixer()
        mixer.read("KeOn", [2, 3, 1])
        mixer.read("TrPr", [2, 1])
        mixer.read("TrSS", [2, 0, 1, 2, 0x11])
        mixer.read("TWpP", [2, 50])
        guard let bank = mixer.banks[2] else { fatalError("Missing M/E bank") }
        precondition(bank.keyOnAir[3] == true && bank.previewTransition && bank.layers == 0x11)
        precondition(bank.style == .wipe && bank.transitionRate == 50)
        let wipe = bank.rateCommand(bank: 2, frames: 60)
        precondition(wipe?.tag == "CTWp" && wipe?.payload.count == 20)
        precondition(wipe.map { Array($0.payload.prefix(4)) } == [0, 1, 2, 60])
        precondition(bank.rateCommand(bank: 2, frames: 251) == nil)

        mixer.read("TrSS", [2, 0, 1, 4, 1])
        mixer.read("TStP", [2] + Bytes(repeating: 0, count: 9) + [0, 5, 0, 45, 0, 20, 0, 5])
        guard let sting = mixer.banks[2] else { fatalError("Missing stinger settings") }
        precondition(sting.transitionRate == 50 && sting.rateRange?.lowerBound == 30)
        let updated = sting.rateCommand(bank: 2, frames: 65)
        precondition(updated?.tag == "CTSt" && updated?.payload.count == 20)
        precondition(updated?.payload.word(0) == 0x40 && updated?.payload.word(14) == 60)
        var moving = Bank()
        moving.rates[.mix] = 25
        moving.updatePosition(active: true, remainingFrames: 18, handle: 2800)
        precondition(moving.autoTransitionActive && moving.displayedPosition == 2800)
        moving.updatePosition(active: false, remainingFrames: 0, handle: 0)
        precondition(!moving.autoTransitionActive && moving.displayedPosition == 10000)
        moving.updatePosition(active: true, remainingFrames: 15, handle: 0)
        precondition(moving.displayedPosition == 6000)
        precondition(moving.protocolPosition(for: 6000) == 4000)
        moving.updatePosition(active: false, remainingFrames: 0, handle: 0)
        precondition(moving.displayedPosition == 0)
        moving.updatePosition(active: true, remainingFrames: 0, handle: 3000)
        moving.updatePosition(active: false, remainingFrames: 0, handle: 0)
        precondition(moving.displayedPosition == 0)
        print("Transition state, rate packets and T-Bar direction passed")
    }

}
