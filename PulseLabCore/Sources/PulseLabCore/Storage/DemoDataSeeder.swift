import Foundation

/// Генератор реалистичных тренировок (лыжи коньком, плавание, бег) и биометрии за 30 дней для предпросмотра на Mac.
public enum DemoDataSeeder {
    public static func seedIfEmpty(repository: PulseLabRepository) throws {
        let existing = try repository.fetchWorkouts(limit: 1)
        guard existing.isEmpty else { return }
        try seed(repository: repository)
    }

    public static func seed(repository: PulseLabRepository) throws {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")

        try repository.saveAthleteProfile(AthleteProfile(
            maxHeartRate: 192,
            restingHeartRate: 48,
            thresholdHeartRate: 174,
            biologicalSex: .male,
            cssPacePer100mSec: 98
        ))

        for offset in stride(from: -29, through: 0, by: 1) {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let key = df.string(from: day)
            let wave = sin(Double(offset) / 4.0)

            try repository.upsertDailyBiometrics(DailyBiometrics(
                dateKey: key,
                restingHeartRateBpm: 48.0 - wave * 2.5,
                hrvSDNNMs: 68.0 + wave * 9.0,
                sleepTotalMinutes: 455.0 + wave * 30.0,
                sleepDeepMinutes: 95.0 + wave * 12.0,
                sleepREMMinutes: 105.0 + wave * 15.0,
                sleepCoreMinutes: 255.0,
                respiratoryRate: 13.8,
                vo2Max: 56.5 + Double(offset + 30) * 0.04,
                updatedAt: day
            ))

            let idx = offset + 30
            if idx % 3 == 0 {
                try createDemoSkiWorkout(on: day, index: idx, repository: repository)
            } else if idx % 3 == 1 {
                try createDemoSwimWorkout(on: day, index: idx, repository: repository)
            } else if idx % 6 == 2 {
                try createDemoRunWorkout(on: day, index: idx, repository: repository)
            }
        }

        try AnalysisOrchestrator.recomputePerformanceHistory(repository: repository)
    }

    private static func createDemoSkiWorkout(on day: Date, index: Int, repository: PulseLabRepository) throws {
        let id = UUID()
        let start = day.addingTimeInterval(9 * 3600)
        let duration = 3300.0 + Double((index % 4) * 300)
        let steps = Int(duration) / 2 // 1 точка каждые 2 секунды

        var gps: [GPSPoint] = []
        var hr: [HRPoint] = []
        var lat = 55.8200
        let lon = 37.4500
        var alt = 165.0
        var totalDist = 0.0

        let formBoost = 1.0 + Double(index) * 0.0025
        for s in 0..<steps {
            let t = Double(s * 2)
            let phase = (s % 300)
            let speed: Double
            let grade: Double
            let bpm: Double

            if phase < 100 {
                speed = 5.1 * formBoost
                grade = 0.0
                bpm = 148 + Double(s) / Double(steps) * 6
            } else if phase < 200 {
                speed = 3.4 * formBoost
                grade = 0.055
                bpm = 167 + Double(s) / Double(steps) * 5
            } else {
                speed = 7.4
                grade = -0.055
                bpm = 136
            }

            let d = speed * 2.0
            totalDist += d
            lat += d / 111_320.0
            alt += d * grade
            gps.append(GPSPoint(offsetSec: t, latitude: lat, longitude: lon, altitudeMeters: alt, speedMps: speed))
            if s % 3 == 0 {
                hr.append(HRPoint(offsetSec: t, bpm: bpm))
            }
        }

        let avgHR = hr.map(\.bpm).reduce(0, +) / Double(max(1, hr.count))
        let maxHR = hr.map(\.bpm).max() ?? 178
        let conditions: [SnowCondition] = [.fast, .normal, .fresh, .normal]

        let workout = Workout(
            id: id,
            sportType: .skiSkate,
            startDate: start,
            endDate: start.addingTimeInterval(duration),
            durationSec: duration,
            distanceMeters: totalDist,
            avgHeartRate: avgHR,
            maxHeartRate: maxHR,
            activeEnergyKcal: duration * 0.22,
            snowCondition: conditions[index % conditions.count],
            temperatureCelsius: -6.0 + Double(index % 5),
            notes: "Коньковый ход, рабочий темп по кругам",
            sourceApp: "PulseLab Demo",
            updatedAt: start
        )
        try repository.upsertWorkout(workout)
        try repository.saveTrack(WorkoutTrack(workoutID: id, gpsPoints: gps, hrPoints: hr))
        try AnalysisOrchestrator.analyzeWorkout(id: id, repository: repository)

        // Сохраняем реалистичную погоду для каждой демо-тренировки (от -15 °C до +1 °C, разный ветер и снег)
        let demoTemps: [Double] = [-5.0, -3.5, 0.8, -14.5, -6.2, -1.2, -4.0, -9.5, 1.2, -5.8]
        let demoSnows: [Double] = [0.0, 0.0, 0.8, 0.0, 0.0, 1.8, 0.0, 0.2, 0.5, 0.0]
        let demoHums: [Double] = [68, 72, 92, 62, 65, 88, 70, 76, 94, 66]
        let demoWinds: [Double] = [2.2, 3.0, 6.5, 4.1, 1.8, 5.4, 2.5, 3.8, 7.2, 2.0]
        let t = demoTemps[index % demoTemps.count]
        let sn = demoSnows[index % demoSnows.count]
        let h = demoHums[index % demoHums.count]
        let w = demoWinds[index % demoWinds.count]
        let assessment = SkiWeatherEngine.assessGlide(temperatureC: t, humidityPercent: h, windSpeedMps: w, snowfallCm: sn, precipitationMm: sn > 0 ? 0.5 : 0)
        try repository.saveWorkoutWeather(WorkoutWeather(
            workoutID: id,
            temperatureC: t,
            humidityPercent: h,
            windSpeedMps: w,
            snowfallCm: sn,
            precipitationMm: sn > 0 ? 0.5 : 0,
            glideScore: assessment.glideScore,
            glideRating: assessment.rating,
            summary: assessment.headline,
            fetchedAt: start
        ))
    }

