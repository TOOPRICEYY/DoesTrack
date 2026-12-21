import SwiftUI

struct ModelHomeView: View {
    @EnvironmentObject private var store: DoseStore
    @AppStorage(HomeCardLayoutStore.storageKey) private var homeCardLayoutRaw = ""
    @AppStorage(ProfileStorage.nameKey) private var profileName = ""
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedDate = Date()
    @State private var lastSeenDay = Date()
    @State private var showsProtocolEditor = false
    @State private var showsCalendar = false
    @State private var showsNotifications = false
    @State private var showsCustomize = false
    @State private var showsStacks = false
    @State private var selectedTemplate: ProtocolTemplate?
    @State private var loggingDose: ScheduledDose?
    @State private var pauseMedication: Medication?
    @State private var unscheduledLog: UnscheduledLog?
    @State private var editingLog: DoseLog?
    @State private var activeCardSheet: HomeCardSheet?

    /// Holds the day the sheet was opened for, in case the day changes.
    private struct UnscheduledLog: Identifiable {
        let id = UUID()
        let date: Date
    }

    enum HomeCardSheet: String, Identifiable {
        case supplements
        case labs
        case cycle
        case recon
        case converter
        case expenses

        var id: String { rawValue }
    }

    private var stacks: [ProtocolStack] {
        store.protocolStacks(includeInactive: false)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    DateStripView(selectedDate: $selectedDate)

                    if store.showsSyncStaleWarning {
                        SyncStaleBanner {
                            store.dismissSyncStaleWarning()
                        }
                    }

                    if store.medications.isEmpty {
                        emptyStart
                    } else {
                        configuredHome
                    }

                    suggestedSection
                }
                .padding(.horizontal)
                .padding(.bottom, 110)
            }
            .background(Color.appBackground.ignoresSafeArea())
            .navigationBarHidden(true)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { showTodayIfDayChanged() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
                showTodayIfDayChanged()
            }
            .sensoryFeedback(.impact(weight: .light), trigger: store.hydrationOunces(on: Date()))
            .sheet(isPresented: $showsProtocolEditor) {
                ProtocolEditorView()
                    .environmentObject(store)
            }
            .sheet(item: $selectedTemplate) { template in
                ProtocolEditorView(template: template)
                    .environmentObject(store)
            }
            .sheet(isPresented: $showsCalendar) {
                CalendarShotsView()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showsNotifications) {
                NotificationsCenterView()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showsCustomize) {
                CustomizeHomeView()
                    .environmentObject(store)
            }
            .sheet(isPresented: $showsStacks) {
                ProtocolStacksView()
                    .environmentObject(store)
            }
            .sheet(item: $loggingDose) { dose in
                LogDoseSheet(scheduledDose: dose)
                    .environmentObject(store)
            }
            .sheet(item: $pauseMedication) { medication in
                PauseMedicationSheet(medication: medication)
                    .environmentObject(store)
            }
            .sheet(item: $unscheduledLog) { log in
                LogDoseSheet(unscheduledOn: log.date)
                    .environmentObject(store)
            }
            .sheet(item: $editingLog) { log in
                LogDoseSheet(editingLog: log)
                    .environmentObject(store)
            }
            .sheet(item: $activeCardSheet) { sheet in
                Group {
                    switch sheet {
                    case .supplements:
                        SupplementsView()
                    case .labs:
                        LabsView()
                    case .cycle:
                        CycleEditorView()
                    case .recon:
                        ReconPlannerView()
                    case .converter:
                        UnitConverterView()
                    case .expenses:
                        ExpensesView()
                    }
                }
                .environmentObject(store)
            }
        }
    }

    /// Without this, an app left open overnight keeps showing yesterday.
    private func showTodayIfDayChanged() {
        guard !lastSeenDay.isSameDay(as: Date()) else { return }
        lastSeenDay = Date()
        selectedDate = Date()
    }

    private func handleCardTap(_ action: HomeCardID.TapAction) {
        switch action {
        case .none:
            break
        case .addHydration:
            store.addHydration()
        case .openSupplements:
            activeCardSheet = .supplements
        case .openLabs:
            activeCardSheet = .labs
        case .openCycle:
            activeCardSheet = .cycle
        case .openRecon:
            activeCardSheet = .recon
        case .openConverter:
            activeCardSheet = .converter
        case .openExpenses:
            activeCardSheet = .expenses
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()).uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(1.5)
                    .foregroundStyle(.secondary)
                Text(greeting)
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !selectedDate.isSameDay(as: Date()) {
                Button {
                    withAnimation(.snappy) { selectedDate = Date() }
                } label: {
                    Text("Today")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.appBlue.opacity(0.14), in: Capsule())
                }
                .foregroundStyle(Color.appBlue)
                .accessibilityLabel("Jump to today")
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }

            Button {
                showsCalendar = true
            } label: {
                Image(systemName: "calendar")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Open calendar")

            Button {
                showsNotifications = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "bell")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    let attentionCount = store.notificationAttentionCount()
                    if attentionCount > 0 {
                        Text("\(attentionCount)")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.red, in: Circle())
                            .offset(x: 10, y: -10)
                    }
                }
            }
            .accessibilityLabel("Open notifications")
            .accessibilityValue(store.notificationAttentionCount() > 0 ? "\(store.notificationAttentionCount()) need attention" : "")
        }
        .padding(.top, 20)
        .animation(.snappy, value: selectedDate.isSameDay(as: Date()))
    }

    private var emptyStart: some View {
        VStack(spacing: 22) {
            VStack(spacing: 14) {
                Image(systemName: "syringe.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color.appBlue)
                    .frame(width: 68, height: 68)
                    .background(Color.appBlue.opacity(0.16), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityHidden(true)

                Text("Your journey starts here")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)

                Text("Add your first protocol and today's doses will show up here.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Button {
                    showsProtocolEditor = true
                } label: {
                    Label("Add Protocol", systemImage: "plus")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.appBlue)
                .controlSize(.large)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)

            setupChecklist
        }
    }

    private var setupChecklist: some View {
        SetupChecklistCard(
            onAddProtocol: { showsProtocolEditor = true },
            onLogDose: {
                if let dose = store.scheduledDoses(on: Date()).first(where: \.isOpen) {
                    loggingDose = dose
                } else {
                    selectedDate = Date()
                    unscheduledLog = UnscheduledLog(date: selectedDate)
                }
            }
        )
    }

    private var configuredHome: some View {
        VStack(alignment: .leading, spacing: 20) {
            setupChecklist

            if !scheduledDosesForSelectedDate.isEmpty || !unscheduledLogsForSelectedDate.isEmpty {
                HomeScheduledDoseSection(
                    date: selectedDate,
                    doses: scheduledDosesForSelectedDate,
                    unscheduledLogs: unscheduledLogsForSelectedDate,
                    onLogDose: { loggingDose = $0 },
                    onMedicationActions: { pauseMedication = $0 },
                    onEditLog: { editingLog = $0 }
                )
            } else {
                stackSummarySection
            }

            PausedMedicationsSection()

            Button {
                unscheduledLog = UnscheduledLog(date: selectedDate)
            } label: {
                Label("Log unscheduled dose", systemImage: "plus.circle")
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(Color.appSurface, in: Capsule())
                    .overlay {
                        Capsule().stroke(Color.appBlue.opacity(0.4))
                    }
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(Color.appBlue)
            .accessibilityLabel("Log unscheduled dose")

            SectionHeader(title: "FOR YOU")

            pinnedHomeCardsSection

            Button {
                showsCustomize = true
            } label: {
                Label("Customize home", systemImage: "slider.horizontal.3")
                    .font(.headline)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(Color.appSurface, in: Capsule())
                    .overlay {
                        Capsule().stroke(.primary.opacity(0.18))
                    }
            }
            .frame(maxWidth: .infinity)
            .foregroundStyle(.primary)
        }
    }

    private var stackSummarySection: some View {
        VStack(spacing: 12) {
            ForEach(stacks.prefix(2)) { stack in
                StackSuggestionRow(title: stack.name, subtitle: stack.subtitle.isEmpty ? "\(stack.medicationCount) medications" : stack.subtitle, tag: "STACK") {
                    showsStacks = true
                }
            }

            Button {
                showsProtocolEditor = true
            } label: {
                Label("Explore all protocols", systemImage: "safari")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.appBlue)
            .padding(.vertical, 14)
        }
    }

    private var scheduledDosesForSelectedDate: [ScheduledDose] {
        store.scheduledDoses(on: selectedDate)
    }

    private var unscheduledLogsForSelectedDate: [DoseLog] {
        store.looseLogs(on: selectedDate)
    }

    private var pinnedHomeCardsSection: some View {
        HomeCardsGrid(
            configs: HomeCardLayoutStore.decode(homeCardLayoutRaw),
            onTap: handleCardTap
        )
    }

    private var suggestedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(stacks.isEmpty ? "Or start from a template" : "Suggested for you", systemImage: stacks.isEmpty ? "square.stack.3d.up" : "sparkles")
                .font(.title3.bold())
                .foregroundStyle(.primary)
                .symbolRenderingMode(.hierarchical)

            Text(stacks.isEmpty ? "Popular stacks you can adjust before saving." : "Popular stacks you can add alongside your protocol.")
                .foregroundStyle(.secondary)

            ForEach(ProtocolTemplate.suggested.prefix(2)) { template in
                StackSuggestionRow(title: template.name, subtitle: template.subtitle, tag: "STACK") {
                    selectedTemplate = template
                }
            }
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let base: String
        switch hour {
        case 5..<12: base = "Good Morning"
        case 12..<18: base = "Good Afternoon"
        default: base = "Good Evening"
        }
        let firstName = profileName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ")
            .first
            .map(String.init) ?? ""
        return firstName.isEmpty ? base : "\(base), \(firstName)"
    }
}

