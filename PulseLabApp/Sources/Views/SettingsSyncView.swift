import SwiftUI
import UniformTypeIdentifiers
import PulseLabCore

struct PulseLabBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

public struct SettingsSyncView: View {
    @Bindable var store: PulseLabStore
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var exportDoc = PulseLabBackupDocument()
    @State private var showGarminSetup = false
    @State private var garminKeyDraft = ""

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Подключение Garmin Connect через официальный Personal API Key
                SectionCard(
                    title: "У вас часы Garmin?",
                    subtitle: "Подключите Garmin Personal API Key для полной загрузки GPS-карт, кругов, рельефа и посекундного пульса"
                ) {
                    if store.isGarminConnected {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Garmin Personal API подключён")
                                    .font(.subheadline.weight(.semibold))
                                if let d = store.lastGarminSyncDate {
                                    Text("Последний синк: \(d.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Изменить ключ") {
                                garminKeyDraft = store.garminAPIKey
                                showGarminSetup.toggle()
                            }
                            .font(.caption)
                        }

                        if let p = store.garminSyncProgress {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: p)
                                if let label = store.garminSyncLabel {
                                    Text(label).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }

                        HStack(spacing: 10) {
                            Button {
                                Task { await store.syncFromGarmin(limit: 40) }
                            } label: {
                                Label("Синхронизировать Garmin", systemImage: "arrow.triangle.2.circlepath")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.blue)
                            .disabled(store.isBusy)

                            Button {
                                Task { await store.syncFromGarmin(limit: 120) }
                            } label: {
                                Label("Архив (120)", systemImage: "clock.arrow.circlepath")
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isBusy)
                        }
                    } else {
                        Button {
                            garminKeyDraft = store.garminAPIKey
                            showGarminSetup.toggle()
                        } label: {
                            Label("У меня Garmin – вставить API-ключ", systemImage: "key.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                    }

                    if showGarminSetup {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("1. Открой connect.garmin.com в браузере → Настройки аккаунта → Personal API Key → Create Key.\n2. Скопируй ключ и вставь сюда:")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            SecureField("Вставь Garmin Personal API Key", text: $garminKeyDraft)
                                .textFieldStyle(.roundedBorder)

                            HStack(spacing: 10) {
                                Button("Сохранить и загрузить") {
                                    store.saveGarminAPIKey(garminKeyDraft)
                                    showGarminSetup = false
                                    Task { await store.syncFromGarmin(limit: 40) }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(garminKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.isBusy)

                                if store.isGarminConnected {
                                    Button("Удалить ключ", role: .destructive) {
                                        store.saveGarminAPIKey("")
                                        garminKeyDraft = ""
                                        showGarminSetup = false
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                        .padding(10)
                        .background(Color.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                // Быстрый переход к ЭКГ (Apple Watch) и экспорту для ИИ
                SectionCard(
                    title: "ЭКГ (Apple Watch → ИИ)",
                    subtitle: "Просмотр ленты Lead I, расчёт R-R интервалов и готовый промпт со спортивным контекстом"
                ) {
                    NavigationLink {
                        ECGExportView(store: store)
                    } label: {
                        HStack {
                            Image(systemName: "waveform.path.ecg")
                                .font(.title3)
                                .foregroundStyle(.red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Открыть записи ЭКГ")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text("В базе: \(store.ecgRecordings.count) записей")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                #if os(iOS)
                SectionCard(
                    title: "Apple Здоровье (автосинхронизация)",
                    subtitle: "Новые тренировки, GPS-маршруты, пульс, сон и HRV подтягиваются автоматически при открытии PulseLab и потянув экран вниз"
                ) {
                    if store.isHealthKitConnected {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Автосинхронизация включена")
                                    .font(.subheadline.weight(.semibold))
                                if let date = store.lastHealthKitSyncDate {
                                    Text("Последнее обновление: \(date.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }

                        HStack(spacing: 10) {
                            Button {
                                Task { await store.autoSyncHealthKitIfConnected(showToastIfEmpty: true) }
                            } label: {
                                Label("Обновить сейчас", systemImage: "arrow.triangle.2.circlepath")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isBusy)

                            Button {
                                Task { await store.importFromHealthKit(daysBack: 90) }
                            } label: {
                                Text("Переимпорт 90 дн.")
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isBusy)
                        }
                    } else {
                        Button {
                            Task { await store.connectAppleHealth() }
                        } label: {
                            HStack {
                                Image(systemName: "heart.text.square.fill")
                                Text(store.isBusy ? "Подключение..." : "Подключить Apple Здоровье")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.isBusy)
                    }
                }

                SectionCard(
                    title: "Загрузить историю за годы",
                    subtitle: "Один раз прогоняет сводки тренировок и биометрию порциями по 6 месяцев (без тормозов) для вкладки «Прогресс». GPS загрузится по нажатию в нужной тренировке."
                ) {
                    if let progress = store.historyImportProgress {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: progress)
                            Text(store.historyImportLabel ?? "Загрузка истории...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        HStack(spacing: 10) {
                            Button("1 год") {
                                Task { await store.importMultiYearHistory(years: 1) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isBusy)

                            Button("3 года") {
                                Task { await store.importMultiYearHistory(years: 3) }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.isBusy)

                            Button("5 лет") {
                                Task { await store.importMultiYearHistory(years: 5) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isBusy)
                        }

                        let skiCount = store.workouts.filter { $0.sportType.isSki }.count
                        if skiCount > 0 {
                            Button {
                                Task { await store.backfillAllSkiWorkouts() }
                            } label: {
                                Label("Догрузить GPS, пульс и погоду для всех лыж (\(skiCount))", systemImage: "figure.skiing.crosscountry")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isBusy)
                        }
                    }
                }
                #endif

                SectionCard(
                    title: "Синхронизация iPhone ↔ Mac",
                    subtitle: "Прямая передача по Wi-Fi или Peer-to-Peer (поиск по Bluetooth, передача как AirDrop) без CloudKit"
                ) {
                    HStack {
                        Image(systemName: "wifi")
                            .foregroundStyle(.blue)
                        Text(syncStateText)
                            .font(.subheadline)
                        Spacer()
                    }

                    if store.discoveredPeers.isEmpty {
                        Text("Открой PulseLab на втором устройстве рядом (Mac или iPhone) – оно появится здесь автоматически.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.discoveredPeers) { peer in
                            HStack {
                                Image(systemName: "laptopcomputer.and.iphone")
                                    .foregroundStyle(.green)
                                Text(peer.name)
                                    .font(.headline)
                                Spacer()
                                Button("Синхр.") {
                                    store.syncManager.syncWithPeer(id: peer.id, fullSync: false)
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Всё") {
                                    store.syncManager.syncWithPeer(id: peer.id, fullSync: true)
                                }
                                .buttonStyle(.bordered)
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }

                    Divider()

                    HStack(spacing: 10) {
                        Button {
                            if let blob = try? store.exportBackupBlob() {
                                exportDoc = PulseLabBackupDocument(data: blob)
                                showExporter = true
                            }
                        } label: {
                            Label("Экспорт файла", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            showImporter = true
                        } label: {
                            Label("Импорт файла", systemImage: "square.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }

                SectionCard(title: "Профиль пульса и зоны (Карвонен)", subtitle: nil) {
                    if store.suggestedMaxHeartRate != nil || store.suggestedRestingHeartRate != nil {
                        HStack {
                            let maxTxt = store.suggestedMaxHeartRate.map { "HRmax \(Int($0.rounded()))" } ?? ""
                            let restTxt = store.suggestedRestingHeartRate.map { "Покой \(Int($0.rounded()))" } ?? ""
                            Text("По твоим данным: \([maxTxt, restTxt].filter { !$0.isEmpty }.joined(separator: " • "))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Применить") {
                                if let m = store.suggestedMaxHeartRate { store.profile.maxHeartRate = m.rounded() }
                                if let r = store.suggestedRestingHeartRate { store.profile.restingHeartRate = r.rounded() }
                                store.profile.thresholdHeartRate = (store.profile.restingHeartRate + (store.profile.maxHeartRate - store.profile.restingHeartRate) * 0.86).rounded()
                                store.saveProfile()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }

                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Text("Макс. пульс (HRmax)")
                            TextField("198", value: $store.profile.maxHeartRate, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }
                        GridRow {
                            Text("Пульс покоя (HRrest)")
                            TextField("59", value: $store.profile.restingHeartRate, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }
                        GridRow {
                            Text("Пороговый пульс (LTHR)")
                            TextField("178", value: $store.profile.thresholdHeartRate, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }
                    }

                    // Превью текущих границ зон Z1–Z5
                    let b = PerformanceEngine.heartRateZoneBounds(
                        maxHeartRate: store.profile.maxHeartRate,
                        restingHeartRate: store.profile.restingHeartRate
                    )
                    HStack(spacing: 6) {
                        zonePill("Z1", "<\(b[0])", .gray)
                        zonePill("Z2", "\(b[0])–\(b[1])", .blue)
                        zonePill("Z3", "\(b[1])–\(b[2])", .green)
                        zonePill("Z4", "\(b[2])–\(b[3])", .orange)
                        zonePill("Z5", "\(b[3])+", .red)
                    }

                    Button("Сохранить и пересчитать") {
                        store.saveProfile()
                    }
                    .buttonStyle(.borderedProminent)
                }

                SectionCard(title: "Профиль тела (из Apple Здоровья)", subtitle: "Возраст, рост и вес подтягиваются автоматически при синхронизации") {
                    HStack(spacing: 10) {
                        bodyPill("Возраст", store.profile.ageYears.map { "\($0) лет" } ?? "–")
                        bodyPill("Рост", store.profile.heightCm.map { String(format: "%.0f см", $0) } ?? "–")
                        bodyPill("Вес", store.profile.weightKg.map { String(format: "%.1f кг", $0) } ?? "–")
                    }
                }

                SectionCard(
                    title: "Локальная база (\(store.workouts.count) трен., \(store.dailyBiometrics.count) дн. биометрии)",
                    subtitle: store.databasePath
                ) {
                    HStack(spacing: 10) {
                        Button("Демо-данные (30 дн.)") {
                            store.loadDemoData()
                        }
                        .buttonStyle(.bordered)

                        Button("Очистить базу", role: .destructive) {
                            store.clearLocalDatabase()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(20)
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDoc,
            contentType: .data,
            defaultFilename: "pulselab-sync.pulselab-backup"
        ) { result in
            if case .failure(let err) = result {
                store.statusMessage = "Ошибка экспорта: \(err.localizedDescription)"
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url):
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    store.importBackupBlob(data)
                }
            case .failure(let err):
                store.statusMessage = "Ошибка выбора файла: \(err.localizedDescription)"
            }
        }
        .navigationTitle("Настройки и синхронизация")
    }

    private var syncStateText: String {
        switch store.syncState {
        case .idle: return "Остановлено"
        case .listening: return "Готов к синхронизации (ожидание устройства рядом)"
        case .syncing(let msg): return msg
        case .completed(let count): return "Синхронизация завершена (тренировок: \(count))"
        case .failed(let err): return "Ошибка: \(err)"
        }
    }

    private func zonePill(_ z: String, _ range: String, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(z).font(.caption2.weight(.bold)).foregroundStyle(color)
            Text(range).font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
    }

    private func bodyPill(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.bold)).monospacedDigit()
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
}
