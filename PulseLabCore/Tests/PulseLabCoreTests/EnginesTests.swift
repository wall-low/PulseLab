import Foundation
import Testing
@testable import PulseLabCore

@Suite("Analytical Engines Tests")
struct EnginesTests {
    @Test("SkiEngine handles pauses and GPS gaps without inflating moving time or splits")
    func skiEngineHandlesPauseAndGaps() throws {
        let workoutID = UUID()
        var gps: [GPSPoint] = []
        var hr: [HRPoint] = []
        var lat = 55.7500
        let lon = 37.6100
        var alt = 150.0

        // Первые 600с – движение 5 м/с (3000 м)
        for sec in 0..<600 {
            lat += 5.0 / 111_320.0
            gps.append(GPSPoint(offsetSec: Double(sec), latitude: lat, longitude: lon, altitudeMeters: alt, speedMps: 5.0))
            if sec % 5 == 0 { hr.append(HRPoint(offsetSec: Double(sec), bpm: 150)) }
        }

        // Пауза 600с (секунды 600...1200) с небольшим GPS-дрейфом на месте
        let pauseEvent = WorkoutEvent(workoutID: workoutID, eventType: .pause, startOffsetSec: 600, endOffsetSec: 1200)
        gps.append(GPSPoint(offsetSec: 900, latitude: lat + 0.0002, longitude: lon, altitudeMeters: alt, speedMps: 0.2))

        // Ещё 600с движения 5 м/с после паузы (секунды 1200...1800, ещё 3000 м)
        for sec in 1200..<1800 {
            lat += 5.0 / 111_320.0
            alt += (sec < 1500) ? 0.2 : -0.2
            gps.append(GPSPoint(offsetSec: Double(sec), latitude: lat, longitude: lon, altitudeMeters: alt, speedMps: 5.0))
            if sec % 5 == 0 { hr.append(HRPoint(offsetSec: Double(sec), bpm: 158)) }
        }

        let result = try #require(SkiEngine.analyze(workoutID: workoutID, gpsPoints: gps, hrPoints: hr, events: [pauseEvent]))
        // Время движения должно быть ~1200с (не 1800с!)
        #expect(result.movingDurationSec > 1180 && result.movingDurationSec < 1220)
        // Средняя скорость в движении ~5.0 м/с
        #expect(result.metrics.avgSpeedMps > 4.7 && result.metrics.avgSpeedMps < 5.3)
        // 6 интерполированных километровых сплитов ровно по 1000м
        let fullSplits = result.metrics.splits.filter { $0.distanceMeters >= 999 }
        #expect(fullSplits.count >= 5)
    }

    @Test("SwimEngine computes SWOLF, CSS, pace stability and fatigue drift")
    func swimEngineAnalysis() throws {
        let workoutID = UUID()
        let laps: [SwimLap] = (0..<16).map { i in
            let fatigue = Double(i) / 15.0
            let dur = 20.0 + fatigue * 3.0
            let strokes = 16 + Int((fatigue * 2.0).rounded())
            return SwimLap(
                workoutID: workoutID,
                lapIndex: i,
                startOffsetSec: Double(i) * 25.0,
                distanceMeters: 25,
                durationSec: dur,
                restAfterSec: (i % 4 == 3) ? 15.0 : 0.0,
                strokeCount: strokes,
                strokeStyle: .freestyle
            )
        }

        let (metrics, enriched) = SwimEngine.analyze(workoutID: workoutID, poolLengthMeters: 25, laps: laps)
        #expect(enriched.count == 16)
        #expect(enriched[0].swolf == 36)
        #expect((metrics.avgSwolf ?? 0) > 37 && (metrics.avgSwolf ?? 0) < 40)
        #expect(metrics.totalRestSec == 60.0)
        #expect((metrics.fatigueSwolfDriftPercent ?? 0) > 5.0)
        #expect(metrics.dominantStrokeStyle == .freestyle)

        let css = try #require(SwimEngine.calculateCSSPacePer100m(time400Sec: 380, time200Sec: 180))
        #expect(abs(css - 100.0) < 0.01)
    }

