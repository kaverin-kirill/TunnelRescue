import Foundation
@main struct RecoveryEndpointTests {
    static func main() {
        let source = "[Interface]\nPrivateKey = <test private>\n[Peer] # first\nEndpoint = example.test:1234\nPublicKey = peer-one\nPresharedKey = <test PSK>\n[Peer]\nPublicKey = peer-two\nEndpoint = other.test:1234\n"
        let result = RecoveryEndpointConfig.replacing(in: source, endpoints: ["peer-one": "198.51.100.1:1234", "peer-two": "[2001:db8::1]:1234"])
        precondition(result.contains("Endpoint = 198.51.100.1:1234"))
        precondition(result.contains("Endpoint = [2001:db8::1]:1234"))
        precondition(!result.contains("example.test") && !result.contains("other.test"))
        precondition(result.contains("PrivateKey = <test private>") && result.contains("PresharedKey = <test PSK>"))
        precondition(RecoveryEndpointConfig.replacing(in: source, endpoints: [:]) == source)
        print("PASS: all live peer endpoints freeze without changing keys, comments or source config")
    }
}
