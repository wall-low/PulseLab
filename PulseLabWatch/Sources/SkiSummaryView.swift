import SwiftUI
import PulseLabCore

struct SkiSummaryView: View {
    @Bindable var manager: SkiWorkoutManager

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

                Button("Готово") {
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
