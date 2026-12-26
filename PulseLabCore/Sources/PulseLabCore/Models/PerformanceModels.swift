import Foundation

public enum BiologicalSex: String, Codable, Sendable {
    case male
    case female
    case other
}

public enum SkiWeatherLocation: String, Codable, CaseIterable, Identifiable, Sendable {
    case saratov = "saratov"
    case marks = "marks"
    case currentGPS = "current_gps"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .saratov: return "Саратов"
        case .marks: return "Маркс"
        case .currentGPS: return "По GPS"
        }
    }

    public var presetCoordinates: (lat: Double, lon: Double)? {
        switch self {
        case .saratov: return (51.5336, 46.0343)
        case .marks: return (51.7111, 46.7486)
        case .currentGPS: return nil
        }
    }
}

public struct AthleteProfile: Codable, Equatable, Sendable {
    public var maxHeartRate: Double
    public var restingHeartRate: Double
    public var thresholdHeartRate: Double
    public var biologicalSex: BiologicalSex
    public var birthDate: Date?
    public var heightCm: Double?
    public var weightKg: Double?
    public var weightUpdatedAt: Date?
    public var preferredWeatherLocation: SkiWeatherLocation
    public var cssPacePer100mSec: Double?
    public var updatedAt: Date

    public var ageYears: Int? {
        guard let birthDate else { return nil }
        return Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year
    }

    public static let defaultBirthDate: Date = {
        var comps = DateComponents()
        comps.year = 2005
        comps.month = 1
        comps.day = 3
        return Calendar(identifier: .gregorian).date(from: comps) ?? Date(timeIntervalSince1970: 1_104_710_400)
    }()

    public init(
        maxHeartRate: Double = 198,
        restingHeartRate: Double = 59,
        thresholdHeartRate: Double = 178,
        biologicalSex: BiologicalSex = .male,
        birthDate: Date? = AthleteProfile.defaultBirthDate,
        heightCm: Double? = 179,
        weightKg: Double? = 66,
        weightUpdatedAt: Date? = nil,
        preferredWeatherLocation: SkiWeatherLocation = .saratov,
        cssPacePer100mSec: Double? = nil,
        updatedAt: Date = Date()
    ) {
        self.maxHeartRate = maxHeartRate
        self.restingHeartRate = restingHeartRate
        self.thresholdHeartRate = thresholdHeartRate
        self.biologicalSex = biologicalSex
        self.birthDate = birthDate
        self.heightCm = heightCm
        self.weightKg = weightKg
        self.weightUpdatedAt = weightUpdatedAt
        self.preferredWeatherLocation = preferredWeatherLocation
        self.cssPacePer100mSec = cssPacePer100mSec
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.maxHeartRate = try c.decodeIfPresent(Double.self, forKey: .maxHeartRate) ?? 198
        self.restingHeartRate = try c.decodeIfPresent(Double.self, forKey: .restingHeartRate) ?? 59
        self.thresholdHeartRate = try c.decodeIfPresent(Double.self, forKey: .thresholdHeartRate) ?? 178
        self.biologicalSex = try c.decodeIfPresent(BiologicalSex.self, forKey: .biologicalSex) ?? .male
        self.birthDate = try c.decodeIfPresent(Date.self, forKey: .birthDate) ?? AthleteProfile.defaultBirthDate
        self.heightCm = try c.decodeIfPresent(Double.self, forKey: .heightCm) ?? 179
        self.weightKg = try c.decodeIfPresent(Double.self, forKey: .weightKg) ?? 66
        self.weightUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .weightUpdatedAt)
        self.preferredWeatherLocation = try c.decodeIfPresent(SkiWeatherLocation.self, forKey: .preferredWeatherLocation) ?? .saratov
        self.cssPacePer100mSec = try c.decodeIfPresent(Double.self, forKey: .cssPacePer100mSec)
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}

public struct HeartRateZoneSummary: Codable, Equatable, Sendable {
    public var zone1Sec: Double
    public var zone2Sec: Double
    public var zone3Sec: Double
    public var zone4Sec: Double
    public var zone5Sec: Double

