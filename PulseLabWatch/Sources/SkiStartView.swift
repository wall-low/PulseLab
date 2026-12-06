import SwiftUI
import PulseLabCore

struct SkiStartView: View {
    @Bindable var manager: SkiWorkoutManager
    @State private var selectedSnow: SnowCondition = .normal

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    Button {
                        Task { await manager.startSkiWorkout(sport: .skiSkate, snow: selectedSnow) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: "figure.skiing.crosscountry")
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.cyan)
                                Spacer()
                                Text("PRO")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.cyan.opacity(0.25), in: Capsule())
                                    .foregroundStyle(.cyan)
                            }
                            Text("Лыжи – Конёк")
                                .font(.headline)
                            Text("GPS + SEI + Рельеф + Ритм")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan.opacity(0.22))

                    Button {
                        Task { await manager.startSkiWorkout(sport: .skiClassic, snow: selectedSnow) }
                    } label: {
                        HStack {
                            Image(systemName: "figure.skiing.crosscountry")
                                .foregroundStyle(.teal)
                            Text("Лыжи – Классика")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)

                    Picker("Снег", selection: $selectedSnow) {
                        ForEach(SnowCondition.allCases, id: \.self) { cond in
                            Text(cond.displayName).tag(cond)
                        }
                    }
                    .pickerStyle(.navigationLink)

                    if let err = manager.errorMessage {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 4)
            }
            .navigationTitle("PulseLab Ski")
        }
    }
}