    @Test("PerformanceEngine uses sex-specific Banister TRIMP and does not invent fake RPE=5")
    func performanceEngineAnalysis() throws {
        let maleProfile = AthleteProfile(maxHeartRate: 190, restingHeartRate: 50, biologicalSex: .male)
        let femaleProfile = AthleteProfile(maxHeartRate: 190, restingHeartRate: 50, biologicalSex: .female)
        let hrPoints = (0..<720).map { i in HRPoint(offsetSec: Double(i * 5), bpm: 155) }

        let maleTrimp = try #require(PerformanceEngine.calculateTRIMP(hrPoints: hrPoints, durationSec: 3600, avgHeartRate: 155, rpe: nil, profile: maleProfile))
        let femaleTrimp = try #require(PerformanceEngine.calculateTRIMP(hrPoints: hrPoints, durationSec: 3600, avgHeartRate: 155, rpe: nil, profile: femaleProfile))
        #expect(maleTrimp > 90 && maleTrimp < 180)
        #expect(femaleTrimp != maleTrimp)

        // Без HR и без RPE не должно выдумываться фиктивное TRIMP
        let missingTrimp = PerformanceEngine.calculateTRIMP(hrPoints: [], durationSec: 3600, avgHeartRate: nil, rpe: nil, profile: maleProfile)
        #expect(missingTrimp == nil)

        // Серия ATL/CTL должна продлеваться через дни отдыха до указанного endDay
        let calendar = Calendar(identifier: .gregorian)
        let start = Date(timeIntervalSince1970: 1_735_689_600) // 2025-01-01
        let endDay = calendar.date(byAdding: .day, value: 25, to: start)!
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = calendar.timeZone

        var workouts: [Workout] = []
        var biometrics: [DailyBiometrics] = []
        for day in 0..<20 {
            let date = calendar.date(byAdding: .day, value: day, to: start)!
            let key = df.string(from: date)
            if day % 2 == 0 {
                workouts.append(Workout(sportType: .skiSkate, startDate: date, endDate: date.addingTimeInterval(3600), durationSec: 3600, trimp: 100))
            }
            biometrics.append(DailyBiometrics(dateKey: key, restingHeartRateBpm: 50 + Double(day % 3), hrvSDNNMs: 65 + Double(day % 5) * 2, sleepTotalMinutes: 450 + Double(day % 4) * 15))
        }

        let series = PerformanceEngine.computeDailyPerformanceSeries(workouts: workouts, biometrics: biometrics, through: endDay, calendar: calendar)
        #expect(series.count == 26)
        // За 5 дней отдыха ATL должен снизиться
        #expect(series.last!.atl < series[19].atl)
        #expect(series[19].recoveryScore != nil)
    }

    @Test("Exporters generate valid CSV, GPX and AI Context")
    func exportersTest() {
        let w = Workout(
            sportType: .skiSkate,
            startDate: Date(timeIntervalSince1970: 1_736_000_000),
            endDate: Date(timeIntervalSince1970: 1_736_003_600),
            durationSec: 3600,
            distanceMeters: 15_000,
            elevationGainMeters: 220,
            avgHeartRate: 154,
            maxHeartRate: 176,
            trimp: 112,
            snowCondition: .fast
        )
        let track = WorkoutTrack(
            workoutID: w.id,
            gpsPoints: [GPSPoint(offsetSec: 0, latitude: 55.75, longitude: 37.61, altitudeMeters: 150, speedMps: 4.5)],
            hrPoints: [HRPoint(offsetSec: 0, bpm: 150)]
        )

        let csv = WorkoutExporters.exportWorkoutsCSV([w])
        #expect(csv.contains("ski_skate"))
        #expect(csv.contains("15000.0"))

        let gpx = WorkoutExporters.exportGPX(workout: w, track: track)
        #expect(gpx.contains("<gpxtpx:hr>150</gpxtpx:hr>"))

        let aiText = WorkoutExporters.exportAIContext(workout: w, skiMetrics: nil, segments: [], swimMetrics: nil, recentPerformance: nil)
        #expect(aiText.contains("PulseLab Workout Report"))
        #expect(aiText.contains("15.00 км"))
    }

