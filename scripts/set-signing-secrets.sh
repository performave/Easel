#!/bin/bash
# Gives the release workflow the certificate named in Local.xcconfig, by replacing the repository's
# three APPLE_ signing secrets. Run it yourself: macOS asks before the private key leaves the Keychain.
# Only that one certificate is sent, under a new random password. Neither is printed or saved here.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=${1:-performave/Easel}

name=$(sed -n 's/^CODE_SIGN_IDENTITY *= *//p' Local.xcconfig 2>/dev/null || true)
[ -n "$name" ] && [ "$name" != - ] || { echo "Local.xcconfig doesn't name a certificate." >&2; exit 1; }
security find-identity -v -p codesigning | grep -Fq "\"$name\"" || { echo "'$name' isn't a working certificate in this keychain." >&2; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Sign in to GitHub first: gh auth login" >&2; exit 1; }

work=$(mktemp -d); trap 'rm -f "$work/export" "$work/export.swift"; rmdir "$work"' EXIT
cat > "$work/export.swift" <<'S'
import Foundation
import Security
func stop(_ why: String) -> Never { FileHandle.standardError.write(Data((why + "\n").utf8)); exit(1) }
let name = CommandLine.arguments[1], password = readLine() ?? ""
var found: CFTypeRef?
let ask: [CFString: Any] = [kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true]
guard !password.isEmpty, SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let all = found as? [SecIdentity] else { stop("No certificates found.") }
let mine = all.filter { i in var c: SecCertificate?, n: CFString?; SecIdentityCopyCertificate(i, &c); if let c { SecCertificateCopyCommonName(c, &n) }; return n as String? == name }
guard mine.count == 1 else { stop("Expected one certificate called \(name), found \(mine.count).") }
var how = SecItemImportExportKeyParameters(), out: CFData?
how.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION); how.passphrase = Unmanaged.passRetained(password as CFString)
let status = SecItemExport(mine[0], .formatPKCS12, [], &how, &out)
guard status == errSecSuccess, let out else { stop("The Keychain didn't hand it over: \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")") }
print((out as Data).base64EncodedString())
S
swiftc "$work/export.swift" -o "$work/export"

password=$(openssl rand -hex 24)
echo "macOS will ask to export the key. Enter your Mac password and choose Allow."
certificate=$("$work/export" "$name" <<<"$password")
gh secret set APPLE_CERTIFICATE --repo "$repo" <<<"$certificate"
gh secret set APPLE_CERTIFICATE_PASSWORD --repo "$repo" < <(printf %s "$password")
gh secret set APPLE_SIGNING_IDENTITY --repo "$repo" < <(printf %s "$name")
echo "Done. $repo now signs releases as $name."
