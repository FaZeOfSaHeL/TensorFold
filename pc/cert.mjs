import { randomBytes, X509Certificate } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { join } from 'node:path'

// A fresh certificate for this run. No files, certificate-store changes or trust prompts.
export function certificate(host) {
  const script = [
    "$ErrorActionPreference = 'Stop'",
    "$rsa = [Security.Cryptography.RSA]::Create(2048)",
    "$req = [Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=TensorFold PC', $rsa, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)",
    "$san = [Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()",
    "$san.AddIpAddress([Net.IPAddress]::Parse($env:TF_IP))",
    "$req.CertificateExtensions.Add($san.Build())",
    "$oids = [Security.Cryptography.OidCollection]::new()",
    "$null = $oids.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.1'))",
    "$req.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($oids, $false))",
    "$cert = $req.CreateSelfSigned([DateTimeOffset]::UtcNow.AddMinutes(-10), [DateTimeOffset]::UtcNow.AddDays(7))",
    "[Convert]::ToBase64String($cert.RawData)",
    "[Convert]::ToBase64String($cert.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx, $env:TF_KEY))",
    "$cert.Dispose()",
    "$rsa.Dispose()"
  ].join('; ')
  const passphrase = randomBytes(32).toString('hex')
  const shell = join(process.env.SystemRoot, 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe')
  const [der, pfx] = execFileSync(shell, ['-NoProfile', '-NonInteractive', '-Command', script], {
    windowsHide: true, env: { ...process.env, TF_IP: host, TF_KEY: passphrase }, encoding: 'ascii'
  }).trim().split(/\r?\n/)
  const cert = new X509Certificate(Buffer.from(der, 'base64'))
  const pin = cert.fingerprint256.replaceAll(':', '').toLowerCase()
  return { cert, pin, tls: { pfx: Buffer.from(pfx, 'base64'), passphrase, minVersion: 'TLSv1.2' } }
}
