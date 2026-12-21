import SwiftUI

private let doseLoggingBackground = Color.appBackground
private let doseLoggingBlue = Color.appBlue

struct HomeScheduledDoseSection: View {
    @EnvironmentObject private var store: DoseStore
    var date: Date
    var doses: [ScheduledDose]
    var unscheduledLogs: [DoseLog] = []
    var onLogDose: (ScheduledDose) -> Void
    var onMedicationActions: (Medication) -> Void
    var onEditLog: (DoseLog) -> Void = { _ in }

    private var groupedDoses: [(stackName: String, doses: [ScheduledDose])] {
        Dictionary(grouping: doses, by: { $0.medication.stackName })
            .map { key, value in
                (
                    stackName: key,
                    doses: value.sorted { $0.medication.name.localizedCaseInsensitiveCompare($1.medication.name) == .orderedAscending }
                )
            }
            .sorted { $0.stackName.localizedCaseInsensitiveCompare($1.stackName) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(.title2.weight(.bold))
                .foregroundStyle(doseLoggingBlue)

            ForEach(groupedDoses, id: \.stackName) { group in
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(group.stackName)
                            .font(.title.bold())
                        ProgressChip(taken: takenCount(group.doses), total: group.doses.count)
                        Spacer()
                        protocolMenu(for: group.stackName)
                    }

                    VStack(spacing: 0) {
                        ForEach(group.doses) { dose in
                            ScheduledDoseActionRow(dose: dose, onLogDose: onLogDose)
                                .contextMenu {
                                    Button {
                                        onMedicationActions(dose.medication)
                                    } label: {
                                        Label("Pause \(dose.medication.name)", systemImage: "pause.circle")
                                    }
                                }
                            if dose.id != group.doses.last?.id {
                                Divider().padding(.leading, 40)
                            }
                        }
                    }
                    .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(.primary.opacity(0.10))
                    }
                }
            }

            if !unscheduledLogs.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Unscheduled")
                        .font(.title.bold())

                    VStack(spacing: 0) {
                        ForEach(unscheduledLogs) { log in
                            Button {
                                onEditLog(log)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: log.status.systemImage)
                                        .foregroundStyle(log.status.tint)
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 8) {
                                            Text(store.medication(for: log.medicationID)?.name ?? "Medication")
                                                .font(.headline.weight(.bold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                                .minimumScaleFactor(0.72)
                                            Text("\(log.amount.formatted(.number.precision(.fractionLength(0...4)))) \(store.medication(for: log.medicationID)?.unit.uppercased() ?? "")")
                                                .font(.headline)
                                                .foregroundStyle(.secondary)
                                        }
                                        Text("\((log.takenAt ?? log.scheduledAt).formatted(date: .omitted, time: .shortened)) · \(log.status.label)")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "pencil")
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(doseLoggingBlue)
                                        .frame(width: 54, height: 54)
                                }
                                .padding(.horizontal)
                                .padding(.vertical, 13)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Edit unscheduled dose")
                            if log.id != unscheduledLogs.last?.id {
                                Divider().padding(.leading, 40)
                            }
                        }
                    }
                    .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(.primary.opacity(0.10))
                    }
                }
            }
        }
    }

    private func takenCount(_ doses: [ScheduledDose]) -> Int {
        doses.filter { $0.log?.status == .taken }.count
    }

    /// Pause any one substance in the protocol, or the whole protocol.
    private func protocolMenu(for stackName: String) -> some View {
        let active = store.medications.filter { $0.stackName == stackName && $0.isActive }
        return Menu {
            Section(active.count > 1 ? "Pause one substance" : "") {
                ForEach(active) { medication in
                    Button {
                        onMedicationActions(medication)
                    } label: {
                        Label("Pause \(medication.name)", systemImage: "pause.circle")
                    }
                }
            }
            if active.count > 1 {
                Section {
                    Button {
                        store.setStack(named: stackName, isActive: false)
                    } label: {
                        Label("Pause all of \(stackName)", systemImage: "pause.fill")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.bold())
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(stackName) actions")
    }
}

/// Every paused substance, with when it comes back and a one-tap resume.
/// Shown on Home so a paused substance never just disappears.
struct PausedMedicationsSection: View {
    @EnvironmentObject private var store: DoseStore
    var onPause: (Medication) -> Void = { _ in }

    private var paused: [Medication] {
        store.medications
            .filter { !$0.isActive }
            .sorted {
                if $0.stackName == $1.stackName {
                    return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }
                return $0.stackName.localizedCaseInsensitiveCompare($1.stackName) == .orderedAscending
            }
    }

    var body: some View {
        if !paused.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Paused")
                    .font(.title2.bold())

                VStack(spacing: 0) {
                    ForEach(paused) { medication in
                        PausedMedicationRow(medication: medication) {
                            withAnimation(.snappy) {
                                store.setMedicationActive(medication, isActive: true)
                            }
                        }
                        if medication.id != paused.last?.id {
                            Divider().padding(.leading, 56)
                        }
                    }
                }
                .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(.primary.opacity(0.10))
                }
            }
        }
    }
}

