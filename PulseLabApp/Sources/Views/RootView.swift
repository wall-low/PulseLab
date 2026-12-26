import SwiftUI

public enum SidebarTab: String, CaseIterable, Identifiable {
    case dashboard = "Сегодня"
    case ski = "Лыжи"
    case running = "Бег"
    case load = "Форма"
    case progress = "Прогресс"
    case history = "История"
    case settings = "Настройки"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .dashboard: return "sun.max.fill"
        case .ski: return "figure.skiing.crosscountry"
        case .running: return "figure.run"
        case .load: return "flame.fill"
        case .progress: return "chart.line.uptrend.xyaxis"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape.fill"
        }
    }
}

public struct RootView: View {
    @Bindable var store: PulseLabStore
    @State private var selectedTab: SidebarTab? = .dashboard
    @Environment(\.scenePhase) private var scenePhase

    public var body: some View {
        Group {
            #if os(iOS)
            TabView(selection: Binding(
                get: { selectedTab ?? .dashboard },
                set: { selectedTab = $0 }
            )) {
                NavigationStack { DashboardView(store: store) }
                    .tabItem { Label("Сегодня", systemImage: "sun.max.fill") }
                    .tag(SidebarTab.dashboard)

                NavigationStack { SkiAnalyticsView(store: store) }
                    .tabItem { Label("Лыжи", systemImage: "figure.skiing.crosscountry") }
                    .tag(SidebarTab.ski)

                NavigationStack { RunningAnalyticsView(store: store) }
                    .tabItem { Label("Бег", systemImage: "figure.run") }
                    .tag(SidebarTab.running)

                NavigationStack { HistoryView(store: store) }
                    .tabItem { Label("История", systemImage: "clock.arrow.circlepath") }
                    .tag(SidebarTab.history)

                NavigationStack { SettingsSyncView(store: store) }
                    .tabItem { Label("Настройки", systemImage: "gearshape.fill") }
                    .tag(SidebarTab.settings)
            }
            #else
            NavigationSplitView {
                List(SidebarTab.allCases, selection: $selectedTab) { tab in
                    Label(tab.rawValue, systemImage: tab.symbolName)
                        .tag(tab)
                }
                .navigationTitle("PulseLab")
                .navigationSplitViewColumnWidth(min: 190, ideal: 210)
            } detail: {
                NavigationStack {
                    detailView(for: selectedTab ?? .dashboard)
                }
            }
            #endif
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task {
                    #if os(iOS)
                    await store.autoSyncHealthKitIfConnected()
                    #endif
                    await store.autoSyncGarminIfConnected()
                }
            }
        }
        .task {
            #if os(iOS)
            await store.autoSyncHealthKitIfConnected()
            #endif
            await store.autoSyncGarminIfConnected()
        }
        .overlay(alignment: .bottom) {
            if let message = store.statusMessage {
                Text(message)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onAppear {
                        Task {
                            try? await Task.sleep(for: .seconds(3))
                            if store.statusMessage == message {
                                store.statusMessage = nil
                            }
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private func detailView(for tab: SidebarTab) -> some View {
        switch tab {
        case .dashboard: DashboardView(store: store)
        case .ski: SkiAnalyticsView(store: store)
        case .running: RunningAnalyticsView(store: store)
        case .load: TrainingLoadView(store: store)
        case .progress: LongTermProgressView(store: store)
        case .history: HistoryView(store: store)
        case .settings: SettingsSyncView(store: store)
        }
    }
}
