import SwiftUI
import PulseLabCore

struct SkiSummaryView: View {
    @Bindable var manager: SkiWorkoutManager
    @State private var selectedRPE: Int = 6

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Тренировка сохранена")
                    .font(.headline)
                    .foregroundStyle(.green)

                row("Дистанция", String(format: "%.2f км", manager.distanceMeters / 1000.0))
                row("Время", WorkoutExporters.formatDuration(manager.elapsedSec))
                row("Ср. скорость", String(format: "%.1f км/ч", manager.avgSpeedKmh))
                row("Набор высоты", String(format: "+%.0f м", manager.elevationGainMeters))
                row("Ср. пульс", manager.avgHeartRateBpm > 0 ? String(format: "%.0f уд/мин", manager.avgHeartRateBpm) : "–")

                if let motion = manager.lastSummaryMotion {
                    Divider()
                    row("Ритм (эксп.)", String(format: "%.0f цикл/мин", motion.avgCadencePerMin))
                }

                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Тяжесть (RPE)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(selectedRPE) / 10")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(selectedRPE >= 8 ? .red : (selectedRPE >= 5 ? .orange : .green))
                    }
                    HStack(spacing: 8) {
                        Button("–") { if selectedRPE > 1 { selectedRPE -= 1 } }
                            .buttonStyle(.bordered)
                        Button("+") { if selectedRPE < 10 { selectedRPE += 1 } }
                            .buttonStyle(.bordered)
                    }
                }

                Button("Готово") {
                    manager.submitPostWorkoutRPE(selectedRPE)
                    manager.showSummary = false
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .padding(.top, 6)
            }
            .padding(.horizontal, 6)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit()
        }
    }
}