struct PausedMedicationRow: View {
    var medication: Medication
    var showsProtocol = true
    var onResume: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "pause.circle.fill")
                .font(.title2)
                .foregroundStyle(.orange)
                .frame(width: 32)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(medication.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(timingText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if showsProtocol {
                    Text(medication.stackName)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Button(action: onResume) {
                Label("Resume", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.appBlue.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.appBlue)
            .accessibilityLabel("Resume \(medication.name)")
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
    }

    private var timingText: String {
        medication.pausedUntil.map {
            "Paused, resumes \($0.formatted(.dateTime.month(.abbreviated).day()))"
        } ?? "Paused until you resume"
    }
}

struct CalendarScheduledDoseRow: View {
    var dose: ScheduledDose
    var onLogDose: (ScheduledDose) -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: dose.medication.isOral ? "pills.fill" : "cross.case.fill")
                .foregroundStyle(iconColor)
                .font(.title3)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 5) {
                Text("\(doseAmountText) \(dose.medication.name)")
                    .font(.title3)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
                Text("\(routeText) • \(statusText)")
                    .font(.headline)
                    .foregroundStyle(statusColor)
            }

            Spacer()

            Button {
                onLogDose(dose)
            } label: {
                Image(systemName: "plus.circle")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(doseLoggingBlue)
            }
            .accessibilityLabel("Log \(dose.medication.name)")
        }
        .padding()
        .background(doseLoggingBlue.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(doseLoggingBlue.opacity(0.32), lineWidth: 1.5)
        }
    }

    private var doseAmountText: String {
        "\(DoseLoggingFormatter.amount(dose.schedule.amount)) \(dose.medication.unit.lowercased())"
    }

    private var routeText: String {
        dose.medication.instructions.isEmpty ? "SubQ" : dose.medication.instructions
    }

    private var iconColor: Color {
        dose.medication.name.localizedCaseInsensitiveContains("hCG") ? .purple : .orange
    }

    private var statusText: String {
        switch dose.effectiveStatus {
        case .taken: return "Taken"
        case .skipped: return "Skipped"
        case .missed: return "Missed"
        case .wasted: return "Wasted"
        case nil:
            return dose.isOverdue ? "Overdue" : "Scheduled"
        }
    }

    private var statusColor: Color {
        switch dose.effectiveStatus {
        case .taken: return .green
        case .skipped: return .orange
        case .missed: return .red
        case .wasted: return .orange
        case nil: return dose.isOverdue ? .red : doseLoggingBlue
        }
    }
}