    public init(
        zone1Sec: Double = 0,
        zone2Sec: Double = 0,
        zone3Sec: Double = 0,
        zone4Sec: Double = 0,
        zone5Sec: Double = 0
    ) {
        self.zone1Sec = zone1Sec
        self.zone2Sec = zone2Sec
        self.zone3Sec = zone3Sec
        self.zone4Sec = zone4Sec
        self.zone5Sec = zone5Sec
    }

    public var totalSec: Double {
        zone1Sec + zone2Sec + zone3Sec + zone4Sec + zone5Sec
    }
}

/// Дневная биометрия из Apple Health (ключ – строка даты YYYY-MM-DD).
public struct DailyBiometrics: Identifiable, Codable, Equatable, Sendable {
    public var id: String { dateKey }
    public let dateKey: String
    public var restingHeartRateBpm: Double?
    public var hrvSDNNMs: Double?
    public var hrvRMSSDMs: Double?
    public var sleepTotalMinutes: Double?
    public var sleepDeepMinutes: Double?
    public var sleepREMMinutes: Double?
    public var sleepCoreMinutes: Double?
    public var respiratoryRate: Double?
    public var vo2Max: Double?
    public var wristTempDeltaC: Double?
    public var updatedAt: Date

    public init(
        dateKey: String,
        restingHeartRateBpm: Double? = nil,
        hrvSDNNMs: Double? = nil,
        hrvRMSSDMs: Double? = nil,
        sleepTotalMinutes: Double? = nil,
        sleepDeepMinutes: Double? = nil,
        sleepREMMinutes: Double? = nil,
        sleepCoreMinutes: Double? = nil,
        respiratoryRate: Double? = nil,
        vo2Max: Double? = nil,
        wristTempDeltaC: Double? = nil,
        updatedAt: Date = Date()
    ) {
        self.dateKey = dateKey
        self.restingHeartRateBpm = restingHeartRateBpm
        self.hrvSDNNMs = hrvSDNNMs
        self.hrvRMSSDMs = hrvRMSSDMs
        self.sleepTotalMinutes = sleepTotalMinutes
        self.sleepDeepMinutes = sleepDeepMinutes
        self.sleepREMMinutes = sleepREMMinutes
        self.sleepCoreMinutes = sleepCoreMinutes
        self.respiratoryRate = respiratoryRate
        self.vo2Max = vo2Max
        self.wristTempDeltaC = wristTempDeltaC
        self.updatedAt = updatedAt
    }

    /// Предпочитает нативный RMSSD (watchOS 27), при отсутствии использует SDNN.
    public var effectiveHRVMs: Double? {
        hrvRMSSDMs ?? hrvSDNNMs
    }

    public var usesRMSSD: Bool {
        hrvRMSSDMs != nil
    }
}

/// Расчётные дневные метрики нагрузки и восстановления.
public struct DailyPerformance: Identifiable, Codable, Equatable, Sendable {
    public var id: String { dateKey }
    public let dateKey: String
    public var dailyTrimp: Double
    public var atl: Double
    public var ctl: Double
    public var tsb: Double
    public var recoveryScore: Double?
    public var readinessScore: Double?
    public var recoveryDriversJSON: String?
    public var calcVersion: String

    public init(
        dateKey: String,
        dailyTrimp: Double,
        atl: Double,
        ctl: Double,
        tsb: Double,
        recoveryScore: Double? = nil,
        readinessScore: Double? = nil,
        recoveryDriversJSON: String? = nil,
        calcVersion: String = AlgorithmVersion.performance
    ) {
        self.dateKey = dateKey
        self.dailyTrimp = dailyTrimp
        self.atl = atl
        self.ctl = ctl
        self.tsb = tsb
        self.recoveryScore = recoveryScore
        self.readinessScore = readinessScore
        self.recoveryDriversJSON = recoveryDriversJSON
        self.calcVersion = calcVersion
    }
}
