import Foundation

public enum BiologicalSex: String, Codable, Sendable {
    case male
    case female
    case other
}

public struct AthleteProfile: Codable, Equatable, Sendable {
    public var maxHeartRate: Double
    public var restingHeartRate: Double
    public var thresholdHeartRate: Double
    public var biologicalSex: BiologicalSex
    public var cssPacePer100mSec: Double?
    public var updatedAt: Date

    public init(
        maxHeartRate: Double = 190,
        restingHeartRate: Double = 52,
        thresholdHeartRate: Double = 172,
        biologicalSex: BiologicalSex = .male,
        cssPacePer100mSec: Double? = nil,
        updatedAt: Date = Date()
    ) {
        self.maxHeartRate = maxHeartRate
        self.restingHeartRate = restingHeartRate
        self.thresholdHeartRate = thresholdHeartRate
        self.biologicalSex = biologicalSex
        self.cssPacePer100mSec = cssPacePer100mSec
        self.updatedAt = updatedAt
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
        self.sleepTotalMinutes = sleepTotalMinutes
        self.sleepDeepMinutes = sleepDeepMinutes
        self.sleepREMMinutes = sleepREMMinutes
        self.sleepCoreMinutes = sleepCoreMinutes
        self.respiratoryRate = respiratoryRate
        self.vo2Max = vo2Max
        self.wristTempDeltaC = wristTempDeltaC
        self.updatedAt = updatedAt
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