private struct SyncStaleBanner: View {
    var onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 4) {
                Text("Backup out of date")
                    .font(.headline)
                Text("GitHub sync hasn't run in over a week. Sync from Profile > App Settings > Data Management, or turn on Auto Sync.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Dismiss sync warning")
        }
        .padding()
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.orange.opacity(0.4))
        }
    }
}

struct DateStripView: View {
    @EnvironmentObject private var store: DoseStore
    @Binding var selectedDate: Date
    private let offsets = Array(-30...60)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(offsets, id: \.self) { offset in
                        let date = Date().startOfDay.addingDays(offset)
                        Button {
                            selectedDate = date
                        } label: {
                            let doses = store.scheduledDoses(on: date)
                            let hasMissed = doses.contains { $0.effectiveStatus == .missed }
                            let hasOverdue = doses.contains(where: \.isOverdue)
                            let isSelected = selectedDate.isSameDay(as: date)
                            let isToday = offset == 0

                            VStack(spacing: 8) {
                                Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                                    .font(.caption.weight(isToday ? .bold : .regular))
                                    .foregroundStyle(isToday ? AnyShapeStyle(Color.appBlue) : AnyShapeStyle(.secondary))
                                Text(date.formatted(.dateTime.day()))
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(isSelected ? .white : (isToday ? Color.appBlue : .primary))
                                    .frame(width: 44, height: 44)
                                    .background(isSelected ? Color.appBlue : Color.appSurface, in: Circle())
                                    .overlay {
                                        if !isSelected, hasMissed || hasOverdue {
                                            Circle().stroke((hasMissed ? Color.red : .orange).opacity(0.75), lineWidth: 2.5)
                                        }
                                    }
                                Circle()
                                    .fill(doses.isEmpty ? .clear : Color.appBlue)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .buttonStyle(.plain)
                        .frame(width: 50)
                        .id(offset)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 1)
            }
            .accessibilityIdentifier("HomeDateStrip")
            .onAppear {
                DispatchQueue.main.async {
                    proxy.scrollTo(offset(for: selectedDate), anchor: .center)
                }
            }
            .onChange(of: selectedDate) { _, newDate in
                let newOffset = offset(for: newDate)
                guard offsets.contains(newOffset) else { return }
                withAnimation(.snappy(duration: 0.2)) {
                    proxy.scrollTo(newOffset, anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func offset(for date: Date) -> Int {
        Calendar.doseTrackCalendar.dateComponents(
            [.day],
            from: Date().startOfDay,
            to: date.startOfDay
        ).day ?? 0
    }
}
