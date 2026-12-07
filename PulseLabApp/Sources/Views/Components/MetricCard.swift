import SwiftUI
import PulseLabCore

public struct MetricCard: View {
    let title: String
    let value: String
    let subtitle: String?
    let helpText: String?
    let systemImage: String
    let tint: Color

    @State private var showHelp = false

    public init(
        title: String,
        value: String,
        subtitle: String? = nil,
        helpText: String? = nil,
        systemImage: String,
        tint: Color = .accentColor
    ) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.helpText = helpText
        self.systemImage = systemImage
        self.tint = tint
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if helpText != nil {
                    Button {
                        showHelp = true
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            Text(value)
                .font(.system(.title2, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)

            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
        .alert(title, isPresented: $showHelp) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text(helpText ?? "")
        }
    }
}

public struct SectionCard<Content: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let content: Content

    public init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

public extension SportType {
    var symbolName: String {
        switch self {
        case .skiSkate, .skiClassic: return "figure.skiing.crosscountry"
        case .swimPool, .swimOpenWater: return "figure.pool.swim"
        case .running: return "figure.run"
        case .walking: return "figure.walk"
        case .strength: return "dumbbell.fill"
        case .cycling: return "figure.outdoor.cycle"
        case .other: return "flame.fill"
        }
    }

    var tintColor: Color {
        switch self {
        case .skiSkate, .skiClassic: return .cyan
        case .swimPool, .swimOpenWater: return .blue
        case .running: return .orange
        case .walking: return .gray
        case .strength: return .purple
        case .cycling: return .green
        case .other: return .pink
        }
    }
}
