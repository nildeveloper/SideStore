import Foundation
import CoreData
import SideSign

/// Reconcile the stored expiry dates from device-installed profiles, without signing
/// or installing anything. A profile match is not a runtime signature verification.
enum InstalledProfileExpirySync {
    static func synchronizeIfAvailable() async {
        #if !targetEnvironment(simulator)
        guard !Task.isCancelled, !AppManager.shared.isActivelyManagingAnyApp,
              case .success(true) = await isMinimuxerReady() else { return }

        do {
            let udid = try await safeFetchUDID(forceLive: true)
            let fileManager = FileManager.default
            let directory = fileManager.temporaryDirectory
                .appendingPathComponent("profile-expiry-" + UUID().uuidString, isDirectory: true)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? fileManager.removeItem(at: directory) }

            let path = try await safeDumpProfiles(directory.path, mode: .raw)
            guard !path.isEmpty else { return }
            let dump = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            guard dump.path == directory.standardizedFileURL.path ||
                  dump.path.hasPrefix(directory.standardizedFileURL.path + "/") else { return }
            let files = try fileManager.contentsOfDirectory(at: dump, includingPropertiesForKeys: nil)
            let profiles = try files.filter { $0.pathExtension.lowercased() == "mobileprovision" }
                .map { try ALTProvisioningProfile(url: $0) }
            guard !profiles.isEmpty, !Task.isCancelled,
                  !AppManager.shared.isActivelyManagingAnyApp else { return }

            let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
            let count = try await context.perform {
                // Do not overwrite changes from an install or refresh running concurrently.
                context.automaticallyMergesChangesFromParent = false
                context.mergePolicy = NSErrorMergePolicy
                guard !AppManager.shared.isActivelyManagingAnyApp else { return 0 }

                let records = Dictionary(grouping: profiles.map { record($0) }, by: { $0.bundleIdentifier })
                let apps = try context.fetch(InstalledApp.activeAppsFetchRequest())
                let now = Date()
                var updated = 0
                for app in apps {
                    if reconcile(app, profiles: records, udid: udid, now: now) {
                        updated += 1
                    }
                }

                guard !AppManager.shared.isActivelyManagingAnyApp else {
                    context.rollback()
                    return 0
                }
                if context.hasChanges { try context.save() }
                return updated
            }
            debugLog("[InstalledProfileExpirySync] Updated \(count) app records")
        } catch {
            // Source update checks must still succeed if the device query is unavailable.
            debugLog("[InstalledProfileExpirySync] Skipped: \(error.localizedDescription)")
        }
        #endif
    }

    private static func record(_ profile: ALTProvisioningProfile) -> InstalledProfileExpiryRecord {
        InstalledProfileExpiryRecord(
            uuid: profile.uuid,
            bundleIdentifier: profile.bundleIdentifier,
            teamIdentifier: profile.teamIdentifier,
            creationDate: profile.creationDate,
            expirationDate: profile.expirationDate,
            deviceIDs: profile.deviceIDs,
            entitlements: NSDictionary(dictionary: profile.entitlements.mapValues { $0 as Any }),
            isFree: profile.isFreeProvisioningProfile,
            certificates: profile.certificates.compactMap { certificate in
                guard let data = certificate.data else { return nil }
                return .init(serialNumber: certificate.serialNumber, data: data, expiresAt: certificate.expiryDate)
            }
        )
    }

    private static func reconcile(
        _ app: InstalledApp,
        profiles: [String: [InstalledProfileExpiryRecord]],
        udid: String,
        now: Date
    ) -> Bool {
        guard case .valid = app.certificateStatus,
              let serial = app.certificateSerialNumber else { return false }

        // SideStore itself has no resigned metadata cache; its embedded profiles
        // describe the identity of the executable, not the current system expiry.
        let ownBundle: ALTApplication?
        if app.bundleIdentifier == StoreApp.altstoreAppID {
            guard let bundle = ALTApplication(fileURL: Bundle.Info.activeBundleURL),
                  bundle.bundleIdentifier == app.resignedBundleIdentifier else { return false }
            ownBundle = bundle
        } else {
            ownBundle = nil
        }

        func reference(for component: any InstalledAppProtocol) -> ALTProvisioningProfile? {
            if let ownBundle {
                return ownBundle.allAppBundles.first {
                    $0.bundleIdentifier == component.resignedBundleIdentifier
                }?.provisioningProfile
            }
            return component.customProvisioningProfile
        }

        guard let mainReference = reference(for: app) else { return false }
        let team = app.team?.identifier ?? mainReference.teamIdentifier

        func match(_ component: any InstalledAppProtocol, reference: ALTProvisioningProfile) -> InstalledProfileExpiryRecord? {
            InstalledProfileExpiryMatcher.select(
                from: profiles[component.resignedBundleIdentifier] ?? [],
                reference: record(reference),
                bundleID: component.resignedBundleIdentifier,
                teamID: team,
                signingSerial: serial,
                deviceID: udid,
                now: now
            )
        }

        guard let main = match(app, reference: mainReference) else { return false }
        var extensions = [(InstalledExtension, InstalledProfileExpiryRecord)]()
        for ext in app.appExtensions {
            let candidate: InstalledProfileExpiryRecord
            if app.useMainProfile {
                candidate = main
            } else {
                guard let original = reference(for: ext),
                      let matched = match(ext, reference: original) else { return false }
                candidate = matched
            }
            guard candidate.creationDate >= ext.refreshedDate,
                  candidate.expirationDate >= ext.expirationDate else { return false }
            extensions.append((ext, candidate))
        }

        // The displayed app expiry cannot exceed its least-lived component.
        let expiry = extensions.reduce(main.expirationDate) { min($0, $1.1.expirationDate) }
        let refreshed = extensions.reduce(main.creationDate) { min($0, $1.1.creationDate) }
        guard expiry >= app.expirationDate, refreshed >= app.refreshedDate else { return false }
        let changed = expiry != app.expirationDate || refreshed != app.refreshedDate ||
            extensions.contains { $0.0.expirationDate != $0.1.expirationDate || $0.0.refreshedDate != $0.1.creationDate }
        guard changed else { return false }

        app.expirationDate = expiry
        app.refreshedDate = refreshed
        for (ext, profile) in extensions {
            ext.expirationDate = profile.expirationDate
            ext.refreshedDate = profile.creationDate
        }
        return true
    }
}
