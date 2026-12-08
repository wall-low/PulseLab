import Foundation
import HealthKit
import CoreLocation
import CoreMotion
import WatchConnectivity
import Observation
import PulseLabCore

/// Потокобезопасный флаг паузы для передачи состояния в фоновый CoreMotion-поток.
private final class MotionPauseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var paused = false

    func setPaused(_ value: Bool) {
        lock.lock()
        paused = value
        lock.unlock()
    }

    var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }
}

/// Менеджер записи лыжной тренировки на Apple Watch (режим Ski Pro).
/// Использует реальное время builder.elapsedTime, корректно сбрасывает GPS/CoreMotion на паузах,
/// дожидается записи всех GPS-чанков до finishRoute и гарантированно доставляет метаданные на iPhone.
@MainActor
@Observable
public final class SkiWorkoutManager: NSObject {
    public var isRunning = false
    public var isPaused = false
    public var showSummary = false

    public var selectedSport: SportType = .skiSkate
    public var selectedSnow: SnowCondition = .normal

    // Live-метрики для экрана Ski Pro
    public var elapsedSec: Double = 0
    public var distanceMeters: Double = 0
    public var currentSpeedKmh: Double = 0
    public var avgSpeedKmh: Double = 0
    public var heartRateBpm: Double = 0
    public var avgHeartRateBpm: Double = 0
    public var elevationGainMeters: Double = 0
    public var currentGradePercent: Double = 0
    public var liveSEI: Double?
    public var liveCadencePerMin: Double = 0
    public var lapCount: Int = 1
    public var lastSummaryMotion: SkiMotionSummary?
    public var errorMessage: String?

    private let healthStore = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var routeBuilder: HKWorkoutRouteBuilder?
    private let locationManager = CLLocationManager()
    private let motionPauseFlag = MotionPauseFlag()

    private var timer: Timer?
    private var lastLocation: CLLocation?
    private var lastRefAltitude: Double?
    private var hrSamples: [Double] = []
    private var motionBuckets: [Double] = []
    private var motionActiveSeconds: Double = 0
    private var motionTask: Task<Void, Never>?
    private var lastRouteInsertTask: Task<Void, Never>?

    private static let pendingTransfersKey = "pulselab_pending_wc_transfers"

