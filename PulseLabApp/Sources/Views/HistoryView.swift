import SwiftUI
import PulseLabCore

public struct HistoryView: View {
    let store: PulseLabStore
    @State private var selectedSport: SportType? = nil
    @State private var searchText: String = ""

    private var filtered: [Workout] {
        store.workouts.filter { w in
            let matchesSport = (selectedSport == nil || w.sportType == selectedSport)
            let matchesSearch = searchText.isEmpty
                || w.sportType.displayName.localizedCaseInsensitiveContains(searchText)
                || (w.notes?.localizedCaseInsensitiveContains(searchText) ?? false)
            return matchesSport && matchesSearch
        }
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(title: "Все", sport: nil)
                        ForEach(SportType.allCases, id: \.self) { sport in
                            filterChip(title: sport.displayName, sport: sport)
                        }
                    }
                }

                if filtered.isEmpty {
                    ContentUnavailableView("Тренировки не найдены", systemImage: "magnifyingglass")
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filtered) { workout in
                            NavigationLink {
                                WorkoutDetailView(workout: workout, store: store)
                            } label: {
                                WorkoutRowView(workout: workout)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20)
        }
        .searchable(text: $searchText, prompt: "Поиск по виду спорта или заметкам")
        .navigationTitle("История")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.copyToClipboard(WorkoutExporters.exportWorkoutsCSV(filtered))
                } label: {
                    Label("Экспорт CSV", systemImage: "tablecells")
                }
            }
        }
    }

    @ViewBuilder
    private func filterChip(title: String, sport: SportType?) -> some View {
        let isSelected = (selectedSport == sport)
        Button(title) {
            selectedSport = sport
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(isSelected ? .semibold : .regular))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isSelected ? Color.accentColor : Color.primary.opacity(0.07), in: Capsule())
        .foregroundStyle(isSelected ? .white : .primary)
    }
}