struct PauseMedicationSheet: View {
    @EnvironmentObject private var store: DoseStore
    @Environment(\.dismiss) private var dismiss
    @State private var pauseDays = "7"
    var medication: Medication

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.gray.opacity(0.28))
                .frame(width: 94, height: 8)
                .padding(.top, 18)
                .padding(.bottom, 28)

            VStack(alignment: .leading, spacing: 22) {
                Text(medication.name)
                    .font(.largeTitle.bold())
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                Text(pauseExplanation)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    store.pauseMedication(medication, until: nil)
                    dismiss()
                } label: {
                    PauseOptionContent(
                        icon: "pause.circle",
                        tint: .orange,
                        title: "Pause Until I Resume",
                        subtitle: "Stay paused until you manually resume"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Pause Until I Resume")

                VStack(alignment: .leading, spacing: 16) {
                    PauseOptionContent(
                        icon: "timer",
                        tint: doseLoggingBlue,
                        title: "Pause for X days",
                        subtitle: "Automatically resume after specified days"
                    )

                    HStack(spacing: 14) {
                        TextField("7", text: $pauseDays)
                            .font(.title2)
                            .keyboardType(.numberPad)
                            .padding()
                            .frame(minHeight: 64)
                            .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(.primary.opacity(0.08))
                            }
                            .accessibilityLabel("Pause days")

                        Button {
                            let days = max(1, Int(pauseDays) ?? 7)
                            store.pauseMedication(medication, until: Date().startOfDay.addingDays(days))
                            dismiss()
                        } label: {
                            Text("Apply")
                                .font(.title2.bold())
                                .foregroundStyle(.white)
                                .frame(width: 128, height: 64)
                                .background(doseLoggingBlue, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(Int(pauseDays) == nil)
                    }

                    if let days = Int(pauseDays), days >= 1 {
                        Text("Resumes automatically on \(Date().startOfDay.addingDays(days).formatted(date: .abbreviated, time: .omitted)).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
                .background(Color(.systemGray5), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(.primary.opacity(0.08))
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal)
        }
        .presentationDetents([.height(540), .large])
        .presentationDragIndicator(.hidden)
        .background(Color(.systemBackground))
    }

    private var pauseExplanation: String {
        let others = store.medications.filter {
            $0.stackName == medication.stackName && $0.id != medication.id && $0.isActive
        }
        let siblings = store.medications.filter { $0.stackName == medication.stackName && $0.id != medication.id }
        if others.isEmpty && !siblings.isEmpty {
            return "This is the last active substance in \(medication.stackName), so the whole protocol pauses. Your history is kept."
        }
        if others.isEmpty {
            return "Stops its doses and reminders. Your history is kept, and you can resume any time."
        }
        return "Stops this substance's doses and reminders. The rest of \(medication.stackName) keeps its schedule."
    }
}

struct LogDoseSheet: View {
    /// One flow for both cases: a scheduled dose being logged, or an
    /// unscheduled dose added from Home/Calendar for a chosen day.
    enum Target {
        case scheduled(ScheduledDose)
        case unscheduled(date: Date)
        case editLog(DoseLog)
    }

    @EnvironmentObject private var store: DoseStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedMedicationID: UUID?
    @State private var amountText: String
    @State private var unit: String
    @State private var method: String
    @State private var injectionSite = "Stomach - Upper Right"
    @State private var confirmsDeleteLog = false
    @State private var notes = ""
    @State private var showsNotes = false
    @State private var showsAdvanced = false
    @State private var loggedTime: Date
    @State private var painLevel = 0.0
    @State private var siteReaction = "None"
    @State private var showsSkipReasons = false
    @State private var showsWastedDose = false
    @State private var selectedBatchID: UUID?
    /// Whether the amount field is the active quantity (mg/IU/…) or the
    /// constituted volume in mL. mL entry needs a batch concentration.
    @State private var entersVolume = false
    /// The exact dose behind a converted mL figure, used until it is edited,
    /// so rounding the volume doesn't change the dose.
    @State private var convertedEntry: (text: String, active: Double)?
    /// Unscheduled dose on an interval-style schedule: re-anchor the regimen
    /// so forthcoming doses continue after this dose.
    @State private var shiftsFutureDoses = false

    private let target: Target

    private let siteOptions = DoseStore.defaultInjectionSites
    private let reactionOptions = ["None", "Redness", "Swelling", "Bruising", "Lump/Nodule", "Itching"]

    init(scheduledDose: ScheduledDose) {
        self.target = .scheduled(scheduledDose)
        _selectedMedicationID = State(initialValue: scheduledDose.medication.id)
        _amountText = State(initialValue: DoseLoggingFormatter.amount(scheduledDose.schedule.amount))
        _unit = State(initialValue: scheduledDose.medication.unit.uppercased())
        _method = State(initialValue: scheduledDose.medication.defaultLogMethod)
        // A past day's dose belongs to that day, not to now.
        _loggedTime = State(initialValue: scheduledDose.scheduledAt.startOfDay < Date().startOfDay ? scheduledDose.scheduledAt : Date())

        if let log = scheduledDose.log {
            prefill(from: log)
        }
    }

    init(editingLog log: DoseLog) {
        self.target = .editLog(log)
        _selectedMedicationID = State(initialValue: log.medicationID)
        _amountText = State(initialValue: DoseLoggingFormatter.amount(log.amount))
        _unit = State(initialValue: "")
        _method = State(initialValue: log.method ?? "")
        _loggedTime = State(initialValue: log.takenAt ?? log.scheduledAt)
        prefill(from: log)
    }

    /// Seeds editable state from an existing log so the sheet acts as an
    /// editor rather than starting from schedule defaults.
    private mutating func prefill(from log: DoseLog) {
        _amountText = State(initialValue: DoseLoggingFormatter.amount(log.amount))
        if let method = log.method {
            _method = State(initialValue: method)
        }
        if let site = log.site {
            _injectionSite = State(initialValue: site)
        }
        _notes = State(initialValue: log.notes)
        _showsNotes = State(initialValue: !log.notes.isEmpty)
        if let takenAt = log.takenAt {
            _loggedTime = State(initialValue: takenAt)
        }
        if let pain = log.painLevel {
            _painLevel = State(initialValue: Double(pain))
        }
        if let reaction = log.siteReaction {
            _siteReaction = State(initialValue: reaction)
        }
        _showsAdvanced = State(initialValue: log.painLevel != nil || log.siteReaction != nil)
        _selectedBatchID = State(initialValue: log.batchID)
    }

    init(unscheduledOn date: Date) {
        self.target = .unscheduled(date: date)
        _selectedMedicationID = State(initialValue: nil)
        _amountText = State(initialValue: "1")
        _unit = State(initialValue: "MG")
        _method = State(initialValue: "SubQ")
        _loggedTime = State(initialValue: Self.defaultLoggedTime(for: date))
    }

    private var scheduledDose: ScheduledDose? {
        if case .scheduled(let dose) = target { return dose }
        return nil
    }

    private var isScheduled: Bool {
        scheduledDose != nil
    }

    /// The log being edited, when the sheet was opened on an existing entry.
    private var existingLog: DoseLog? {
        switch target {
        case .scheduled(let dose): return dose.log
        case .unscheduled: return nil
        case .editLog(let log): return log
        }
    }

    private var isEditingExisting: Bool {
        existingLog != nil
    }

    /// True for a new entry, and for one that was skipped or missed: neither
    /// has a site or batch yet, so both get the usual suggestions.
    private var startsFresh: Bool {
        existingLog.map { !$0.status.deductsInventory } ?? true
    }

    private var targetDate: Date {
        switch target {
        case .scheduled(let dose): return dose.scheduledAt
        case .unscheduled(let date): return date
        case .editLog(let log): return log.takenAt ?? log.scheduledAt
        }
    }

    private var isInjection: Bool {
        method != Medication.oralRoute
    }

    /// Oral medications have nothing to choose, except when correcting an
    /// entry that was saved as an injection.
    private var showsMethodPicker: Bool {
        guard medication?.isOral == true else { return true }
        return existingLog?.method.map { $0 != Medication.oralRoute } ?? false
    }

    private var medication: Medication? {
        if let scheduledDose { return scheduledDose.medication }
        return selectedMedicationID.flatMap { store.medication(for: $0) }
    }

    private var selectableMedications: [Medication] {
        let active = store.medications.filter(\.isActive)
        return active.isEmpty ? store.medications : active
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Capsule()
                    .fill(.gray.opacity(0.35))
                    .frame(width: 86, height: 7)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)

                header

                doseCard
                if !availableBatches.isEmpty {
                    batchCard
                }
                if showsRegimenShiftOption {
                    regimenShiftCard
                }
                if showsMethodPicker {
                    methodCard
                }
                if isInjection {
                    injectionSiteCard
                }

                if showsAdvanced {
                    advancedCard
                }

                notesAndAdvancedControls

                Button {
                    saveDose(status: .taken)
                } label: {
                    Label(isEditingExisting ? "Update Dose" : "Log Dose", systemImage: "checkmark.circle.fill")
                        .font(.title2.bold())
                        .frame(maxWidth: .infinity)
                        .padding()
                }
                .buttonStyle(.borderedProminent)
                .tint(doseLoggingBlue)
                .controlSize(.large)
                .disabled(medication == nil || resolvedActiveAmount == nil)
                .accessibilityLabel("Log Dose")

                if let existingLog {
                    Button(role: .destructive) {
                        confirmsDeleteLog = true
                    } label: {
                        Label("Delete log entry", systemImage: "trash")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("Delete log entry")
                    .confirmationDialog("Delete this log entry?", isPresented: $confirmsDeleteLog, titleVisibility: .visible) {
                        Button("Delete Log Entry", role: .destructive) {
                            store.deleteLog(existingLog)
                            dismiss()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The dose goes back to not logged and any batch draw-down is restored.")
                    }
                }

                if case .editLog = target {
                    EmptyView()
                } else {
                    HStack {
                        if isScheduled {
                            Button("Skip this dose") {
                                showsSkipReasons = true
                            }
                            .frame(maxWidth: .infinity)

                            Divider().frame(height: 34)
                        }

                        Button("Wasted dose") {
                            showsWastedDose = true
                        }
                        .disabled(medication == nil)
                        .frame(maxWidth: .infinity)
                    }
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 18)
                }
            }
            .padding(.horizontal)
        }
        .background(doseLoggingBackground.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .sheet(isPresented: $showsSkipReasons) {
            SkipDoseReasonSheet { reason in
                saveDose(status: .skipped, skipReason: reason)
            }
        }
        .onAppear {
            if startsFresh, let suggested = store.suggestedInjectionSite(from: siteOptions) {
                injectionSite = suggested
            }
            if selectedMedicationID == nil {
                selectedMedicationID = selectableMedications.first?.id
                if let medication { seed(from: medication) }
            } else if startsFresh, selectedBatchID == nil, let medication {
                selectedBatchID = store.defaultBatch(for: medication.id)?.id
            }
            if let medication {
                if unit.isEmpty { unit = medication.unit.uppercased() }
                if method.isEmpty { method = medication.defaultLogMethod }
            }
        }
        .onChange(of: selectedMedicationID) { _, newValue in
            guard !isScheduled,
                  let newValue,
                  let medication = store.medication(for: newValue)
            else { return }
            seed(from: medication)
        }
        .sheet(isPresented: $showsWastedDose) {
            if let medication {
                WastedDoseSheet(
                    medication: medication,
                    standardAmount: resolvedActiveAmount ?? medication.currentSchedules.first?.amount ?? 1,
                    unit: medication.unit.uppercased()
                ) { amount in
                    recordWastedDose(amount: amount)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                Text("Log New Dose")
                    .font(.largeTitle.bold())
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Close log dose")
            }

            if case .unscheduled = target {
                Menu {
                    ForEach(selectableMedications) { candidate in
                        Button(candidate.name) {
                            selectedMedicationID = candidate.id
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(medication?.name ?? "Choose medication")
                            .font(.title.bold())
                            .multilineTextAlignment(.leading)
                        Image(systemName: "chevron.down")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                }
                .accessibilityLabel("Choose medication")
            } else {
                Text(medication?.name ?? "")
                    .font(.title.bold())
            }

            Text(subtitleText)
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    private var subtitleText: String {
        if let scheduledDose {
            return "\(scheduledDose.schedule.frequencyLabel) · \(method)"
        }
        if case .editLog = target {
            return "Editing dose · \(targetDate.formatted(date: .abbreviated, time: .omitted)) · \(method)"
        }
        if let fulfilledDose {
            let day = fulfilledDose.scheduledAt.isSameDay(as: Date())
                ? "today's"
                : fulfilledDose.scheduledAt.formatted(.dateTime.weekday(.wide)) + "'s"
            return "Counts as \(day) scheduled dose · \(method)"
        }
        return "Unscheduled · \(targetDate.formatted(date: .abbreviated, time: .omitted)) · \(method)"
    }

    /// The open scheduled slot this unscheduled entry will fill, so taking a
    /// dose off-schedule doesn't leave the same day's slot showing overdue.
    private var fulfilledDose: ScheduledDose? {
        guard case .unscheduled = target, !shiftsFutureDoses, let medication else { return nil }
        return store.openScheduledDose(for: medication.id, on: effectiveLoggedAt)
    }

    // MARK: Batch draw

    private var availableBatches: [MedicationBatch] {
        guard let medication else { return [] }
        return store.batches(for: medication.id)
    }

    private var selectedBatch: MedicationBatch? {
        selectedBatchID.flatMap { store.batch(for: $0) }
    }

    private var batchConcentration: Double? {
        selectedBatch?.concentrationPerMl
    }

    /// The dose in active units, whichever way it was entered.
    private var resolvedActiveAmount: Double? {
        guard let value = NumberText.parse(amountText), value > 0 else { return nil }
        if entersVolume, let batchConcentration, batchConcentration > 0 {
            if let convertedEntry, convertedEntry.text == amountText { return convertedEntry.active }
            return value * batchConcentration
        }
        return value
    }

    /// The constituted volume, when it is known.
    private var resolvedVolumeMl: Double? {
        guard let value = NumberText.parse(amountText), value > 0 else { return nil }
        if entersVolume { return value }
        guard let batchConcentration, batchConcentration > 0 else { return nil }
        return value / batchConcentration
    }

    /// Changes the batch or entry unit while keeping the active dose the same.
    private func changeEntry(batchID: UUID?, volume: Bool) {
        let active = resolvedActiveAmount
        let wasVolume = entersVolume
        selectedBatchID = batchID
        let concentration = batchConcentration ?? 0
        entersVolume = volume && concentration > 0

        guard let active, wasVolume || entersVolume else { return }
        amountText = NumberText.field(entersVolume ? active / concentration : active)
        convertedEntry = entersVolume ? (amountText, active) : nil
    }

    private var showsRegimenShiftOption: Bool {
        guard case .unscheduled = target, let medication else { return false }
        return store.hasShiftableRegimenSchedule(medicationID: medication.id, on: targetDate)
    }

    private var regimenShiftPreview: String {
        guard let medication else { return "" }
        return store.regimenShiftPreview(medicationID: medication.id, anchoredAt: targetDate)
            ?? "Future scheduled doses will continue after this unscheduled dose."
    }

    private var regimenShiftCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $shiftsFutureDoses) {
                Label("Shift future doses", systemImage: "arrow.right.to.line")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .tint(doseLoggingBlue)

            Text(shiftsFutureDoses ? regimenShiftPreview : "Off: upcoming scheduled doses stay on their current days.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .doseLoggingCard()
    }

    private var medicationUnitLabel: String {
        let unit = medication?.unit ?? ""
        return unit.isEmpty ? "units" : unit
    }

    private var batchCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "shippingbox")
                    .foregroundStyle(doseLoggingBlue)
                Text("Batch")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("No batch") { changeEntry(batchID: nil, volume: entersVolume) }
                    ForEach(availableBatches) { batch in
                        Button {
                            changeEntry(batchID: batch.id, volume: entersVolume)
                        } label: {
                            Text("\(batch.displayName) — \(batch.remainingQuantity.formatted(.number.precision(.fractionLength(0...1)))) \(medicationUnitLabel) left")
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        Text(selectedBatch?.displayName ?? "No batch")
                            .font(.headline)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption)
                    }
                    .foregroundStyle(doseLoggingBlue)
                }
                .accessibilityLabel("Choose batch")
            }

            if let batch = selectedBatch {
                HStack {
                    if let concentration = batch.concentrationPerMl {
                        Label("\(concentration.formatted(.number.precision(.fractionLength(0...2)))) \(medicationUnitLabel)/mL", systemImage: "eyedropper")
                            .font(.headline)
                            .foregroundStyle(.orange)
                    }
                    Spacer()
                    Text("\(batch.remainingQuantity.formatted(.number.precision(.fractionLength(0...1)))) \(medicationUnitLabel) remaining")
                        .font(.subheadline)
                        .foregroundStyle(batch.remainingFraction < 0.15 ? .red : .secondary)
                }

                if batch.concentrationPerMl != nil {
                    Picker("Log as", selection: Binding(get: { entersVolume }, set: { changeEntry(batchID: selectedBatchID, volume: $0) })) {
                        Text(medicationUnitLabel.uppercased()).tag(false)
                        Text("ML").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if let active = resolvedActiveAmount, let volume = resolvedVolumeMl {
                        Text(entersVolume
                             ? "= \(active.formatted(.number.precision(.fractionLength(0...4)))) \(medicationUnitLabel) active"
                             : "= \(volume.formatted(.number.precision(.fractionLength(0...3)))) mL constituted")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(doseLoggingBlue)
                    }
                }
            }
        }
        .doseLoggingCard()
    }

    private var doseCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Dose")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Spacer()
                TextField("Dose", text: $amountText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.center)
                    .font(.largeTitle.bold())
                    .foregroundStyle(doseLoggingBlue)
                    .frame(width: 130, height: 76)
                    .background(doseLoggingBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityLabel("Dose amount")

                Text(entersVolume ? "ML" : unit)
                    .font(.title2.bold())
                    .frame(width: 104, height: 56)
            }
        }
        .doseLoggingCard()
    }

    private var methodCard: some View {
        HStack {
            Text("Method")
                .font(.title2)
                .foregroundStyle(.secondary)
            Spacer()
            Picker("Method", selection: $method) {
                Text("SubQ").tag("SubQ")
                Text("IM").tag("IM")
                if medication?.isOral == true || !isInjection {
                    Text("Oral").tag(Medication.oralRoute)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 210)
        }
        .doseLoggingCard()
    }

    private var injectionSiteCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "mappin")
                    .foregroundStyle(doseLoggingBlue)
                Text("Injection Site")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(injectionSite)
                        .font(.title2.bold())
                    Text(siteUsageText)
                        .font(.headline)
                        .foregroundStyle(.secondary.opacity(0.7))
                }
                Spacer()
                Menu {
                    ForEach(siteOptions, id: \.self) { site in
                        Button {
                            injectionSite = site
                        } label: {
                            if let lastUsed = store.lastUse(ofSite: site) {
                                Text("\(site) — last used \(lastUsed.formatted(date: .abbreviated, time: .omitted))")
                            } else {
                                Text("\(site) — never used")
                            }
                        }
                    }
                } label: {
                    Text("Choose Site")
                        .font(.headline.bold())
                        .foregroundStyle(doseLoggingBlue)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)
                        .background(doseLoggingBlue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(doseLoggingBlue.opacity(0.38), lineWidth: 1.5)
                        }
                }
            }

            Button {
                if let suggested = store.suggestedInjectionSite(from: siteOptions) {
                    injectionSite = suggested
                }
            } label: {
                Label("Rotate: pick least recently used site", systemImage: "arrow.triangle.2.circlepath")
                    .font(.headline)
                    .foregroundStyle(doseLoggingBlue)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pick least recently used site")
        }
        .doseLoggingCard()
    }

    private var siteUsageText: String {
        guard let lastUsed = store.lastUse(ofSite: injectionSite) else { return "Never used" }
        return "Last used \(lastUsed.formatted(date: .abbreviated, time: .omitted))"
    }

    private var advancedCard: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Label("Time", systemImage: "clock")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                DatePicker("Time", selection: $loggedTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .padding(.horizontal, 8)
                    .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(.primary.opacity(0.16))
                    }
            }

            if isInjection {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Pain Level: \(Int(painLevel))/10", systemImage: "bandage.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Slider(value: $painLevel, in: 0...10, step: 1)
                        .tint(.orange)
                }

                VStack(alignment: .leading, spacing: 14) {
                    Label("Site Reaction", systemImage: "exclamationmark.triangle")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                    FlowLayout(spacing: 10) {
                        ForEach(reactionOptions, id: \.self) { reaction in
                            Button {
                                siteReaction = reaction
                            } label: {
                                Text(reaction)
                                    .font(.headline)
                                    .foregroundStyle(siteReaction == reaction ? .red : .secondary)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 12)
                                    .background(siteReaction == reaction ? Color.red.opacity(0.10) : Color.appSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(siteReaction == reaction ? Color.red.opacity(0.42) : Color.primary.opacity(0.18), lineWidth: 1.5)
                                    }
                            }
                        }
                    }
                }
            }
        }
        .doseLoggingCard()
    }

    private var notesAndAdvancedControls: some View {
        VStack(spacing: 12) {
            if showsNotes {
                TextField("Notes", text: $notes, axis: .vertical)
                    .lineLimit(2...4)
                    .padding()
                    .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(.primary.opacity(0.08))
                    }
            }

            HStack {
                Button {
                    showsNotes.toggle()
                } label: {
                    Label(showsNotes ? "Hide notes" : "Add notes", systemImage: "note.text.badge.plus")
                }
                Spacer()
                Button {
                    withAnimation(.snappy) {
                        showsAdvanced.toggle()
                    }
                } label: {
                    Label(showsAdvanced ? "Hide advanced" : "Advanced", systemImage: showsAdvanced ? "chevron.up" : "slider.horizontal.3")
                }
            }
            .font(.headline)
            .foregroundStyle(.secondary.opacity(0.7))
        }
    }

    // MARK: Saving

    private func seed(from medication: Medication) {
        amountText = DoseLoggingFormatter.amount(medication.currentSchedules.first?.amount ?? NumberText.parse(medication.dose) ?? 1)
        unit = medication.unit.uppercased()
        method = medication.defaultLogMethod
        selectedBatchID = store.defaultBatch(for: medication.id)?.id
        entersVolume = false
        shiftsFutureDoses = false
    }

    /// Combines the target day with the (possibly edited) log time.
    private var effectiveLoggedAt: Date {
        let components = Calendar.doseTrackCalendar.dateComponents([.hour, .minute], from: loggedTime)
        return Calendar.doseTrackCalendar.dateBySettingTime(
            hour: components.hour ?? 9,
            minute: components.minute ?? 0,
            on: targetDate
        ) ?? loggedTime
    }

    private func saveDose(status: DoseLogStatus, skipReason: String? = nil) {
        guard let medication else { return }

        switch target {
        case .scheduled(let dose):
            let amount = resolvedActiveAmount ?? dose.schedule.amount
            store.record(
                dose,
                status: status,
                amount: amount,
                takenAt: loggedTime,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                method: method,
                site: isInjection ? injectionSite : nil,
                painLevel: showsAdvanced && isInjection ? Int(painLevel) : nil,
                siteReaction: showsAdvanced && isInjection && siteReaction != "None" ? siteReaction : nil,
                skipReason: skipReason,
                batchID: selectedBatchID,
                volumeMl: resolvedVolumeMl
            )
        case .unscheduled:
            guard status == .taken, let amount = resolvedActiveAmount else { return }
            store.recordManualDose(
                medicationID: medication.id,
                amount: amount,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
                scheduledAt: effectiveLoggedAt,
                takenAt: effectiveLoggedAt,
                method: method,
                site: isInjection ? injectionSite : nil,
                painLevel: showsAdvanced && isInjection ? Int(painLevel) : nil,
                siteReaction: showsAdvanced && isInjection && siteReaction != "None" ? siteReaction : nil,
                batchID: selectedBatchID,
                volumeMl: resolvedVolumeMl,
                fulfillsOpenSchedule: !shiftsFutureDoses
            )
            if shiftsFutureDoses {
                store.shiftRegimenSchedules(for: medication.id, anchoredAt: effectiveLoggedAt)
            }
        case .editLog(let original):
            guard let amount = resolvedActiveAmount else { return }
            var updated = original
            updated.amount = amount
            if startsFresh {
                // A skipped dose being recorded as taken after all.
                updated.status = .taken
                updated.skipReason = nil
                updated.takenAt = effectiveLoggedAt
            } else {
                updated.takenAt = original.takenAt == nil ? nil : effectiveLoggedAt
            }
            updated.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            updated.method = method
            updated.site = isInjection ? injectionSite : nil
            updated.painLevel = showsAdvanced && isInjection ? Int(painLevel) : nil
            updated.siteReaction = showsAdvanced && isInjection && siteReaction != "None" ? siteReaction : nil
            updated.batchID = selectedBatchID
            updated.volumeMl = resolvedVolumeMl
            store.updateLog(updated)
        }
        dismiss()
    }

    private func recordWastedDose(amount: Double) {
        guard let medication else { return }

        let noteParts = [
            "Wasted dose of \(medication.name)",
            notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes.trimmingCharacters(in: .whitespacesAndNewlines)
        ].compactMap { $0 }

        store.recordWastedDose(
            medicationID: medication.id,
            amount: amount,
            occurredAt: effectiveLoggedAt,
            notes: noteParts.joined(separator: " · "),
            batchID: selectedBatchID,
            volumeMl: batchConcentration.map { $0 > 0 ? amount / $0 : 0 }
        )
        dismiss()
    }

    private static func defaultLoggedTime(for date: Date) -> Date {
        let calendar = Calendar.doseTrackCalendar
        if calendar.isDateInToday(date) { return Date() }
        return calendar.dateBySettingTime(hour: 9, minute: 0, on: date) ?? date
    }
}