    private static func createDemoSwimWorkout(on day: Date, index: Int, repository: PulseLabRepository) throws {
        let id = UUID()
        let start = day.addingTimeInterval(18 * 3600)
        let lapCount = 60 // 1500м в 25м бассейне
        var laps: [SwimLap] = []
        var offset = 0.0
        var hr: [HRPoint] = []

        let improve = Double(index) * 0.03
        for i in 0..<lapCount {
            let fatigue = Double(i) / Double(lapCount)
            let dur = max(18.0, 23.0 - improve + fatigue * 2.2)
            let strokes = max(14, 17 + Int((fatigue * 2.0).rounded()))
            let rest = (i % 8 == 7) ? 20.0 : 0.0
            let bpm = 134.0 + fatigue * 14.0
            laps.append(SwimLap(
                workoutID: id,
                lapIndex: i,
                startOffsetSec: offset,
                distanceMeters: 25,
                durationSec: dur,
                restAfterSec: rest,
                strokeCount: strokes,
                strokeStyle: (i % 10 == 9) ? .backstroke : .freestyle,
                avgHeartRate: bpm
            ))
            hr.append(HRPoint(offsetSec: offset, bpm: bpm))
            offset += dur + rest
        }

        let workout = Workout(
            id: id,
            sportType: .swimPool,
            startDate: start,
            endDate: start.addingTimeInterval(offset),
            durationSec: offset,
            distanceMeters: Double(lapCount) * 25.0,
            avgHeartRate: 141,
            maxHeartRate: 158,
            activeEnergyKcal: 480,
            poolLengthMeters: 25,
            notes: "Серии 8×25 + техника",
            sourceApp: "PulseLab Demo",
            updatedAt: start
        )
        try repository.upsertWorkout(workout)
        try repository.saveTrack(WorkoutTrack(workoutID: id, hrPoints: hr))
        try repository.replaceSwimLaps(workoutID: id, laps: laps)
        try AnalysisOrchestrator.analyzeWorkout(id: id, repository: repository)
    }

    private static func createDemoRunWorkout(on day: Date, index: Int, repository: PulseLabRepository) throws {
        let id = UUID()
        let start = day.addingTimeInterval(7 * 3600 + 1800)
        let duration = 2700.0
        let hr = (0..<540).map { i in HRPoint(offsetSec: Double(i * 5), bpm: 146 + Double(i % 10)) }
        let workout = Workout(
            id: id,
            sportType: .running,
            startDate: start,
            endDate: start.addingTimeInterval(duration),
            durationSec: duration,
            movingDurationSec: duration,
            distanceMeters: 9_200,
            elevationGainMeters: 65,
            avgHeartRate: 150,
            maxHeartRate: 164,
            activeEnergyKcal: 610,
            notes: "Аэробный кросс",
            sourceApp: "PulseLab Demo",
            updatedAt: start
        )
        try repository.upsertWorkout(workout)
        try repository.saveTrack(WorkoutTrack(workoutID: id, hrPoints: hr))
        try AnalysisOrchestrator.analyzeWorkout(id: id, repository: repository)
    }
}