    @Test("SkiWeatherEngine scores fast vs heavy ski conditions accurately")
    func skiWeatherEngineTest() {
        let fast = SkiWeatherEngine.assessGlide(temperatureC: -4.5, humidityPercent: 60, windSpeedMps: 2.0, snowfallCm: 0, precipitationMm: 0)
        #expect(fast.rating == .fast)
        #expect(fast.glideScore >= 85)

        let heavy = SkiWeatherEngine.assessGlide(temperatureC: 1.5, humidityPercent: 93, windSpeedMps: 8.5, snowfallCm: 1.8, precipitationMm: 1.0)
        #expect(heavy.rating == .heavy)
        #expect(heavy.glideScore <= 40)
        #expect(heavy.headline.contains("Тяжёлая погода"))
    }

    @Test("Walking is excluded from daily training load by default unless explicitly opted in")
    func walkingExcludedFromTrainingLoad() {
        let day = Date(timeIntervalSince1970: 1_736_000_000)
        let casualWalk = Workout(sportType: .walking, startDate: day, endDate: day.addingTimeInterval(3600), durationSec: 3600, trimp: 40)
        let optedInWalk = Workout(sportType: .walking, startDate: day, endDate: day.addingTimeInterval(3600), durationSec: 3600, trimp: 40, includeInTrainingLoad: true)
        let run = Workout(sportType: .running, startDate: day, endDate: day.addingTimeInterval(1800), durationSec: 1800, trimp: 60)

        let seriesDefault = PerformanceEngine.computeDailyPerformanceSeries(workouts: [casualWalk, run], biometrics: [])
        #expect(seriesDefault.first?.dailyTrimp == 60)

        let seriesOptIn = PerformanceEngine.computeDailyPerformanceSeries(workouts: [optedInWalk, run], biometrics: [])
        #expect(seriesOptIn.first?.dailyTrimp == 100)
    }

    @Test("LongTermProgressEngine detects aerobic improvement over months")
    func longTermProgressReport() throws {
        let cal = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01
        let early1 = cal.date(byAdding: .month, value: -4, to: now)!
        let early2 = cal.date(byAdding: .month, value: -3, to: now)!
        let recent1 = cal.date(byAdding: .month, value: -1, to: now)!
        let recent2 = now

        // Раньше: 10 км за 3600 с при пульсе 160; сейчас: 10 км за 3100 с при пульсе 155 -> явный рост эффективности!
        let workouts = [
            Workout(sportType: .running, startDate: early1, endDate: early1.addingTimeInterval(3600), durationSec: 3600, distanceMeters: 10_000, avgHeartRate: 160),
            Workout(sportType: .running, startDate: early2, endDate: early2.addingTimeInterval(3550), durationSec: 3550, distanceMeters: 10_000, avgHeartRate: 160),
            Workout(sportType: .running, startDate: recent1, endDate: recent1.addingTimeInterval(3150), durationSec: 3150, distanceMeters: 10_000, avgHeartRate: 155),
            Workout(sportType: .running, startDate: recent2, endDate: recent2.addingTimeInterval(3100), durationSec: 3100, distanceMeters: 10_000, avgHeartRate: 155)
        ]

        let report = LongTermProgressEngine.buildReport(workouts: workouts, biometrics: [], sport: .running, horizon: .oneYear, now: now, calendar: cal)
        #expect(report.totalWorkouts == 4)
        #expect(report.monthlyPoints.count == 4)
        #expect((report.efficiencyChangePercent ?? 0) > 10.0)
        #expect(report.insights.contains { $0.isPositive == true })
    }
}
