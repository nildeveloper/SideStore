import Foundation

let now = Date(timeIntervalSince1970: 1_000_000)
let bundle = "com.example.app"
let team = "TEAM"
let device = "TEST-DEVICE"
let signer = InstalledProfileExpiryRecord.Certificate(serialNumber: "001A", data: Data([1, 2, 3]), expiresAt: now.addingTimeInterval(100_000))
let otherSigner = InstalledProfileExpiryRecord.Certificate(serialNumber: "1A", data: Data([9]), expiresAt: now.addingTimeInterval(100_000))

func profile(created: TimeInterval = -200, expires: TimeInterval = 200,
             bundleID: String = bundle, teamID: String = team, devices: [String] = [device],
             certificate: InstalledProfileExpiryRecord.Certificate = signer,
             extraEntitlement: Bool = false) -> InstalledProfileExpiryRecord {
    .init(uuid: UUID(), bundleIdentifier: bundleID, teamIdentifier: teamID,
          creationDate: now.addingTimeInterval(created), expirationDate: now.addingTimeInterval(expires),
          deviceIDs: devices,
          entitlements: ["application-identifier": team + "." + bundle, "get-task-allow": true, "extra": extraEntitlement],
          isFree: true, certificates: [certificate])
}

let reference = profile()
let renewed = profile(created: -100, expires: 300)
func select(_ candidates: [InstalledProfileExpiryRecord], signingData: Data = signer.data,
            reference referenceProfile: InstalledProfileExpiryRecord = reference) -> UUID? {
    InstalledProfileExpiryMatcher.select(from: candidates, reference: referenceProfile, bundleID: bundle,
                                         teamID: team, signingSerial: "0x1a", signingData: signingData,
                                         deviceID: device.lowercased(),
                                         now: now)?.uuid
}

precondition(select([reference, renewed]) == renewed.uuid, "Select newer matching profile")
precondition(select([profile(bundleID: "com.other.app")]) == nil, "Wrong bundle")
precondition(select([profile(teamID: "OTHER")]) == nil, "Wrong team")
precondition(select([profile(devices: ["OTHER-DEVICE"])]) == nil, "Wrong device")
precondition(select([profile(certificate: otherSigner)]) == nil, "Same serial, different certificate")
precondition(select([profile(extraEntitlement: true)]) == nil, "Different entitlements")
precondition(select([profile(created: -300, expires: 400)]) == nil, "Older profile")
precondition(select([profile(expires: -1)]) == nil, "Expired profile")
precondition(select([profile(created: 1, expires: 400)]) == nil, "Future profile")
precondition(select([renewed, profile(created: -100, expires: 400)]) == nil, "Ambiguous newest profile")
precondition(select([renewed], signingData: otherSigner.data) == nil, "Actual signer differs despite the same serial")
precondition(select([renewed], signingData: Data()) == nil, "Missing actual signing certificate")
precondition(select([renewed], reference: profile(created: -1_000, expires: -500)) == renewed.uuid,
             "An expired cached profile can identify a valid external renewal")
print("Profile expiry matcher: 13 checks passed")
