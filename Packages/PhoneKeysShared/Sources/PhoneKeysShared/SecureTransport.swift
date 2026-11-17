import Foundation
import Network
import Security

/// Network parameters used by both apps: TCP (no Nagle delay, peer-to-peer
/// allowed) wrapped in TLS with a pre-shared key (TLS-PSK).
///
/// Only a device holding the same 256-bit key can complete the handshake, and
/// all traffic (including typed text) is encrypted and authenticated.
public enum SecureTransport {
    static let pskIdentity = "phonekeys-v1"

    // TLS 1.2 PSK cipher suites (RFC 5487). PSK suites are TLS 1.2 only.
    static let pskAES256GCM: UInt16 = 0x00A9   // TLS_PSK_WITH_AES_256_GCM_SHA384
    static let pskAES128GCM: UInt16 = 0x00A8   // TLS_PSK_WITH_AES_128_GCM_SHA256

    public static func parameters(psk: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let sec = tls.securityProtocolOptions

        let keyData = psk.withUnsafeBytes { DispatchData(bytes: $0) }
        let idData = Data(pskIdentity.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(sec, keyData as __DispatchData, idData as __DispatchData)

        for suite in [pskAES256GCM, pskAES128GCM] {
            if let s = tls_ciphersuite_t(rawValue: suite) {
                sec_protocol_options_append_tls_ciphersuite(sec, s)
            }
        }
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv12)

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true

        let params = NWParameters(tls: tls, tcp: tcp)
        params.includePeerToPeer = true
        return params
    }
}
