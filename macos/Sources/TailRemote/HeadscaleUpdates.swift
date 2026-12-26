import Foundation

/// This channel cannot point at an upstream binary or an unrelated GitHub repository.
enum HeadscaleUpdates {
    static let manifest = URL(string: "https://raw.githubusercontent.com/ihao/tailremote/ahao/updates/ahao.json")!

    static func version(_ base: String, build: String) -> String? {
        let parts = base.split(separator: ".", omittingEmptySubsequences: false).map(String.init) + [build]
        guard parts.count == 4,
            parts.allSatisfy({ digits in
                !digits.isEmpty && digits.utf8.allSatisfy { (48...57).contains($0) } && Int(digits) != nil
            })
        else { return nil }
        return parts.joined(separator: ".")
    }

    static func allows(_ release: UpdateRelease) -> Bool {
        let parts = release.version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4,
            version(parts.dropLast().joined(separator: "."), build: String(parts[3])) == release.version,
            release.sha256.utf8.count == 64,
            release.sha256.utf8.allSatisfy({
                (48...57).contains($0) || (97...102).contains($0)
            })
        else { return false }
        let expected =
            "https://github.com/ihao/tailremote/releases/download/ahao-v\(release.version)/TailRemote-Headscale-macOS.zip"
        return release.urls.count == 1 && release.urls[0].absoluteString == expected
    }

    static func requireDeveloperID(_ url: URL) throws {
        // A valid ad hoc signature is insufficient for installing network-delivered code.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        let requirement =
            "anchor apple generic and identifier \"\(HeadscaleSecrets.bundleID)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        process.arguments = ["--verify", "--strict", "-R=" + requirement, url.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "HeadscaleUpdates", code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "A Developer ID signed Headscale build is required for in-app installation."
                ])
        }
    }
}
