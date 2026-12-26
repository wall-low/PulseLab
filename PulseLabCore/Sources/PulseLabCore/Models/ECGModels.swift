import Foundation

/// Сводка R-R интервалов, вычисленная по сырому сигналу Apple Watch ЭКГ (отведение I).
/// Не является медицинским диагнозом.
public struct ECGRRSummary: Codable, Equatable, Sendable {
    public let beatCount: Int
    public let meanRRMs: Double
    public let minRRMs: Double
    public let maxRRMs: Double
    public let rmssdMs: Double
    public let sdnnMs: Double
    public let irregularBeatsCount: Int
    public let signalQuality: String

    public init(
        beatCount: Int,
        meanRRMs: Double,
        minRRMs: Double,
        maxRRMs: Double,
        rmssdMs: Double,
        sdnnMs: Double,
        irregularBeatsCount: Int,
        signalQuality: String
    ) {
        self.beatCount = beatCount
        self.meanRRMs = meanRRMs
        self.minRRMs = minRRMs
        self.maxRRMs = maxRRMs
        self.rmssdMs = rmssdMs
        self.sdnnMs = sdnnMs
        self.irregularBeatsCount = irregularBeatsCount
        self.signalQuality = signalQuality
    }
}

/// Запись одноканального ЭКГ (отведение I) с Apple Watch.
public struct ECGRecording: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var startDate: Date
    public var durationSec: Double
    public var classification: String
    public var avgHeartRateBpm: Double?
    public var samplingFrequencyHz: Double
    public var symptoms: [String]
    public var voltageMicrovolts: [Float]
    public var rrSummary: ECGRRSummary?
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        startDate: Date,
        durationSec: Double,
        classification: String,
        avgHeartRateBpm: Double? = nil,
        samplingFrequencyHz: Double = 512.0,
        symptoms: [String] = [],
        voltageMicrovolts: [Float] = [],
        rrSummary: ECGRRSummary? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.startDate = startDate
        self.durationSec = durationSec
        self.classification = classification
        self.avgHeartRateBpm = avgHeartRateBpm
        self.samplingFrequencyHz = samplingFrequencyHz
        self.symptoms = symptoms
        self.voltageMicrovolts = voltageMicrovolts
        self.rrSummary = rrSummary
        self.updatedAt = updatedAt
    }

    public var localizedClassification: String {
        switch classification {
        case "sinusRhythm": return "Синусовый ритм"
        case "atrialFibrillation": return "Признаки мерцательной аритмии"
        case "inconclusiveLowHeartRate": return "Неопределённо (пульс < 50)"
        case "inconclusiveHighHeartRate": return "Неопределённо (высокий пульс)"
        case "inconclusivePoorReading": return "Слабый сигнал / артефакты"
        case "inconclusiveOther": return "Неопределённо"
        default: return classification
        }
    }
}

/// Базовый анализатор R-пиков и R-R интервалов для одноканальной ленты ЭКГ Apple Watch (Lead I).
public enum ECGAnalyzer {
    public static func analyze(voltages: [Float], samplingHz: Double) -> ECGRRSummary? {
        guard voltages.count >= Int(samplingHz * 5), samplingHz >= 100 else { return nil }

        // 1. Удаляем медленный дрейф изолинии (скользящее среднее ~0.25 с)
        let win = max(5, Int(samplingHz * 0.25))
        var prefix = [Double](repeating: 0, count: voltages.count + 1)
        for i in 0..<voltages.count {
            prefix[i + 1] = prefix[i] + Double(voltages[i])
        }
        var filtered = [Double](repeating: 0, count: voltages.count)
        for i in 0..<voltages.count {
            let lo = max(0, i - win / 2)
            let hi = min(voltages.count, i + win / 2 + 1)
            let mean = (prefix[hi] - prefix[lo]) / Double(max(1, hi - lo))
            filtered[i] = Double(voltages[i]) - mean
        }

        // 2. Определяем полярность (на случай инвертированного отведения) и адаптивный порог R-пиков
        let absSorted = filtered.map { abs($0) }.sorted()
        let p99 = absSorted[min(absSorted.count - 1, Int(Double(absSorted.count) * 0.99))]
        let p50 = absSorted[absSorted.count / 2]
        guard p99 > 30 else { return nil } // слишком плоский/пустой сигнал

        let posP99 = filtered.sorted()[min(filtered.count - 1, Int(Double(filtered.count) * 0.99))]
        let negP99 = filtered.sorted()[max(0, Int(Double(filtered.count) * 0.01))]
        let sign: Double = abs(negP99) > abs(posP99) * 1.25 ? -1.0 : 1.0
        let oriented = filtered.map { $0 * sign }

        let threshold = max(p50 * 3.5, p99 * 0.48)
        let refractorySamples = Int(samplingHz * 0.28) // мин. 280 мс между ударами (~214 уд/мин)

        var peakIndices: [Int] = []
        var i = 1
        while i < oriented.count - 1 {
            if oriented[i] > threshold && oriented[i] >= oriented[i - 1] && oriented[i] >= oriented[i + 1] {
                // Уточняем локальный максимум в окне +-40 мс
                let localEnd = min(oriented.count - 1, i + Int(samplingHz * 0.04))
                var bestIdx = i
                var bestVal = oriented[i]
                for j in i...localEnd where oriented[j] > bestVal {
                    bestVal = oriented[j]
                    bestIdx = j
                }
                if let last = peakIndices.last, bestIdx - last < refractorySamples {
                    if bestVal > oriented[last] {
                        peakIndices[peakIndices.count - 1] = bestIdx
                    }
                } else {
                    peakIndices.append(bestIdx)
                }
                i = bestIdx + refractorySamples / 2
            } else {
                i += 1
            }
        }

        guard peakIndices.count >= 6 else { return nil }

        // 3. R-R интервалы (мс)
        var rrMs: [Double] = []
        for idx in 1..<peakIndices.count {
            let dtMs = (Double(peakIndices[idx] - peakIndices[idx - 1]) / samplingHz) * 1000.0
            if dtMs >= 300 && dtMs <= 2000 {
                rrMs.append(dtMs)
            }
        }
        guard rrMs.count >= 5 else { return nil }

        let meanRR = rrMs.reduce(0, +) / Double(rrMs.count)
        let minRR = rrMs.min() ?? meanRR
        let maxRR = rrMs.max() ?? meanRR
        let variance = rrMs.reduce(0.0) { $0 + pow($1 - meanRR, 2) } / Double(rrMs.count)
        let sdnn = sqrt(variance)

        var diffSq = 0.0
        var irregular = 0
        let sortedRR = rrMs.sorted()
        let medianRR = sortedRR[sortedRR.count / 2]
        for k in 1..<rrMs.count {
            let d = rrMs[k] - rrMs[k - 1]
            diffSq += d * d
            if abs(rrMs[k] - medianRR) / medianRR > 0.22 {
                irregular += 1
            }
        }
        let rmssd = sqrt(diffSq / Double(rrMs.count - 1))

        let snr = p99 / max(1.0, p50)
        let quality: String = snr >= 8 ? "Высокое" : (snr >= 4 ? "Среднее" : "Шумный сигнал")

        return ECGRRSummary(
            beatCount: peakIndices.count,
            meanRRMs: meanRR,
            minRRMs: minRR,
            maxRRMs: maxRR,
            rmssdMs: rmssd,
            sdnnMs: sdnn,
            irregularBeatsCount: irregular,
            signalQuality: quality
        )
    }
}
