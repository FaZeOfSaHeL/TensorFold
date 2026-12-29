#!/bin/bash
# Run on macOS with Xcode. Test the iOS delegate against a temporary loopback identity.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -f "$tmp"/{config,key,cert,pin.swift}; rmdir "$tmp"' EXIT
cat > "$tmp/config" <<'EOF'
[req]
prompt = no
distinguished_name = dn
x509_extensions = extensions
[dn]
CN = TensorFold PC
[extensions]
subjectAltName = IP:127.0.0.1
extendedKeyUsage = serverAuth
EOF
openssl req -config "$tmp/config" -x509 -newkey rsa:2048 -nodes -days 1 -sha256 \
  -keyout "$tmp/key" -outform DER -out "$tmp/cert"
printf '%s\n' 'import Security' 'import Foundation' 'import CryptoKit' > "$tmp/pin.swift"
awk '/^private final class PCTrust:/{keep=1} /^@MainActor/{keep=0} keep' \
  ../app/TensorFoldQwen4/PCConnection.swift >> "$tmp/pin.swift"
cat >> "$tmp/pin.swift" <<'EOF'
let der = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let leaf = SecCertificateCreateWithData(nil, der as CFData)!
let fingerprint = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
func evaluate(host: String, pin: String) -> Bool {
    var trust: SecTrust?
    let policy = SecPolicyCreateSSL(true, host as CFString)
    precondition(SecTrustCreateWithCertificates(leaf, policy, &trust) == errSecSuccess)
    return PCTrust(host: host, pin: pin).accepts(trust!)
}
precondition(evaluate(host: "127.0.0.1", pin: fingerprint))
precondition(!evaluate(host: "127.0.0.2", pin: fingerprint))
precondition(!evaluate(host: "127.0.0.1", pin: String(repeating: "0", count: 64)))
print("OK: Apple Security certificate, IP and pin validation")
EOF
xcrun --sdk macosx swift -sdk "$(xcrun --sdk macosx --show-sdk-path)" "$tmp/pin.swift" "$tmp/cert"
