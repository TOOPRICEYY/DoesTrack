import Foundation
import SwiftUI
import UserNotifications

@MainActor
final class DoseStore: ObservableObject {
    @Published var medications: [Medication] = [] {
        didSet {
            markICloudDataChanged()
            save()
            scheduleNotificationRefresh()
        }
    }

    @Published var logs: [DoseLog] = [] {
        didSet {
            markICloudDataChanged()
            save()
            // Logged doses must stop reminding (and drop their follow-ups).
            scheduleNotificationRefresh()
        }
    }

    @Published var syncSettings = GitHubSyncSettings() {
        didSet { save() }
    }

    @Published var iCloudSyncSettings = ICloudSyncSettings() {
        didSet { save() }
    }

    @Published var healthMetrics = HealthMetricsSnapshot.empty {
        didSet { save() }
    }

    @Published var symptomCheckIns: [SymptomCheckIn] = [] {
        didSet {
            markICloudDataChanged()
            save()
            scheduleNotificationRefresh()
        }
    }

    @Published var supplements: [Supplement] = [] {
        didSet {
            markICloudDataChanged()
            save()
        }
    }

    @Published var supplementLogs: [SupplementLog] = [] {
        didSet {
            markICloudDataChanged()
            save()
        }
    }

    @Published var labResults: [LabResult] = [] {
        didSet {
            markICloudDataChanged()
            save()
        }
    }

    @Published var hydrationDays: [HydrationDay] = [] {
        didSet {
            markICloudDataChanged()
            save()
        }
    }

    @Published var cycles: [ProtocolCycle] = [] {
        didSet {
            markICloudDataChanged()
            save()
        }
    }

    @Published var reconPlans: [ReconPlan] = [] {
        didSet {
            markICloudDataChanged()
            save()
        }
    }

    @Published var chatMessages: [ChatMessage] = [] {
        didSet { save() }
    }

    @Published var batches: [MedicationBatch] = [] {
        didSet {
            markICloudDataChanged()
            save()
        }
    }

    @Published var syncTombstones: [SyncTombstone] = [] {
        didSet {
            markICloudDataChanged()
            save()
        }
    }

    @Published var storageError: String?
    /// Shown once at launch when the data file couldn't be read.
    @Published var loadFailure: String?
    private var isSavingBlocked = false
    @Published var notificationAuthorization: UNAuthorizationStatus = .notDetermined
    @Published var notificationPreviewSetting: UNShowPreviewsSetting = .always
    @Published var notificationPreferences = NotificationPreferences() {
        didSet {
            guard notificationPreferences != oldValue else { return }
            persistNotificationPreferences()
            scheduleNotificationRefresh()
        }
    }
    @Published var lastAutoSyncError: String?
    @Published var lastICloudSyncError: String?

    private let fileURL: URL
    private let calendar = Calendar.doseTrackCalendar
    private var isLoading = false
    private var hasPendingSave = false
    private var hasPendingNotificationRefresh = false
    private var notificationScheduleTask: Task<Void, Never>?
    var isICloudSyncInFlight = false
    var isApplyingICloudData = false
    private let notificationScheduler = NotificationScheduler()
    private static let markedAllReadKey = "doseTrackNotificationsMarkedAllAt"
    static let notificationPreferencesKey = "doseTrackNotificationPreferences"

    init(fileURL: URL? = nil) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        self.fileURL = fileURL ?? documents?.appendingPathComponent("doestrack-data.json") ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("doestrack-data.json")

        if ProcessInfo.processInfo.arguments.contains("-reset-for-ui-testing") {
            try? FileManager.default.removeItem(at: self.fileURL)
            UserDefaults.standard.removeObject(forKey: "doseTrackPinnedHomeCards")
            UserDefaults.standard.removeObject(forKey: HomeCardLayoutStore.storageKey)
            UserDefaults.standard.removeObject(forKey: Self.markedAllReadKey)
            UserDefaults.standard.removeObject(forKey: Self.hydrationGoalKey)
            UserDefaults.standard.removeObject(forKey: Self.notificationPreferencesKey)
            UserDefaults.standard.removeObject(forKey: ProfileStorage.nameKey)
            UserDefaults.standard.removeObject(forKey: ProfileStorage.appearanceKey)
            UserDefaults.standard.removeObject(forKey: ProfileStorage.unlockedAchievementsKey)
            UserDefaults.standard.removeObject(forKey: OnboardingStorage.completedKey)
            UserDefaults.standard.removeObject(forKey: OnboardingStorage.checklistDismissedKey)
        }

