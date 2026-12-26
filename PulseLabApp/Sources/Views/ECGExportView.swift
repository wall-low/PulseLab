import SwiftUI
import Charts
import PulseLabCore
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

public struct ECGExportView: View {
    let store: PulseLabStore
    @State private var selectedECG: ECGRecording?

    private static let df: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Пояснение без меддиагнозов
                HStack(spacing: 10) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.title3)
                        .foregroundStyle(.red)
                    Text("Одноканальное ЭКГ Apple Watch (Lead I, 512 Гц). Кнопка ниже копирует запись, статистику R-R интервалов, твой профиль и контекст тренировок/сна в готовом промпте для ИИ. Не заменяет 12-канальное ЭКГ и врача.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if store.ecgRecordings.isEmpty {
                    ContentUnavailableView(
                        "Нет записей ЭКГ",
                        systemImage: "waveform.path.ecg",
                        description: Text("Сделай запись в приложении «ЭКГ» на Apple Watch, затем на iPhone нажми синхронизацию (разреши доступ к ЭКГ в Apple Health) и перекинь данные на Mac.")
                    )
                    .padding(.top, 24)
                } else {
                    // Детальный просмотр выбранной ленты
                    if let active = selectedECG ?? store.ecgRecordings.first,
                       let full = store.loadECGDetail(id: active.id) ?? Optional(active) {
                        SectionCard(
                            title: full.localizedClassification,
                            subtitle: Self.df.string(from: full.startDate)
                        ) {
                            VStack(alignment: .leading, spacing: 12) {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                                    statBox("Пульс", full.avgHeartRateBpm.map { String(format: "%.0f уд/мин", $0) } ?? "–")
                                    if let rr = full.rrSummary {
                                        statBox("Ударов / ср. R-R", "\(rr.beatCount) • \(String(format: "%.0f мс", rr.meanRRMs))")
                                        statBox("RMSSD / SDNN", String(format: "%.0f / %.0f мс", rr.rmssdMs, rr.sdnnMs))
                                        statBox("Скачки R-R >22%", "\(rr.irregularBeatsCount) • \(rr.signalQuality)")
                                    }
                                }

                                // Превью первых 6 секунд ленты (даунсэмплинг до ~600 точек для плавной отрисовки)
                                if !full.voltageMicrovolts.isEmpty {
                                    let preview = downsamplePreview(voltages: full.voltageMicrovolts, hz: full.samplingFrequencyHz, seconds: 6.0)
                                    Chart(preview, id: \.sec) { pt in
                                        LineMark(
                                            x: .value("Сек", pt.sec),
                                            y: .value("мкВ", pt.uv)
                                        )
                                        .foregroundStyle(.red)
                                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                                    }
                                    .chartYAxis(.hidden)
                                    .frame(height: 120)
                                    Text("Превью первых 6 сек отведения I (мкВ)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                HStack(spacing: 10) {
                                    Button {
                                        store.copyECGPromptForAI(full)
                                    } label: {
                                        Label("Скопировать ЭКГ для ИИ", systemImage: "sparkles")
                                            .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.red)

                                    #if os(macOS)
                                    Button {
                                        saveCSVOnMac(full)
                                    } label: {
                                        Label("Сохранить CSV", systemImage: "square.and.arrow.down")
                                    }
                                    .buttonStyle(.bordered)
                                    #endif
                                }
                            }
                        }
                    }

                    // Список всех записей
                    SectionCard(title: "Записи ЭКГ (\(store.ecgRecordings.count))", subtitle: "Нажми на запись для просмотра и экспорта") {
                        VStack(spacing: 8) {
                            ForEach(store.ecgRecordings) { rec in
                                let isSelected = (selectedECG?.id ?? store.ecgRecordings.first?.id) == rec.id
                                Button {
                                    selectedECG = rec
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(rec.localizedClassification)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Text(Self.df.string(from: rec.startDate))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if let hr = rec.avgHeartRateBpm {
                                            Text(String(format: "%.0f уд/мин", hr))
                                                .font(.subheadline.weight(.bold))
                                                .monospacedDigit()
                                                .foregroundStyle(.red)
                                        }
                                    }
                                    .padding(10)
                                    .background(
                                        isSelected ? Color.red.opacity(0.12) : Color.primary.opacity(0.03),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .navigationTitle("ЭКГ (Apple Watch)")
    }

    private func statBox(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.bold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func downsamplePreview(voltages: [Float], hz: Double, seconds: Double) -> [(sec: Double, uv: Double)] {
        let count = min(voltages.count, Int(hz * seconds))
        guard count > 0 else { return [] }
        let step = max(1, count / 600)
        var out: [(Double, Double)] = []
        var i = 0
        while i < count {
            out.append((Double(i) / max(1.0, hz), Double(voltages[i])))
            i += step
        }
        return out
    }

    #if os(macOS)
    private func saveCSVOnMac(_ recording: ECGRecording) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm"
        panel.nameFieldStringValue = "PulseLab_ECG_\(df.string(from: recording.startDate)).csv"
        if panel.runModal() == .OK, let url = panel.url {
            let csv = store.exportECGCSVText(recording)
            try? csv.write(to: url, atomically: true, encoding: .utf8)
            store.statusMessage = "CSV ленты ЭКГ сохранён"
        }
    }
    #endif
}
