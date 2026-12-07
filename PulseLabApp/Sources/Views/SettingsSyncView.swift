import SwiftUI
import PulseLabCore

public struct SettingsSyncView: View {
    @Bindable var store: PulseLabStore

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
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
                                Button("Отправить данные") {
                                    store.syncManager.syncWithPeer(id: peer.id)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .padding(10)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }

                SectionCard(title: "Профиль пульса", subtitle: "От точного HRmax и пульса покоя напрямую зависит расчёт баллов нагрузки") {
                    if let suggested = store.suggestedRestingHeartRate {
                        HStack {
                            Text(String(format: "В Apple Здоровье твой пульс покоя ~%.0f уд/мин", suggested))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Подставить") {
                                store.profile.restingHeartRate = suggested.rounded()
                                store.saveProfile()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Text("Макс. пульс (HRmax)")
                            TextField("190", value: $store.profile.maxHeartRate, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }
                        GridRow {
                            Text("Пульс покоя (HRrest)")
                            TextField("52", value: $store.profile.restingHeartRate, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }
                        GridRow {
                            Text("Пороговый пульс (LTHR)")
                            TextField("172", value: $store.profile.thresholdHeartRate, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }
                    }

                    Button("Сохранить и пересчитать") {
                        store.saveProfile()
                    }
                    .buttonStyle(.borderedProminent)
                }

                SectionCard(title: "База данных и демо-режим", subtitle: store.databasePath) {
                    HStack {
                        Button("Загрузить демо-данные (30 дн.)") {
                            store.loadDemoData()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(20)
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
}
