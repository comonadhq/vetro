import NetworkAdapters
import TransportCore

extension HostSessionController {
    func requireTunnelAddress(_ hostname: String) throws(NetworkAdapterError) {
        guard (try? TransportRoute.parse("cf://\(hostname)")) != nil else {
            lastError = HostErrorNotice(
                area: .tunnel,
                message: "This address isn’t correct. Use an address such as mac.example.com."
            )
            throw .connectionFailed("The Cloudflare tunnel address isn’t correct.")
        }
    }

    func requireTunnelToken(in text: String) throws(NetworkAdapterError) -> String {
        guard let token = cloudflareTunnelToken(in: text) else {
            lastError = HostErrorNotice(
                area: .tunnel,
                message: "This Tunnel Token isn’t correct. Copy it again from Cloudflare."
            )
            throw .connectionFailed("The Cloudflare tunnel token isn’t correct.")
        }
        return token
    }
}
