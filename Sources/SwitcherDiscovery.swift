import Combine
import Foundation
import Network

struct NearbySwitcher: Identifiable {
    let name: String
    let endpoint: NWEndpoint
    var id: NWEndpoint { endpoint }
}

final class SwitcherDiscovery: ObservableObject {
    @Published private(set) var switchers: [NearbySwitcher] = []
    @Published private(set) var status = "Looking for ATEM switchers…"
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        status = "Looking for ATEM switchers…"
        let search = NWBrowser(for: .bonjour(type: "_switcher_ctrl._udp", domain: nil), using: .udp)
        browser = search
        search.stateUpdateHandler = { [weak self, weak search] state in
            guard let self, let search, self.browser === search else { return }
            switch state {
            case .ready:
                self.status = "No ATEM switchers found on the local network."
            case .waiting, .failed:
                self.switchers = []
                self.status = "Discovery unavailable. Check Local Network access or enter an address below."
            default:
                break
            }
        }
        search.browseResultsChangedHandler = { [weak self, weak search] results, _ in
            guard let self, let search, self.browser === search else { return }
            self.switchers = results.compactMap { result -> NearbySwitcher? in
                guard case let .service(name, _, _, _) = result.endpoint else { return nil }
                return NearbySwitcher(name: name, endpoint: result.endpoint)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        search.start(queue: .main)
    }

    func stop() {
        let search = browser
        browser = nil
        search?.cancel()
        switchers = []
    }
}
