import SwiftUI

public enum SidebarTab: String, CaseIterable, Identifiable {
    case dashboard = "Обзор"
    case ski = "Лыжи"
    case swim = "Плавание"
    case recovery = "Восстановление"
    case load = "Нагрузка"
    case history = "История"
    case comparisons = "Сравнение"
    case ai = "AI-аналитика"
    case settings = "Настройки"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .dashboard: return "square.grid.2x2.fill"
        case .ski: return "figure.skiing.crosscountry"
        case .swim: return "figure.pool.swim"
        case .recovery: return "heart.circle.fill"
        case .load: return "chart.xyaxis.line"
        case .history: return "clock.arrow.circlepath"
        case .comparisons: return "arrow.left.arrow.right"
        case .ai: return "sparkles"
        case .settings: return "gearshape.fill"
        }
    }
}

public struct RootView: View {
    @Bindable var store: PulseLabStore
    @State private var selectedTab: SidebarTab? = .dashboard

    public var body: some View {
        Group {
            #if os(iOS)
            TabView(selection: Binding(
                get: { selectedTab ?? .ski },
                set: { selectedTab = $0 }
            )) {
                NavigationStack { SkiAnalyticsView(store: store) }
                    .tabItem { Label("Лыжи", systemImage: "figure.skiing.crosscountry") }
                    .tag(SidebarTab.ski)

                NavigationStack { DashboardView(store: store) }
                    .tabItem { Label("Обзор", systemImage: "square.grid.2x2.fill") }
                    .tag(SidebarTab.dashboard)

                NavigationStack { TrainingLoadView(store: store) }
                    .tabItem { Label("Нагрузка", systemImage: "chart.xyaxis.line") }
                    .tag(SidebarTab.load)

                NavigationStack { HistoryView(store: store) }
                    .tabItem { Label("История", systemImage: "clock.arrow.circlepath") }
                    .tag(SidebarTab.history)

                NavigationStack { SettingsSyncView(store: store) }
                    .tabItem { Label("Синхр.", systemImage: "gearshape.fill") }
                    .tag(SidebarTab.settings)
            }
            #else
            NavigationSplitView {
                List(SidebarTab.allCases, selection: $selectedTab) { tab in
                    Label(tab.rawValue, systemImage: tab.symbolName)
                        .tag(tab)
                }
                .navigationTitle("PulseLab")
                .navigationSplitViewColumnWidth(min: 200, ideal: 220)
            } detail: {
                NavigationStack {
                    detailView(for: selectedTab ?? .ski)
                }
            }
            #endif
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
        case .swim: SwimAnalyticsView(store: store)
        case .recovery: RecoveryView(store: store)
        case .load: TrainingLoadView(store: store)
        case .history: HistoryView(store: store)
        case .comparisons: ComparisonsView(store: store)
        case .ai: AIBridgeView(store: store)
        case .settings: SettingsSyncView(store: store)
        }
    }
}
