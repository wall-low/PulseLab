import SwiftUI
import PulseLabCore

struct SkiLiveSessionView: View {
    @Bindable var manager: SkiWorkoutManager
    @State private var selectedPage = 1

    var body: some View {
        TabView(selection: $selectedPage) {
            // Страница 0: Управление тренировкой
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        manager.togglePause()
                    } label: {
                        VStack {
                            Image(systemName: manager.isPaused ? "play.fill" : "pause.fill")
                            Text(manager.isPaused ? "Старт" : "Пауза").font(.caption2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .tint(.orange)

                    Button {
                        manager.markLap()
                    } label: {
                        VStack {
                            Image(systemName: "flag.fill")
                            Text("Круг \(manager.lapCount)").font(.caption2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .tint(.blue)
                }

                Button(role: .destructive) {
                    Task { await manager.endWorkout() }
                } label: {
                    Label("Завершить", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 6)
            .tag(0)

            // Страница 1: Главный Ski Pro HUD (крупные читаемые цифры)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(WorkoutExporters.formatDuration(manager.elapsedSec))
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.yellow)
                    Spacer()
                    Text("Z\(manager.heartRateZone)")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(zoneColor.opacity(0.25), in: Capsule())
                        .foregroundStyle(zoneColor)
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f", manager.currentSpeedKmh))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.cyan)
                    Text("км/ч")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(format: "%.2f км", manager.distanceMeters / 1000.0))
                            .font(.headline.weight(.semibold))
                            .monospacedDigit()
                        Text(String(format: "Ср %.1f км/ч", manager.avgSpeedKmh))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 3) {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(.red)
                            .font(.caption)
                        Text(manager.heartRateBpm > 0 ? String(format: "%.0f", manager.heartRateBpm) : "–")
                            .font(.title3.weight(.bold))
                            .monospacedDigit()
                    }
                }
            }
            .padding(.horizontal, 8)
            .tag(1)

            // Страница 2: Рельеф, SEI и техника (CoreMotion)
            VStack(alignment: .leading, spacing: 8) {
                Text("РЕЛЬЕФ И ТЕХНИКА")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.cyan)

                HStack {
                    metricBlock("Набор", String(format: "+%.0f м", manager.elevationGainMeters), .teal)
                    Spacer()
                    metricBlock("Уклон", String(format: "%+.1f%%", manager.currentGradePercent), .orange)
                }

                HStack {
                    metricBlock("Live SEI", manager.liveSEI.map { String(format: "%.2f", $0) } ?? "–", .blue)
                    Spacer()
                    metricBlock("Ритм*", manager.liveCadencePerMin > 0 ? String(format: "%.0f/м", manager.liveCadencePerMin) : "–", .purple)
                }

                Text("*Ритм по акселерометру (эксп.)")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .tag(2)
        }
        .tabViewStyle(.page)
        .navigationBarBackButtonHidden(true)
    }

    private var zoneColor: Color {
        switch manager.heartRateZone {
        case 1: return .gray
        case 2: return .blue
        case 3: return .green
        case 4: return .orange
        default: return .red
        }
    }

    private func metricBlock(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.headline.weight(.bold)).monospacedDigit().foregroundStyle(color)
        }
    }
}