        notificationPreferences = Self.loadNotificationPreferences()
        load()
        resumeExpiredPauses()
    }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let database = try decoder.decode(DoseDatabase.self, from: data)
            medications = database.medications.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            logs = database.logs.sorted { $0.scheduledAt > $1.scheduledAt }
            syncSettings = database.syncSettings
            iCloudSyncSettings = database.iCloudSyncSettings
            healthMetrics = database.healthMetrics
            symptomCheckIns = database.symptomCheckIns.sorted { $0.createdAt > $1.createdAt }
            supplements = database.supplements.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            supplementLogs = database.supplementLogs
            labResults = database.labResults.sorted { $0.sampledAt > $1.sampledAt }
            hydrationDays = database.hydrationDays
            cycles = database.cycles
            reconPlans = database.reconPlans.sorted { $0.createdAt > $1.createdAt }
            chatMessages = database.chatMessages.sorted { $0.createdAt < $1.createdAt }
            batches = database.batches.sorted { $0.purchaseDate > $1.purchaseDate }
            syncTombstones = database.syncTombstones
            storageError = nil
        } catch {
            preserveUnreadableFile(error)
        }
    }

    /// The next save would replace a file we couldn't read, so set it aside
    /// first. If that fails, saving stays off for this launch.
    private func preserveUnreadableFile(_ error: Error) {
        let stamp = Int(Date().timeIntervalSince1970)
        let copy = fileURL.deletingPathExtension().appendingPathExtension("unreadable-\(stamp).json")
        do {
            try FileManager.default.copyItem(at: fileURL, to: copy)
            loadFailure = "DoesTrack couldn't read your saved data, so it started empty. The original was kept as \(copy.lastPathComponent)."
        } catch {
            isSavingBlocked = true
            loadFailure = "DoesTrack couldn't read your saved data and couldn't make a copy of it. To protect it, changes won't be saved. Free up some storage and reopen the app."
        }
        storageError = "Unable to load DoesTrack data: \(error.localizedDescription)"
    }

    /// Coalesces bursts of property mutations (e.g. one dose log touching
    /// logs + medications) into a single file write on the next runloop turn.
    func save() {
        guard !isLoading, !hasPendingSave else { return }

        hasPendingSave = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.hasPendingSave = false
            self.persistNow()
        }
    }

    private func markICloudDataChanged() {
        guard !isLoading, !isApplyingICloudData, iCloudSyncSettings.isEnabled else { return }
        var settings = iCloudSyncSettings
        settings.lastLocalChangeAt = Date()
        iCloudSyncSettings = settings
    }

    func persistNow() {
        guard !isSavingBlocked else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let database = DoseDatabase(
                medications: medications,
                logs: logs,
                syncSettings: syncSettings,
                iCloudSyncSettings: iCloudSyncSettings,
                healthMetrics: healthMetrics,
                symptomCheckIns: symptomCheckIns,
                supplements: supplements,
                supplementLogs: supplementLogs,
                labResults: labResults,
                hydrationDays: hydrationDays,
                cycles: cycles,
                reconPlans: reconPlans,
                chatMessages: chatMessages,
                batches: batches,
                syncTombstones: syncTombstones
            )
            let data = try encoder.encode(database)
            try data.write(to: fileURL, options: [.atomic])
            storageError = nil
        } catch {
            storageError = "Unable to save DoesTrack data: \(error.localizedDescription)"
        }
    }

    func addMedication(_ medication: Medication) {
        medications.append(medication)
        sortMedications()
    }

    func addProtocolTemplate(_ template: ProtocolTemplate) {
        medications.append(contentsOf: template.medications.map { medication in
            var copy = medication
            copy.id = UUID()
            copy.createdAt = Date()
            copy.updatedAt = Date()
            copy.schedules = copy.schedules.map { schedule in
                var updated = schedule
                updated.id = UUID()
                updated.startDate = Date()
                return updated
            }
            return copy
        })
        sortMedications()
    }

    func updateMedication(_ medication: Medication) {
        guard let index = medications.firstIndex(where: { $0.id == medication.id }) else {
            addMedication(medication)
            return
        }

        var updated = medication
        updated.updatedAt = Date()
        medications[index] = updated
        sortMedications()
    }

    func deleteMedications(at offsets: IndexSet) {
        let visible = medications.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        removeMedications(withIDs: Set(offsets.map { visible[$0].id }))
    }

    func deleteMedication(_ medication: Medication) {
        removeMedications(withIDs: [medication.id])
    }

    func deleteStack(named stackName: String) {
        removeMedications(withIDs: Set(medications.filter { $0.stackName == stackName }.map(\.id)))
        if let cycle = cycle(forStack: stackName) {
            deleteCycle(cycle)
        }
    }

    /// Deletes medications along with everything that only makes sense
    /// attached to them (logs and batches), tombstoning each for sync.
    private func removeMedications(withIDs ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        recordSyncTombstones(recordType: "medication", recordIDs: Array(ids))
        recordSyncTombstones(recordType: "doseLog", recordIDs: logs.filter { ids.contains($0.medicationID) }.map(\.id))
        recordSyncTombstones(recordType: "batch", recordIDs: batches.filter { ids.contains($0.medicationID) }.map(\.id))
        medications.removeAll { ids.contains($0.id) }
        logs.removeAll { ids.contains($0.medicationID) }
        batches.removeAll { ids.contains($0.medicationID) }
    }

    func setMedicationActive(_ medication: Medication, isActive: Bool) {
        var updated = medication
        updated.setActive(isActive)
        updateMedication(updated)
    }

    func pauseMedication(_ medication: Medication, until resumeDate: Date?) {
        var updated = medication
        updated.setActive(false, until: resumeDate)
        updateMedication(updated)
    }

    /// Reactivates any medication whose "Pause for X days" window has elapsed.
    func resumeExpiredPauses(reference: Date = Date()) {
        let expired = medications.contains { !$0.isActive && ($0.pausedUntil.map { $0 <= reference } ?? false) }
        guard expired else { return }

        medications = medications.map { medication in
            guard !medication.isActive, let until = medication.pausedUntil, until <= reference else {
                return medication
            }
            var updated = medication
            // updatedAt stays put: every device works this out for itself, and
            // it must not beat an edit made on another device.
            updated.setActive(true, at: until)
            return updated
        }
    }

    func setStack(named stackName: String, isActive: Bool) {
        medications = medications.map { medication in
            guard medication.stackName == stackName else { return medication }
            var updated = medication
            updated.setActive(isActive)
            updated.updatedAt = Date()
            return updated
        }
        sortMedications()
    }

    func protocolStacks(includeInactive: Bool = true) -> [ProtocolStack] {
        let visibleMedications = includeInactive ? medications : medications.filter(\.isActive)
        let grouped = Dictionary(grouping: visibleMedications, by: \.stackName)
        return grouped.map { name, medications in
            ProtocolStack(
                name: name,
                medications: medications.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            )
        }
        .sorted { lhs, rhs in
            if lhs.isActive == rhs.isActive {
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
            return lhs.isActive && !rhs.isActive
        }
    }

    func upsertProtocol(named stackName: String, medications draftMedications: [Medication], replacing oldStackName: String? = nil) {
        if let oldStackName {
            let oldIDs = medications.filter { $0.stackName == oldStackName }.map(\.id)
            let newIDs = Set(draftMedications.map(\.id))
            let removedIDs = oldIDs.filter { !newIDs.contains($0) }
            removeMedications(withIDs: Set(removedIDs))
            medications.removeAll { oldIDs.contains($0.id) }

            if oldStackName != stackName, var cycle = cycle(forStack: oldStackName) {
                cycle.stackName = stackName
                upsertCycle(cycle)
            }
        }

        let normalized = draftMedications.map { medication in
            var updated = medication
            updated.protocolName = stackName
            updated.updatedAt = Date()
            return updated
        }

        for medication in normalized {
            if let index = medications.firstIndex(where: { $0.id == medication.id }) {
                medications[index] = medication
            } else {
                medications.append(medication)
            }
        }

        sortMedications()
    }

    func scheduledDoses(on date: Date) -> [ScheduledDose] {
        medications
            .flatMap { medication in
                let isPaused = medication.isPaused(on: date)
                return medication.schedules.compactMap { schedule -> ScheduledDose? in
                    guard schedule.occurs(on: date, calendar: calendar),
                          let scheduledAt = calendar.dateBySettingTime(hour: schedule.hour, minute: schedule.minute, on: date)
                    else {
                        return nil
                    }

                    let log = logForDose(medicationID: medication.id, scheduleID: schedule.id, scheduledAt: scheduledAt)
                    // Nothing is due during a pause, but a dose that was
                    // logged still shows.
                    if isPaused && log == nil { return nil }
                    return ScheduledDose(
                        id: "\(medication.id.uuidString)-\(schedule.id.uuidString)-\(Int(scheduledAt.timeIntervalSince1970))",
                        medication: medication,
                        schedule: schedule,
                        scheduledAt: scheduledAt,
                        log: log
                    )
                }
            }
            .sorted { lhs, rhs in
                if lhs.scheduledAt == rhs.scheduledAt {
                    return lhs.medication.name.localizedCaseInsensitiveCompare(rhs.medication.name) == .orderedAscending
                }
                return lhs.scheduledAt < rhs.scheduledAt
            }
    }

    /// The dose to act on next: today's earliest unlogged dose, even when its
    /// time has already passed, otherwise the next unlogged upcoming dose.
    func nextScheduledDose(after date: Date = Date()) -> ScheduledDose? {
        let start = date.startOfDay
        return scheduledDoses(from: start, through: start.addingDays(60)).first { $0.log == nil }
    }

    /// An unlogged scheduled dose of this medication on the given day, if any.
    func openScheduledDose(for medicationID: UUID, on date: Date) -> ScheduledDose? {
        scheduledDoses(on: date).first { $0.medication.id == medicationID && $0.log == nil }
    }

    func upcomingDoses(after date: Date = Date(), daysAhead: Int = 60, limit: Int = 20) -> [ScheduledDose] {
        let start = date.startOfDay
        let end = start.addingDays(daysAhead)
        return scheduledDoses(from: start, through: end)
            .filter { $0.scheduledAt >= date }
            .prefix(limit)
            .map { $0 }
    }

    func scheduledDoseDates(inMonthContaining date: Date) -> Set<Int> {
        let components = calendar.dateComponents([.year, .month], from: date)
        guard let monthStart = calendar.date(from: components),
              let range = calendar.range(of: .day, in: .month, for: monthStart)
        else {
            return []
        }

        return Set(range.compactMap { day -> Int? in
            guard let date = calendar.date(byAdding: .day, value: day - 1, to: monthStart) else { return nil }
            return scheduledDoses(on: date).isEmpty ? nil : day
        })
    }

    func record(
        _ scheduledDose: ScheduledDose,
        status: DoseLogStatus,
        amount: Double? = nil,
        takenAt: Date = Date(),
        notes: String = "",
        method: String? = nil,
        site: String? = nil,
        painLevel: Int? = nil,
        siteReaction: String? = nil,
        skipReason: String? = nil,
        batchID: UUID? = nil,
        volumeMl: Double? = nil
    ) {
        let previousLog = logForDose(
            medicationID: scheduledDose.medication.id,
            scheduleID: scheduledDose.schedule.id,
            scheduledAt: scheduledDose.scheduledAt
        )

        let loggedAmount = amount ?? scheduledDose.schedule.amount
        let administered = status == .taken || status == .wasted
        let log = DoseLog(
            id: previousLog?.id ?? UUID(),
            medicationID: scheduledDose.medication.id,
            scheduleID: scheduledDose.schedule.id,
            scheduledAt: scheduledDose.scheduledAt,
            takenAt: administered ? takenAt : nil,
            status: status,
            amount: loggedAmount,
            notes: notes,
            method: administered ? method : nil,
            site: administered ? site : nil,
            painLevel: administered ? painLevel : nil,
            siteReaction: administered ? siteReaction : nil,
            skipReason: status == .skipped ? skipReason : nil,
            batchID: administered ? batchID : nil,
            volumeMl: administered ? volumeMl : nil
        )

        upsertLog(log)
        reconcileBatch(
            previousLog: previousLog,
            newBatchID: administered ? batchID : nil,
            newAmount: loggedAmount,
            newStatus: status
        )

        // Legacy inventory counters only apply when no batch is involved.
        if batchID == nil && previousLog?.batchID == nil {
            reconcileInventory(
                medicationID: scheduledDose.medication.id,
                oldAmount: previousLog?.amount,
                newAmount: loggedAmount,
                oldStatus: previousLog?.status,
                newStatus: status
            )
        }
    }

    func recordManualDose(
        medicationID: UUID,
        amount: Double,
        notes: String,
        scheduledAt: Date = Date(),
        takenAt: Date = Date(),
        method: String? = nil,
        site: String? = nil,
        painLevel: Int? = nil,
        siteReaction: String? = nil,
        batchID: UUID? = nil,
        volumeMl: Double? = nil,
        fulfillsOpenSchedule: Bool = false
    ) {
        // A dose logged off-schedule on a day that still has an open slot for
        // the same medication is that day's dose, not an extra one.
        if fulfillsOpenSchedule, let open = openScheduledDose(for: medicationID, on: takenAt) {
            record(
                open,
                status: .taken,
                amount: amount,
                takenAt: takenAt,
                notes: notes,
                method: method,
                site: site,
                painLevel: painLevel,
                siteReaction: siteReaction,
                batchID: batchID,
                volumeMl: volumeMl
            )
            return
        }

        let log = DoseLog(
            medicationID: medicationID,
            scheduleID: nil,
            scheduledAt: scheduledAt,
            takenAt: takenAt,
            status: .taken,
            amount: amount,
            notes: notes,
            method: method,
            site: site,
            painLevel: painLevel,
            siteReaction: siteReaction,
            batchID: batchID,
            volumeMl: volumeMl
        )
        upsertLog(log)
        reconcileBatch(previousLog: nil, newBatchID: batchID, newAmount: amount, newStatus: .taken)
        if batchID == nil {
            reconcileInventory(medicationID: medicationID, oldAmount: nil, newAmount: amount, oldStatus: nil, newStatus: .taken)
        }
    }

    func recordWastedDose(medicationID: UUID, amount: Double, occurredAt: Date = Date(), notes: String = "", batchID: UUID? = nil, volumeMl: Double? = nil) {
        let log = DoseLog(
            medicationID: medicationID,
            scheduleID: nil,
            scheduledAt: occurredAt,
            takenAt: occurredAt,
            status: .wasted,
            amount: amount,
            notes: notes,
            batchID: batchID,
            volumeMl: volumeMl
        )
        upsertLog(log)
        reconcileBatch(previousLog: nil, newBatchID: batchID, newAmount: amount, newStatus: .wasted)
        if batchID == nil {
            reconcileInventory(medicationID: medicationID, oldAmount: nil, newAmount: amount, oldStatus: nil, newStatus: .wasted)
        }
    }

    /// Replaces an existing log in place, refunding the old batch/inventory
    /// draw and applying the new one.
    func updateLog(_ updated: DoseLog) {
        guard let index = logs.firstIndex(where: { $0.id == updated.id }) else { return }

        let previous = logs[index]
        logs[index] = updated
        logs[index].updatedAt = Date()
        logs.sort { $0.scheduledAt > $1.scheduledAt }

        reconcileBatch(
            previousLog: previous,
            newBatchID: updated.status.deductsInventory ? updated.batchID : nil,
            newAmount: updated.amount,
            newStatus: updated.status
        )
        if previous.batchID == nil && updated.batchID == nil {
            reconcileInventory(
                medicationID: updated.medicationID,
                oldAmount: previous.amount,
                newAmount: updated.amount,
                oldStatus: previous.status,
                newStatus: updated.status
            )
        }
    }

    /// Removes a log entirely and refunds whatever it had drawn.
    func deleteLog(_ log: DoseLog) {
        recordSyncTombstone(recordType: "doseLog", recordID: log.id)
        logs.removeAll { $0.id == log.id }

        reconcileBatch(previousLog: log, newBatchID: nil, newAmount: 0, newStatus: .skipped)
        if log.batchID == nil {
            reconcileInventory(
                medicationID: log.medicationID,
                oldAmount: log.amount,
                newAmount: 0,
                oldStatus: log.status,
                newStatus: .skipped
            )
        }
    }

    func logs(on date: Date) -> [DoseLog] {
        logs
            .filter { $0.scheduledAt.isSameDay(as: date) }
            .sorted { $0.scheduledAt > $1.scheduledAt }
    }

    /// Logs for the day that no scheduled dose shows: unscheduled ones, and
    /// any whose schedule has since been changed.
    func looseLogs(on date: Date) -> [DoseLog] {
        let shown = Set(scheduledDoses(on: date).compactMap { $0.log?.id })
        return logs(on: date).filter { !shown.contains($0.id) }
    }

    func medication(for id: UUID) -> Medication? {
        medications.first { $0.id == id }
    }

    func exportBackup() -> DoseBackup {
        DoseBackup(
            schemaVersion: DoseBackup.currentSchemaVersion,
            exportedAt: Date(),
            medications: medications,
            logs: logs,
            symptomCheckIns: symptomCheckIns,
            supplements: supplements,
            supplementLogs: supplementLogs,
            labResults: labResults,
            hydrationDays: hydrationDays,
            cycles: cycles,
            reconPlans: reconPlans,
            batches: batches,
            syncTombstones: syncTombstones
        )
    }

    func replaceData(with backup: DoseBackup) {
        medications = backup.medications.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        logs = backup.logs.sorted { $0.scheduledAt > $1.scheduledAt }
        symptomCheckIns = backup.symptomCheckIns.sorted { $0.createdAt > $1.createdAt }
        supplements = backup.supplements.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        supplementLogs = backup.supplementLogs
        labResults = backup.labResults.sorted { $0.sampledAt > $1.sampledAt }
        hydrationDays = backup.hydrationDays
        cycles = backup.cycles
        reconPlans = backup.reconPlans.sorted { $0.createdAt > $1.createdAt }
        batches = backup.batches.sorted { $0.purchaseDate > $1.purchaseDate }
        syncTombstones = backup.syncTombstones
    }

    func updateHealthMetrics(_ snapshot: HealthMetricsSnapshot) {
        healthMetrics = snapshot
    }

    func recordSymptomCheckIn(_ checkIn: SymptomCheckIn) {
        if let index = symptomCheckIns.firstIndex(where: { $0.id == checkIn.id }) {
            symptomCheckIns[index] = checkIn
        } else {
            symptomCheckIns.append(checkIn)
        }
        symptomCheckIns.sort { $0.createdAt > $1.createdAt }
    }

    var latestSymptomCheckIn: SymptomCheckIn? {
        symptomCheckIns.max { $0.createdAt < $1.createdAt }
    }

    func mergeBackup(_ backup: DoseBackup, preferRemote: Bool = false) {
        let tombstones = Self.mergeTombstones(local: syncTombstones, remote: backup.syncTombstones)
        syncTombstones = tombstones

        var medicationByID = Dictionary(uniqueKeysWithValues: medications
            .filter { !Self.isDeleted(recordType: "medication", recordID: $0.id, tombstones: tombstones) }
            .map { ($0.id, $0) })
        for remoteMedication in backup.medications where !Self.isDeleted(recordType: "medication", recordID: remoteMedication.id, tombstones: tombstones) {
            guard let local = medicationByID[remoteMedication.id] else {
                medicationByID[remoteMedication.id] = remoteMedication
                continue
            }
            // Edits carry updatedAt, so the newest copy wins regardless of
            // which side synced first; ties fall back to preferRemote.
            if remoteMedication.updatedAt > local.updatedAt || (preferRemote && remoteMedication.updatedAt == local.updatedAt) {
                medicationByID[remoteMedication.id] = remoteMedication
            }
            // Stock changes with every dose, so it has its own edit time.
            if Self.prefersRemote(remoteMedication.inventory.updatedAt, over: local.inventory.updatedAt, preferRemote: preferRemote) {
                medicationByID[remoteMedication.id]?.inventory = remoteMedication.inventory
            } else {
                medicationByID[remoteMedication.id]?.inventory = local.inventory
            }
        }

        var logByID = Dictionary(uniqueKeysWithValues: logs
            .filter {
                !Self.isDeleted(recordType: "doseLog", recordID: $0.id, tombstones: tombstones) &&
                    !Self.isDeleted(recordType: "medication", recordID: $0.medicationID, tombstones: tombstones)
            }
            .map { ($0.id, $0) })
        for remoteLog in backup.logs
        where !Self.isDeleted(recordType: "doseLog", recordID: remoteLog.id, tombstones: tombstones) &&
            !Self.isDeleted(recordType: "medication", recordID: remoteLog.medicationID, tombstones: tombstones) {
            if Self.prefersRemote(remoteLog.updatedAt, over: logByID[remoteLog.id]?.updatedAt, preferRemote: preferRemote) || logByID[remoteLog.id] == nil {
                logByID[remoteLog.id] = remoteLog
            }
        }

        var checkInByID = Dictionary(uniqueKeysWithValues: symptomCheckIns
            .filter { !Self.isDeleted(recordType: "symptomCheckIn", recordID: $0.id, tombstones: tombstones) }
            .map { ($0.id, $0) })
        for remoteCheckIn in backup.symptomCheckIns where !Self.isDeleted(recordType: "symptomCheckIn", recordID: remoteCheckIn.id, tombstones: tombstones) {
            if preferRemote || checkInByID[remoteCheckIn.id] == nil {
                checkInByID[remoteCheckIn.id] = remoteCheckIn
            }
        }

        medications = medicationByID.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        logs = logByID.values.sorted { $0.scheduledAt > $1.scheduledAt }
        symptomCheckIns = checkInByID.values.sorted { $0.createdAt > $1.createdAt }
        supplements = Self.mergeByID(local: supplements.filter { !Self.isDeleted(recordType: "supplement", recordID: $0.id, tombstones: tombstones) }, remote: backup.supplements.filter { !Self.isDeleted(recordType: "supplement", recordID: $0.id, tombstones: tombstones) }, preferRemote: preferRemote)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        supplementLogs = Self.mergeByID(local: supplementLogs.filter {
            !Self.isDeleted(recordType: "supplementLog", recordID: $0.id, tombstones: tombstones) &&
                !Self.isDeleted(recordType: "supplement", recordID: $0.supplementID, tombstones: tombstones)
        }, remote: backup.supplementLogs.filter {
            !Self.isDeleted(recordType: "supplementLog", recordID: $0.id, tombstones: tombstones) &&
                !Self.isDeleted(recordType: "supplement", recordID: $0.supplementID, tombstones: tombstones)
        }, preferRemote: preferRemote)
        labResults = Self.mergeByID(local: labResults.filter { !Self.isDeleted(recordType: "labResult", recordID: $0.id, tombstones: tombstones) }, remote: backup.labResults.filter { !Self.isDeleted(recordType: "labResult", recordID: $0.id, tombstones: tombstones) }, preferRemote: preferRemote)
            .sorted { $0.sampledAt > $1.sampledAt }
        cycles = Self.mergeByID(local: cycles.filter { !Self.isDeleted(recordType: "protocolCycle", recordID: $0.id, tombstones: tombstones) }, remote: backup.cycles.filter { !Self.isDeleted(recordType: "protocolCycle", recordID: $0.id, tombstones: tombstones) }, preferRemote: preferRemote)
        reconPlans = Self.mergeByID(local: reconPlans.filter { !Self.isDeleted(recordType: "reconPlan", recordID: $0.id, tombstones: tombstones) }, remote: backup.reconPlans.filter { !Self.isDeleted(recordType: "reconPlan", recordID: $0.id, tombstones: tombstones) }, preferRemote: preferRemote)
            .sorted { $0.createdAt > $1.createdAt }
        hydrationDays = mergeHydration(remote: backup.hydrationDays)
        batches = Self.mergeNewest(local: batches.filter { !Self.isDeleted(recordType: "batch", recordID: $0.id, tombstones: tombstones) }, remote: backup.batches.filter { !Self.isDeleted(recordType: "batch", recordID: $0.id, tombstones: tombstones) }, preferRemote: preferRemote)
            .sorted { $0.purchaseDate > $1.purchaseDate }
        resumeExpiredPauses()
    }

    /// The newest edit wins. Records without a time predate edit tracking and
    /// lose to any that have one.
    private static func prefersRemote(_ remote: Date?, over local: Date?, preferRemote: Bool) -> Bool {
        let remote = remote ?? .distantPast
        let local = local ?? .distantPast
        // Saved dates are whole seconds, so ignore smaller differences.
        if abs(remote.timeIntervalSince(local)) < 1 { return preferRemote }
        return remote > local
    }

    private static func mergeByID<T: Identifiable>(local: [T], remote: [T], preferRemote: Bool) -> [T] {
        var byID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        for item in remote {
            if preferRemote || byID[item.id] == nil {
                byID[item.id] = item
            }
        }
        return Array(byID.values)
    }

    private static func mergeNewest(local: [MedicationBatch], remote: [MedicationBatch], preferRemote: Bool) -> [MedicationBatch] {
        var byID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        for item in remote {
            guard let existing = byID[item.id] else {
                byID[item.id] = item
                continue
            }
            if item.updatedAt > existing.updatedAt || (preferRemote && item.updatedAt == existing.updatedAt) {
                byID[item.id] = item
            }
        }
        return Array(byID.values)
    }

    func recordSyncTombstone(recordType: String, recordID: UUID) {
        recordSyncTombstones(recordType: recordType, recordIDs: [recordID])
    }

    func recordSyncTombstones(recordType: String, recordIDs: [UUID]) {
        let deletedAt = Date()
        var byID = Dictionary(uniqueKeysWithValues: syncTombstones.map { ($0.id, $0) })
        for recordID in recordIDs {
            let tombstone = SyncTombstone(recordType: recordType, recordID: recordID, deletedAt: deletedAt)
            if let existing = byID[tombstone.id], existing.deletedAt > deletedAt {
                continue
            }
            byID[tombstone.id] = tombstone
        }
        syncTombstones = Array(byID.values).sorted { $0.deletedAt > $1.deletedAt }
    }

    private static func mergeTombstones(local: [SyncTombstone], remote: [SyncTombstone]) -> [SyncTombstone] {
        var byID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
        for tombstone in remote {
            if let existing = byID[tombstone.id], existing.deletedAt >= tombstone.deletedAt {
                continue
            }
            byID[tombstone.id] = tombstone
        }
        return Array(byID.values).sorted { $0.deletedAt > $1.deletedAt }
    }

    private static func isDeleted(recordType: String, recordID: UUID, tombstones: [SyncTombstone]) -> Bool {
        tombstones.contains { $0.recordType == recordType && $0.recordID == recordID }
    }

    private func mergeHydration(remote: [HydrationDay]) -> [HydrationDay] {
        var byDay = Dictionary(uniqueKeysWithValues: hydrationDays.map { ($0.day, $0) })
        for entry in remote {
            byDay[entry.day] = byDay[entry.day]?.merged(with: entry) ?? entry
        }
        return byDay.values.sorted { $0.day > $1.day }
    }

    /// Share of resolved scheduled doses that were taken, or nil when nothing
    /// in the window has been resolved yet. Doses still open today (upcoming
    /// or overdue) are left out until they are logged or the day ends.
    func adherence(days: Int, endingAt end: Date = Date()) -> Double? {
        let start = end.addingDays(-(days - 1)).startOfDay
        let scheduled = scheduledDoses(from: start, through: end).filter { $0.scheduledAt <= end && !$0.isOpen }
        guard !scheduled.isEmpty else { return nil }
        let takenCount = scheduled.filter { $0.log?.status == .taken }.count
        return Double(takenCount) / Double(scheduled.count)
    }

    func adherenceRate(days: Int, endingAt end: Date = Date()) -> Double {
        adherence(days: days, endingAt: end) ?? 0
    }

    /// Week-over-week compliance change, e.g. +0.12 when this week is 12
    /// points ahead of last week. Nil until both weeks have resolved doses.
    func weeklyComplianceDelta() -> Double? {
        guard let current = adherence(days: 7),
              let previous = adherence(days: 7, endingAt: Date().addingDays(-7))
        else { return nil }
        return current - previous
    }

    /// Name and age (in whole weeks, minimum 1) of the longest-running active
    /// protocol, mirroring the model app's "N Weeks on Protocol" card.
    func activeProtocolTenure(reference: Date = Date()) -> (stackName: String, weeks: Int, days: Int)? {
        let candidates = protocolStacks(includeInactive: false)
            .compactMap { stack in stack.startedAt.map { (stack.name, $0) } }
        guard let earliest = candidates.min(by: { $0.1 < $1.1 }) else { return nil }

        let days = calendar.dateComponents([.day], from: earliest.1, to: reference).day ?? 0
        return (earliest.0, max(1, days / 7), max(0, days))
    }

    var isWeeklyCheckInDue: Bool {
        guard let latest = latestSymptomCheckIn?.createdAt else { return true }
        return Date().timeIntervalSince(latest) >= 7 * 86_400
    }

    /// Single source of truth for the bell badge and the notification center
    /// header. Returns 0 for the rest of the day after "Mark all".
    func notificationAttentionCount(reference: Date = Date()) -> Int {
        if let marked = notificationsMarkedAllReadAt, marked.isSameDay(as: reference) {
            return 0
        }

        let today = scheduledDoses(on: reference)
        let todayOpen = today.filter { $0.log?.status != .taken && $0.log?.status != .skipped }.count
        // Only tomorrow's doses count as "new" upcoming items; doses weeks
        // out stay visible in the Upcoming tab without inflating the badge.
        let tomorrow = reference.startOfDay.addingDays(1)
        let tomorrowOpen = scheduledDoses(on: tomorrow)
            .filter { $0.log?.status != .taken && $0.log?.status != .skipped }.count
        let checkInDue = isWeeklyCheckInDue && !medications.isEmpty
        return todayOpen + tomorrowOpen + (checkInDue ? 1 : 0)
    }

    var notificationsMarkedAllReadAt: Date? {
        UserDefaults.standard.object(forKey: Self.markedAllReadKey) as? Date
    }

    func markAllNotificationsRead() {
        objectWillChange.send()
        UserDefaults.standard.set(Date(), forKey: Self.markedAllReadKey)
    }

    /// Most recent administered dose at a given injection site.
    func lastUse(ofSite site: String) -> Date? {
        injectionLogs
            .filter { $0.site == site }
            .compactMap { $0.takenAt ?? $0.scheduledAt }
            .max()
    }

    /// Least recently used site from the given options; never-used sites win.
    func suggestedInjectionSite(from options: [String]) -> String? {
        options.min { lhs, rhs in
            (lastUse(ofSite: lhs) ?? .distantPast) < (lastUse(ofSite: rhs) ?? .distantPast)
        }
    }

    /// Consecutive scheduled days with every dose taken. Today only counts
    /// once all of its doses are taken, and doses still open today never
    /// break the streak.
    func currentStreak() -> Int {
        var streak = 0
        let today = Date().startOfDay
        var day = today

        for _ in 0..<365 {
            let doses = scheduledDoses(on: day)
            defer { day = day.addingDays(-1) }
            if doses.isEmpty { continue }

            if doses.allSatisfy({ $0.log?.status == .taken }) {
                streak += 1
            } else if day == today, doses.allSatisfy({ $0.log?.status == .taken || $0.isOpen }) {
                continue
            } else {
                break
            }
        }

        return streak
    }

    /// The streak as display text, e.g. "1 day" or "12 days".
    var streakText: String {
        let streak = currentStreak()
        return "\(streak) day\(streak == 1 ? "" : "s")"
    }

    func adherenceRows(days: Int) -> [AdherenceRow] {
        let today = Date().startOfDay
        return (0..<days).reversed().map { offset in
            let day = today.addingDays(-offset)
            let doses = scheduledDoses(on: day).filter { !$0.isOpen }
            let taken = doses.filter { $0.log?.status == .taken }.count
            let rate = doses.isEmpty ? 0 : Double(taken) / Double(doses.count)
            return AdherenceRow(date: day, taken: taken, scheduled: doses.count, rate: rate)
        }
    }

    /// Nil until at least one scheduled dose has been resolved, so a brand
    /// new protocol doesn't open with a score it hasn't earned.
    func protocolScore() -> Int? {
        guard let adherence = adherence(days: 7) ?? adherence(days: 30) else { return nil }
        let activeRatio = medications.isEmpty ? 0 : Double(medications.filter(\.isActive).count) / Double(medications.count)
        let inventoryHealth = inventoryWarnings().isEmpty ? 1.0 : 0.55
        let score = (adherence * 55) + (activeRatio * 30) + (inventoryHealth * 15)
        return min(100, max(0, Int(score.rounded())))
    }

    /// Active medications running low. Batch-tracked medications warn when
    /// what's left won't cover the next week of scheduled doses; others fall
    /// back to the legacy per-medication counters.
    func inventoryWarnings(reference: Date = Date()) -> [Medication] {
        let upcoming = scheduledDoses(from: reference, through: reference.addingDays(Self.lowSupplyDays))
            .filter { $0.scheduledAt >= reference }
        let neededByMedication = Dictionary(grouping: upcoming, by: \.medication.id)
            .mapValues { $0.reduce(0) { $0 + $1.schedule.amount } }

        return medications
            .filter { medication in
                guard medication.isActive else { return false }
                if batches.contains(where: { $0.medicationID == medication.id }) {
                    let needed = neededByMedication[medication.id] ?? 0
                    return needed > 0 && remainingBatchQuantity(for: medication.id) < needed
                }
                return medication.inventory.isTracked && medication.inventory.needsRefill
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static let lowSupplyDays = 7

    func remainingBatchQuantity(for medicationID: UUID) -> Double {
        batches(for: medicationID).reduce(0) { $0 + $1.remainingQuantity }
    }

    func scheduledDoses(from start: Date, through end: Date) -> [ScheduledDose] {
        var output: [ScheduledDose] = []
        var date = start.startOfDay
        let final = end.startOfDay

        while date <= final {
            output.append(contentsOf: scheduledDoses(on: date))
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }

        return output
    }

    private func upsertLog(_ log: DoseLog) {
        var log = log
        log.updatedAt = Date()
        if let index = logs.firstIndex(where: { $0.id == log.id }) {
            logs[index] = log
        } else {
            logs.append(log)
        }
        logs.sort { $0.scheduledAt > $1.scheduledAt }
    }

    private func logForDose(medicationID: UUID, scheduleID: UUID, scheduledAt: Date) -> DoseLog? {
        let nearby = logs.filter { log in
            log.medicationID == medicationID &&
            log.scheduleID == scheduleID &&
            abs(log.scheduledAt.timeIntervalSince(scheduledAt)) < 90_000
        }
        // A schedule occurs at most once a day, so when the dose time or time
        // zone has changed since, that day's log is still this dose's log.
        return nearby.first { abs($0.scheduledAt.timeIntervalSince(scheduledAt)) < 60 }
            ?? nearby.first { $0.scheduledAt.isSameDay(as: scheduledAt) }
    }

    private func reconcileInventory(medicationID: UUID, oldAmount: Double?, newAmount: Double, oldStatus: DoseLogStatus?, newStatus: DoseLogStatus) {
        guard let index = medications.firstIndex(where: { $0.id == medicationID }),
              medications[index].inventory.isTracked || medications[index].inventory.updatedAt != nil
        else { return }

        let previouslyDeducted = (oldStatus?.deductsInventory ?? false) ? (oldAmount ?? newAmount) : 0
        let nowDeducted = newStatus.deductsInventory ? newAmount : 0
        let delta = nowDeducted - previouslyDeducted
        guard delta != 0 else { return }

        var medication = medications[index]
        medication.inventory.currentQuantity = max(0, medication.inventory.currentQuantity - delta)
        // The medication's own updatedAt marks edits to it. Bumping that here
        // let a logged dose overwrite an edit made on another device.
        medication.inventory.updatedAt = Date()
        medications[index] = medication
        sortMedications()
    }

    private func sortMedications() {
        medications.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Local notifications

    func refreshNotificationAuthorization() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationAuthorization = settings.authorizationStatus
        notificationPreviewSetting = settings.showPreviewsSetting
    }

    var notificationsAuthorized: Bool {
        [.authorized, .provisional, .ephemeral].contains(notificationAuthorization)
    }

    /// Prompts for permission if needed, then schedules reminders.
    /// Returns false when the user declined.
    func enableNotifications() async throws -> Bool {
        let granted = try await notificationScheduler.requestAuthorization()
        await refreshNotificationAuthorization()
        guard granted else { return false }
        await syncNotificationsIfAuthorized()
        return true
    }

    /// Re-schedules pending reminders if permission is already granted.
    /// Never prompts; safe to call on launch and after any change. Runs are
    /// serialized so overlapping refreshes can't leave stale reminders.
    func syncNotificationsIfAuthorized() async {
        let previous = notificationScheduleTask
        let task = Task { @MainActor [weak self] in
            await previous?.value
            await self?.rescheduleNotifications()
        }
        notificationScheduleTask = task
        await task.value
    }

    private func rescheduleNotifications() async {
        await refreshNotificationAuthorization()
        guard notificationsAuthorized else { return }

        let preferences = notificationPreferences
        notificationScheduler.registerCategories(preferences: preferences)

        let now = Date()
        let doses = scheduledDoses(from: now, through: now.addingDays(NotificationScheduler.daysAhead))
        let requests = notificationScheduler.makeRequests(
            doses: doses,
            preferences: preferences,
            lastCheckIn: latestSymptomCheckIn?.createdAt,
            now: now
        )
        let recentCutoff = now.addingDays(-2)
        let loggedKeys = Set(logs.compactMap { log -> String? in
            guard let scheduleID = log.scheduleID, log.scheduledAt >= recentCutoff else { return nil }
            return DoseReminderKey(medicationID: log.medicationID, scheduleID: scheduleID, scheduledAt: log.scheduledAt).string
        })
        await notificationScheduler.apply(requests, loggedKeys: loggedKeys)
    }

    func sendTestNotification() async throws {
        guard notificationsAuthorized else { return }
        notificationScheduler.registerCategories(preferences: notificationPreferences)
        let sample = medications.first { $0.isActive && !$0.schedules.isEmpty }
        try await notificationScheduler.sendTest(preferences: notificationPreferences, sampleMedication: sample)
    }

    /// Finds the scheduled occurrence a notification refers to.
    func scheduledDose(for key: DoseReminderKey) -> ScheduledDose? {
        scheduledDoses(on: key.scheduledAt).first { dose in
            dose.medication.id == key.medicationID &&
                dose.schedule.id == key.scheduleID &&
                abs(dose.scheduledAt.timeIntervalSince(key.scheduledAt)) < 60
        }
    }

    /// One-tap logging (notification actions, quick buttons) that draws from
    /// the default batch the same way the full logging sheet does.
    func quickRecord(_ dose: ScheduledDose, status: DoseLogStatus) {
        let batchID = status.deductsInventory ? defaultBatch(for: dose.medication.id)?.id : nil
        record(dose, status: status, method: status == .taken ? dose.medication.defaultLogMethod : nil, batchID: batchID)
    }

    func snoozeNotification(_ content: UNNotificationContent) async {
        await notificationScheduler.snooze(content, minutes: notificationPreferences.snoozeMinutes)
    }

    private static func loadNotificationPreferences() -> NotificationPreferences {
        guard let data = UserDefaults.standard.data(forKey: notificationPreferencesKey),
              let preferences = try? JSONDecoder().decode(NotificationPreferences.self, from: data)
        else {
            return NotificationPreferences()
        }
        return preferences
    }

    private func persistNotificationPreferences() {
        guard let data = try? JSONEncoder().encode(notificationPreferences) else { return }
        UserDefaults.standard.set(data, forKey: Self.notificationPreferencesKey)
    }

    private func scheduleNotificationRefresh() {
        guard !isLoading, !hasPendingNotificationRefresh else { return }

        hasPendingNotificationRefresh = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.hasPendingNotificationRefresh = false
            await self.syncNotificationsIfAuthorized()
        }
    }
}

struct AdherenceRow: Identifiable {
    var id: Date { date }
    var date: Date
    var taken: Int
    var scheduled: Int
    var rate: Double

    var label: String {
        date.formatted(.dateTime.weekday(.abbreviated))
    }
}