private struct SkipDoseReasonSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onSelect: (String) -> Void

    private let reasons: [(title: String, icon: String)] = [
        ("Traveling", "airplane.departure"),
        ("Side effects", "exclamationmark.triangle"),
        ("Forgot", "clock"),
        ("Other", "ellipsis")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Capsule()
                .fill(.gray.opacity(0.30))
                .frame(width: 84, height: 7)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)

            VStack(alignment: .leading, spacing: 14) {
                Text("Skip this dose?")
                    .font(.largeTitle.bold())
                Text("Let us know why so we can track your adherence accurately.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 6) {
                ForEach(reasons, id: \.title) { reason in
                    Button {
                        onSelect(reason.title)
                        dismiss()
                    } label: {
                        HStack(spacing: 24) {
                            Image(systemName: reason.icon)
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 44)
                            Text(reason.title)
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .padding(.vertical, 18)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(reason.title)
                }
            }

            Button("Cancel") {
                dismiss()
            }
            .font(.title3.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 10)

            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .presentationDetents([.height(470), .large])
        .presentationDragIndicator(.hidden)
        .background(Color(.systemBackground))
    }
}

private struct WastedDoseSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var amountText: String

    var medication: Medication
    var standardAmount: Double
    var unit: String
    var onRecord: (Double) -> Void

    init(medication: Medication, standardAmount: Double, unit: String, onRecord: @escaping (Double) -> Void) {
        self.medication = medication
        self.standardAmount = standardAmount
        self.unit = unit
        self.onRecord = onRecord
        _amountText = State(initialValue: DoseLoggingFormatter.amount(standardAmount))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Capsule()
                .fill(.gray.opacity(0.30))
                .frame(width: 84, height: 7)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)

            VStack(alignment: .leading, spacing: 14) {
                Text("Wasted Dose")
                    .font(.largeTitle.bold())
                Text("How much \(medication.name) was wasted? This will update your inventory.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            FlowLayout(spacing: 10) {
                quickAmountButton(title: "Standard dose", amount: standardAmount)
                quickAmountButton(title: "Half dose", amount: standardAmount / 2)
                quickAmountButton(title: "Double", amount: standardAmount * 2)
            }

            HStack {
                TextField("Amount", text: $amountText)
                    .font(.system(size: 46, weight: .bold))
                    .multilineTextAlignment(.center)
                    .keyboardType(.decimalPad)
                    .accessibilityLabel("Wasted amount")
                Text(unit.lowercased())
                    .font(.title)
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 22)
            }
            .frame(minHeight: 78)
            .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(doseLoggingBlue.opacity(0.56), lineWidth: 2)
            }

            Button {
                onRecord(parsedAmount)
                dismiss()
            } label: {
                Label("Record Wasted Dose", systemImage: "trash")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.orange, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .disabled(parsedAmount <= 0)

            Button("Cancel") {
                dismiss()
            }
            .font(.title3.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)

            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .presentationDetents([.height(550), .large])
        .presentationDragIndicator(.hidden)
        .background(Color(.systemBackground))
    }

    private func quickAmountButton(title: String, amount: Double) -> some View {
        Button {
            amountText = DoseLoggingFormatter.amount(amount)
        } label: {
            Text("\(title) (\(DoseLoggingFormatter.amount(amount)) \(unit.lowercased()))")
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color.appSurface, in: Capsule())
                .overlay {
                    Capsule().stroke(.primary.opacity(0.18), lineWidth: 1.5)
                }
        }
        .buttonStyle(.plain)
    }

    private var parsedAmount: Double {
        NumberText.parse(amountText) ?? 0
    }
}

