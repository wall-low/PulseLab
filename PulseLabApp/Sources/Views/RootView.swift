import SwiftUI

public enum SidebarTab: String, CaseIterable, Identifiable {
    case dashboard = "Обзор"
    case ski = "Лыжи"
    case progress = "Прогресс"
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
        case .progress: return "chart.line.uptrend.xyaxis"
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
    @Environment(\.scenePhase) private var scenePhase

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

                NavigationStack { LongTermProgressView(store: store) }
                    .tabItem { Label("Прогресс", systemImage: "chart.line.uptrend.xyaxis") }
                    .tag(SidebarTab.progress)

                NavigationStack { TrainingLoadView(store: store) }
                    .tabItem { Label("Нагрузка", systemImage: "flame.fill") }
                    .tag(SidebarTab.load)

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
                .navigationSplitViewColumnWidth(min: 200, ideal: 220)
            } detail: {
                NavigationStack {
                    detailView(for: selectedTab ?? .ski)
                }
            }
            #endif
        }
        #if os(iOS)
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await store.autoSyncHealthKitIfConnected() }
            }
        }
        .task {
            await store.autoSyncHealthKitIfConnected()
        }
        #endif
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
        case .progress: LongTermProgressView(store: store)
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