    public override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.activityType = .fitness
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    public func requestPermissions() async {
        let shareTypes: Set<HKSampleType> = [
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute()
        ]
        var readTypes: Set<HKObjectType> = [
            HKQuantityType(.heartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.distanceWalkingRunning)
        ]
        if #available(watchOS 11.0, *) {
            readTypes.insert(HKQuantityType(.distanceCrossCountrySkiing))
            readTypes.insert(HKQuantityType(.crossCountrySkiingSpeed))
        }
        try? await healthStore.requestAuthorization(toShare: shareTypes, read: readTypes)
        locationManager.requestWhenInUseAuthorization()
    }

    public func startSkiWorkout(sport: SportType, snow: SnowCondition) async {
        self.selectedSport = sport
        self.selectedSnow = snow
        resetMetrics()

        await requestPermissions()

        let config = HKWorkoutConfiguration()
        config.activityType = .crossCountrySkiing
        config.locationType = .outdoor

        do {
            let newSession = try HKWorkoutSession(healthStore: healthStore, configuration: config)
            let newBuilder = newSession.associatedWorkoutBuilder()
            newBuilder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: config)

            newSession.delegate = self
            newBuilder.delegate = self

            self.session = newSession
            self.builder = newBuilder
            self.routeBuilder = HKWorkoutRouteBuilder(healthStore: healthStore, device: nil)

            let now = Date()
            newSession.startActivity(with: now)
            try await newBuilder.beginCollection(at: now)

            motionPauseFlag.setPaused(false)
            locationManager.startUpdatingLocation()
            startMotionCollection()
            startTimer()

            self.isRunning = true
            self.isPaused = false
            self.showSummary = false
        } catch {
            self.errorMessage = "Не удалось запустить: \(error.localizedDescription)"
        }
    }

    public func togglePause() {
        guard let session else { return }
        if isPaused {
            session.resume()
        } else {
            session.pause()
        }
    }

    public func markLap() {
        lapCount += 1
        guard let builder else { return }
        let now = Date()
        let event = HKWorkoutEvent(type: .lap, dateInterval: DateInterval(start: now, end: now), metadata: nil)
        builder.addWorkoutEvents([event]) { _, _ in }
    }

    public func endWorkout() async {
        timer?.invalidate()
        timer = nil
        motionTask?.cancel()
        motionTask = nil
        locationManager.stopUpdatingLocation()

        session?.end()
        let endDate = Date()

        // Дожидаемся завершения цепочки всех insertRouteData перед финализацией трека
        await lastRouteInsertTask?.value
        lastRouteInsertTask = nil

        let motionSummary = buildMotionSummary()
        self.lastSummaryMotion = motionSummary

        var savedWorkoutID: UUID?
        if let builder {
            do {
                try await builder.endCollection(at: endDate)
                if let workout = try await builder.finishWorkout() {
                    savedWorkoutID = workout.uuid
                    if let routeBuilder {
                        _ = try await routeBuilder.finishRoute(with: workout, metadata: nil)
                    }
                }
            } catch {
                self.errorMessage = "Ошибка сохранения тренировки: \(error.localizedDescription)"
            }
        }

        if let id = savedWorkoutID {
            enqueueOrSendMetadataToIPhone(workoutID: id, motion: motionSummary)
        }

        self.isRunning = false
        self.isPaused = false
        self.showSummary = true
        self.session = nil
        self.builder = nil
        self.routeBuilder = nil
    }

    public var heartRateZone: Int {
        // Зоны по резерву пульса (метод Карвонена, синхронизируются с настройками iPhone)
        let hrMax = UserDefaults.standard.double(forKey: "watch_hr_max")
        let hrRest = UserDefaults.standard.double(forKey: "watch_hr_rest")
        let effectiveMax = hrMax >= 120 ? hrMax : 198.0
        let effectiveRest = hrRest >= 35 ? hrRest : 59.0
        let reserve = max(20.0, effectiveMax - effectiveRest)
        let hrr = (heartRateBpm - effectiveRest) / reserve
        switch hrr {
        case ..<0.60: return 1
        case 0.60..<0.70: return 2
        case 0.70..<0.80: return 3
        case 0.80..<0.90: return 4
        default: return 5
        }
    }

    public func submitPostWorkoutRPE(_ rpe: Int) {
        guard rpe >= 1 && rpe <= 10 else { return }
        if WCSession.default.activationState == .activated {
            WCSession.default.transferUserInfo([
                "type": "watch_workout_rpe",
                "rpe": rpe,
                "timestamp": Date().timeIntervalSince1970
            ])
        }
    }

    // MARK: - Private

    private func resetMetrics() {
        elapsedSec = 0
        distanceMeters = 0
        currentSpeedKmh = 0
        avgSpeedKmh = 0
        heartRateBpm = 0
        avgHeartRateBpm = 0
        elevationGainMeters = 0
        currentGradePercent = 0
        liveSEI = nil
        liveCadencePerMin = 0
        lapCount = 1
        lastLocation = nil
        lastRefAltitude = nil
        hrSamples = []
        motionBuckets = []
        motionActiveSeconds = 0
        lastRouteInsertTask = nil
        errorMessage = nil
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning, let builder = self.builder else { return }
                // Используем точное активное время HKLiveWorkoutBuilder вместо счётчика тиков
                self.elapsedSec = builder.elapsedTime
                if self.elapsedSec > 5 {
                    self.avgSpeedKmh = (self.distanceMeters / self.elapsedSec) * 3.6
                }
            }
        }
    }

    /// Экспериментальная оценка ритма движения запястья через CMBatchedSensorManager.deviceMotionUpdates()
    /// (использует userAcceleration без гравитации, независимые 15-секундные окна и учёт пауз).
    private func startMotionCollection() {
        guard CMBatchedSensorManager.isDeviceMotionSupported else { return }
        let pauseFlag = self.motionPauseFlag
        motionTask = Task.detached(priority: .utility) { [weak self] in
            let manager = CMBatchedSensorManager()
            do {
                var lastPeakTime: Double = 0
                var bucketStartTime: Double = 0
                var bucketIntervals: [Double] = []

                for try await batch in manager.deviceMotionUpdates() {
                    if pauseFlag.isPaused {
                        lastPeakTime = 0
                        bucketStartTime = 0
                        bucketIntervals.removeAll()
                        continue
                    }

                    for sample in batch {
                        let t = sample.timestamp
                        if bucketStartTime == 0 { bucketStartTime = t }

                        // userAcceleration – ускорение без гравитации (в единицах g)
                        let ua = sample.userAcceleration
                        let mag = sqrt(ua.x * ua.x + ua.y * ua.y + ua.z * ua.z)

                        // Порог пика динамического маха рукой (> 0.95g, рефрактерный период 0.55с)
                        if mag > 0.95 && (t - lastPeakTime) > 0.55 {
                            if lastPeakTime > 0 {
                                let dt = t - lastPeakTime
                                if dt >= 0.55 && dt <= 3.0 {
                                    bucketIntervals.append(dt)
                                }
                            }
                            lastPeakTime = t
                        }

                        // Закрываем независимое 15-секундное окно
                        if (t - bucketStartTime) >= 15.0 {
                            let windowSec = t - bucketStartTime
                            if bucketIntervals.count >= 4 {
                                let avgDt = bucketIntervals.reduce(0, +) / Double(bucketIntervals.count)
                                let cadence = 60.0 / avgDt
                                await MainActor.run { [weak self] in
                                    self?.liveCadencePerMin = cadence
                                    self?.motionBuckets.append(cadence)
                                    self?.motionActiveSeconds += windowSec
                                }
                            }
                            bucketStartTime = t
                            bucketIntervals.removeAll()
                        }
                    }
                }
            } catch {
                // Остановка при завершении тренировки
            }
        }
    }

    private func buildMotionSummary() -> SkiMotionSummary? {
        guard motionBuckets.count >= 3 else { return nil }
        let mean = motionBuckets.reduce(0, +) / Double(motionBuckets.count)
        let peak = motionBuckets.max() ?? mean
        let variance = motionBuckets.reduce(0) { $0 + pow($1 - mean, 2) } / Double(motionBuckets.count)
        let cv = mean > 0 ? (sqrt(variance) / mean) * 100.0 : nil

        let q = max(1, motionBuckets.count / 4)
        let firstQ = motionBuckets.prefix(q).reduce(0, +) / Double(q)
        let lastQ = motionBuckets.suffix(q).reduce(0, +) / Double(q)
        let fade = firstQ > 0 ? ((firstQ - lastQ) / firstQ) * 100.0 : nil

        return SkiMotionSummary(
            avgCadencePerMin: mean,
            peakCadencePerMin: peak,
            rhythmStabilityCVPercent: cv,
            cadenceFadePercent: fade,
            sampleRateHz: 200,
            analyzedMinutes: motionActiveSeconds / 60.0
        )
    }

    private func enqueueOrSendMetadataToIPhone(workoutID: UUID, motion: SkiMotionSummary?) {
        var info: [String: String] = [
            "workout_id": workoutID.uuidString,
            "sport_type": selectedSport.rawValue,
            "snow_condition": selectedSnow.rawValue
        ]
        if let motion, let data = try? JSONEncoder().encode(motion), let json = String(data: data, encoding: .utf8) {
            info["motion_summary_json"] = json
        }

        if WCSession.default.activationState == .activated {
            WCSession.default.transferUserInfo(info)
        } else {
            var queue = (UserDefaults.standard.array(forKey: Self.pendingTransfersKey) as? [[String: String]]) ?? []
            queue.append(info)
            UserDefaults.standard.set(queue, forKey: Self.pendingTransfersKey)
        }
    }

    fileprivate func flushPendingTransfers() {
        guard WCSession.default.activationState == .activated else { return }
        guard let queue = UserDefaults.standard.array(forKey: Self.pendingTransfersKey) as? [[String: String]], !queue.isEmpty else {
            return
        }
        for item in queue {
            WCSession.default.transferUserInfo(item)
        }
        UserDefaults.standard.removeObject(forKey: Self.pendingTransfersKey)
    }
}

