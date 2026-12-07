import Foundation

public enum SportType: String, Codable, CaseIterable, Sendable {
    case skiSkate = "ski_skate"
    case skiClassic = "ski_classic"
    case swimPool = "swim_pool"
    case swimOpenWater = "swim_open_water"
    case running = "running"
    case walking = "walking"
    case strength = "strength"
    case cycling = "cycling"
    case other = "other"

    public var displayName: String {
        switch self {
        case .skiSkate: return "Лыжи (конёк)"
        case .skiClassic: return "Лыжи (классика)"
        case .swimPool: return "Плавание (бассейн)"
        case .swimOpenWater: return "Плавание (открытая вода)"
        case .running: return "Бег"
        case .walking: return "Ходьба"
        case .strength: return "Силовая"
        case .cycling: return "Велосипед"
        case .other: return "Другое"
        }
    }

    /// По умолчанию обычная ходьба не учитывается в тренировочной нагрузке (ATL/CTL/TSB),
    /// чтобы повседневные прогулки не завышали усталость. Можно включить вручную на карточке тренировки.
    public var countsTowardTrainingLoadByDefault: Bool {
        self != .walking
    }

    public var isSki: Bool {
        self == .skiSkate || self == .skiClassic
    }

    public var isSwim: Bool {
        self == .swimPool || self == .swimOpenWater
    }
}

public enum SnowCondition: String, Codable, CaseIterable, Sendable {
    case fast = "fast"
    case normal = "normal"
    case slow = "slow"
    case wet = "wet"
    case icy = "icy"
    case fresh = "fresh"

    public var displayName: String {
        switch self {
        case .fast: return "Быстрый (глянец/жёсткий)"
        case .normal: return "Обычный"
        case .slow: return "Медленный (тупой)"
        case .wet: return "Мокрый"
        case .icy: return "Ледянистый"
        case .fresh: return "Свежий снег"
        }
    }
}

public enum AlgorithmVersion {
    public static let ski = "ski_v2.0"
    public static let swim = "swim_v1.1"
    public static let performance = "perf_v2.0"
}
