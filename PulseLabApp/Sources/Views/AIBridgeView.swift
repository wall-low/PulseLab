import SwiftUI
import PulseLabCore

public struct AIBridgeView: View {
    let store: PulseLabStore
    @State private var reportDays: Int = 14

    private var mcpConfigSnippet: String {
        let binaryPath = "/Users/danilavalov/Training/PulseLabCore/.build/debug/pulselab-mcp"
        return """
        {
          "mcpServers": {
            "pulselab": {
              "command": "\(binaryPath)",
              "env": {
                "PULSELAB_DB_PATH": "\(store.databasePath)"
              }
            }
          }
        }
        """
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                SectionCard(
                    title: "Принцип работы AI в PulseLab",
                    subtitle: "Ноль фоновых процессов, ноль локальных моделей на M1 8GB, данные никуда не уходят без твоего действия"
                ) {
                    Text("Ты можешь анализировать статистику через свои существующие AI-подписки (Claude, ChatGPT, Gemini, Antigravity) двумя способами: скопировать отчёт в 1 клик или подключить локальный MCP-сервер PulseLab (read-only доступ к SQLite).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                SectionCard(title: "1. Скопировать отчёт для любого AI-чата", subtitle: "Готовый компактный контекст с посчитанными SEI, SWOLF, TRIMP, ATL/CTL/TSB и HRV") {
                    HStack {
                        Picker("Период", selection: $reportDays) {
                            Text("7 дней").tag(7)
                            Text("14 дней").tag(14)
                            Text("30 дней").tag(30)
                        }
                        .pickerStyle(.segmented)

                        Button {
                            store.copyToClipboard(store.buildRecentPeriodAIReport(days: reportDays))
                        } label: {
                            Label("Скопировать для AI", systemImage: "doc.on.doc.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                #if os(macOS)
                SectionCard(
                    title: "2. Локальный MCP-сервер (для Claude Desktop / Antigravity / Cursor)",
                    subtitle: "AI сам вызывает get_workouts, analyze_ski_session, analyze_swimming_session, get_training_load и compare_periods"
                ) {
                    Text(mcpConfigSnippet)
                        .font(.system(.caption, design: .monospaced))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                        .textSelection(.enabled)

                    Button {
                        store.copyToClipboard(mcpConfigSnippet)
                    } label: {
                        Label("Скопировать MCP-конфиг", systemImage: "curlybraces")
                    }
                    .buttonStyle(.bordered)
                }
                #endif
            }
            .padding(20)
        }
        .navigationTitle("AI-аналитика")
    }
}
