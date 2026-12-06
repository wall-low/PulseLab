import SwiftUI
import PulseLabCore

public struct SettingsSyncView: View {
    @Bindable var store: PulseLabStore

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                #if os(iOS)
                SectionCard(title: "Apple Health (HealthKit)", subtitle: "Импорт тренировок с Apple Watch, GPS-маршрутов, пульса, плавания, HRV и сна") {
                    Button {
                        Task { await store.importFromHealthKit(daysBack: 90) }
                    } label: {
                        HStack {
                            Image(systemName: "heart.text.square.fill")
                            Text(store.isBusy ? "Импорт..." : "Импортировать за 90 дней")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.isBusy)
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

                SectionCard(title: "Профиль атлета", subtitle: "Используется для TRIMP и пульсовых зон") {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow {
                            Text("Макс. пульс (HRmax)")
                            TextField("190", value: $store.profile.maxHeartRate, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }
                        GridRow {
                            Text("Пульс покоя (HRrest)")
                            TextField("50", value: $store.profile.restingHeartRate, format: .number)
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
