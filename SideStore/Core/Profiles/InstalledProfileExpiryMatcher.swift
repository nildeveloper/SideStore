import Foundation

/// Match a device-installed profile against the identity recorded at signing time.
struct InstalledProfileExpiryRecord {
    struct Certificate {
        let serialNumber: String
        let data: Data
        let expiresAt: Date
    }

    let uuid: UUID
    let bundleIdentifier: String
    let teamIdentifier: String
    let creationDate: Date
    let expirationDate: Date
    let deviceIDs: [String]
    let entitlements: NSDictionary
    let isFree: Bool
    let certificates: [Certificate]
}

enum InstalledProfileExpiryMatcher {
    private static func serial(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if result.hasPrefix("0X") { result.removeFirst(2) }
        while result.hasPrefix("0") && result.count > 1 { result.removeFirst() }
        return result
    }

    static func select(
        from candidates: [InstalledProfileExpiryRecord],
        reference: InstalledProfileExpiryRecord,
        bundleID: String,
        teamID: String,
        signingSerial: String,
        signingData: Data,
        deviceID: String,
        now: Date
    ) -> InstalledProfileExpiryRecord? {
        let normalizedSerial = serial(signingSerial)
        guard !bundleID.isEmpty, !bundleID.contains("*"), !teamID.isEmpty,
              !deviceID.isEmpty, !normalizedSerial.isEmpty,
              reference.bundleIdentifier == bundleID, reference.teamIdentifier == teamID,
              reference.creationDate <= now,
              reference.deviceIDs.contains(where: { $0.caseInsensitiveCompare(deviceID) == .orderedSame }),
              let applicationID = reference.entitlements["application-identifier"] as? String,
              applicationID.hasSuffix("." + bundleID) else { return nil }

        let signingKeys = Set(reference.certificates.filter {
            serial($0.serialNumber) == normalizedSerial && !$0.data.isEmpty
        }.map { $0.data })
        // Bind the profile to the cached signer (or SideStore's running binary).
        guard signingKeys.count == 1, let signingCertificate = signingKeys.first,
              signingCertificate == signingData else { return nil }

        let matching = candidates.filter { candidate in
            candidate.bundleIdentifier == bundleID &&
            candidate.teamIdentifier == teamID &&
            candidate.isFree == reference.isFree &&
            candidate.creationDate >= reference.creationDate &&
            candidate.creationDate <= now &&
            candidate.expirationDate > now &&
            candidate.expirationDate > candidate.creationDate &&
            candidate.expirationDate >= reference.expirationDate &&
            candidate.deviceIDs.contains(where: { $0.caseInsensitiveCompare(deviceID) == .orderedSame }) &&
            candidate.entitlements.isEqual(reference.entitlements) &&
            candidate.certificates.contains {
                serial($0.serialNumber) == normalizedSerial &&
                $0.data == signingCertificate &&
                $0.expiresAt >= candidate.expirationDate
            }
        }
        guard let latest = matching.map({ $0.creationDate }).max() else { return nil }
        let newest = matching.filter { $0.creationDate == latest }
        // Historical profiles may coexist; an ambiguous newest profile is not evidence of renewal.
        guard newest.count == 1 else { return nil }
        return newest.first
    }
}