private struct ScheduledDoseActionRow: View {
    var dose: ScheduledDose
    var onLogDose: (ScheduledDose) -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(dose.medication.name)
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Text("\(DoseLoggingFormatter.amount(dose.schedule.amount)) \(dose.medication.unit.uppercased())")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 5) {
                    Text(frequencyText)
                    Text("·")
                    Text(statusText)
                        .foregroundStyle(statusColor)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                onLogDose(dose)
            } label: {
                let isTaken = dose.log?.status == .taken
                Image(systemName: isTaken ? "checkmark" : "plus")
                    .font(.title2.weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(isTaken ? Color.white : doseLoggingBlue)
                    .frame(width: 54, height: 54)
                    .background(isTaken ? Color.green : doseLoggingBlue.opacity(0.12), in: Circle())
                    .overlay {
                        Circle().stroke(isTaken ? Color.green : doseLoggingBlue.opacity(0.42), lineWidth: 1.5)
                    }
                    .animation(.snappy, value: isTaken)
            }
            .accessibilityLabel("Log \(dose.medication.name)")
        }
        .padding(.horizontal)
        .padding(.vertical, 13)
    }

    private var frequencyText: String {
        dose.schedule.frequencyLabel
    }

    private var statusText: String {
        switch dose.effectiveStatus {
        case .taken: return "Taken"
        case .skipped: return "Skipped"
        case .missed: return "Missed"
        case .wasted: return "Wasted"
        case nil:
            let time = dose.scheduledAt.formatted(date: .omitted, time: .shortened)
            if dose.isOverdue { return "Overdue since \(time)" }
            return dose.scheduledAt.isSameDay(as: Date()) ? "Due \(time)" : "Scheduled"
        }
    }

    private var statusColor: Color {
        switch dose.effectiveStatus {
        case .taken: return .green
        case .skipped: return .orange
        case .missed: return .red
        case .wasted: return .orange
        case nil:
            if dose.isOverdue { return .red }
            return dose.scheduledAt.isSameDay(as: Date()) ? .orange : doseLoggingBlue
        }
    }
}

private struct ProgressChip: View {
    var taken: Int
    var total: Int

    var body: some View {
        Label("\(taken)/\(total)", systemImage: "clock")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(.systemGray5), in: Capsule())
    }
}

private struct PauseOptionContent: View {
    var icon: String
    var tint: Color
    var title: String
    var subtitle: String

    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: icon)
                .font(.title.bold())
                .foregroundStyle(tint)
                .frame(width: 62, height: 62)
                .background(tint.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.title2.bold())
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(Color(.systemGray5), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct FlowLayout<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) {
                content
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: spacing)], alignment: .leading, spacing: spacing) {
                content
            }
        }
    }
}

private struct DoseLoggingFormatter {
    static func amount(_ value: Double) -> String {
        NumberText.field(value)
    }
}

private extension View {
    func doseLoggingCard() -> some View {
        padding()
            .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(.primary.opacity(0.08))
            }
    }
}