extension SkiWorkoutManager: HKWorkoutSessionDelegate {
    nonisolated public func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor in
            switch toState {
            case .paused:
                self.isPaused = true
                self.motionPauseFlag.setPaused(true)
                // Сбрасываем опорную точку GPS, чтобы после возобновления не приплюсовался разрыв паузы
                self.lastLocation = nil
                self.lastRefAltitude = nil
            case .running:
                self.isPaused = false
                self.motionPauseFlag.setPaused(false)
            default:
                break
            }
        }
    }

    nonisolated public func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.errorMessage = error.localizedDescription
        }
    }
}

extension SkiWorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated public func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated public func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        guard collectedTypes.contains(HKQuantityType(.heartRate)),
              let stats = workoutBuilder.statistics(for: HKQuantityType(.heartRate)),
              let bpm = stats.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute())) else {
            return
        }
        Task { @MainActor in
            self.heartRateBpm = bpm
            self.hrSamples.append(bpm)
            self.avgHeartRateBpm = self.hrSamples.reduce(0, +) / Double(self.hrSamples.count)
        }
    }
}

extension SkiWorkoutManager: CLLocationManagerDelegate {
    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let valid = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 30 }
        guard !valid.isEmpty else { return }

        Task { @MainActor in
            guard self.isRunning, !self.isPaused else { return }

            if let rb = self.routeBuilder {
                let previous = self.lastRouteInsertTask
                self.lastRouteInsertTask = Task {
                    await previous?.value
                    _ = try? await rb.insertRouteData(valid)
                }
            }

            for loc in valid {
                if let prev = self.lastLocation {
                    let dt = loc.timestamp.timeIntervalSince(prev.timestamp)
                    let d = loc.distance(from: prev)
                    if dt > 0 && dt <= 12.0 && d > 0.5 && d < 80 {
                        let spd = max(0, loc.speed >= 0 ? loc.speed : d / dt)
                        if spd >= 0.8 {
                            self.distanceMeters += d
                            if d >= 5 && loc.verticalAccuracy >= 0 && loc.verticalAccuracy <= 25 {
                                let dh = loc.altitude - prev.altitude
                                let rawGrade = (dh / d) * 100.0
                                self.currentGradePercent = self.currentGradePercent * 0.7 + max(-20, min(20, rawGrade)) * 0.3
                            }
                        }
                    }
                }
                if loc.verticalAccuracy >= 0 && loc.verticalAccuracy <= 25 {
                    if let refAlt = self.lastRefAltitude {
                        let diff = loc.altitude - refAlt
                        if diff >= 2.5 {
                            self.elevationGainMeters += diff
                            self.lastRefAltitude = loc.altitude
                        } else if diff <= -2.5 {
                            self.lastRefAltitude = loc.altitude
                        }
                    } else {
                        self.lastRefAltitude = loc.altitude
                    }
                }

                let spd = max(0, loc.speed)
                self.currentSpeedKmh = spd * 3.6
                if self.heartRateBpm > 50 && spd > 0.8 {
                    let adj = SkiEngine.gradeAdjustedSpeed(speedMps: spd, gradePercent: self.currentGradePercent)
                    self.liveSEI = (adj * 60.0) / self.heartRateBpm
                }
                self.lastLocation = loc
            }
        }
    }
}

extension SkiWorkoutManager: WCSessionDelegate {
    nonisolated public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated {
            Task { @MainActor in
                self.flushPendingTransfers()
            }
        }
    }

    nonisolated public func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let hrMax = applicationContext["hrMax"] as? Double, hrMax >= 120 {
            UserDefaults.standard.set(hrMax, forKey: "watch_hr_max")
        }
        if let hrRest = applicationContext["hrRest"] as? Double, hrRest >= 35 {
            UserDefaults.standard.set(hrRest, forKey: "watch_hr_rest")
        }
    }
}
