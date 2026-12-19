import Foundation
import CoreLocation
import Combine

final class LocationSimulationSession: ObservableObject {
    static let shared = LocationSimulationSession()

    @Published private(set) var isActive = false
    @Published private(set) var coordinate: CLLocationCoordinate2D?
    @Published private(set) var routeCoordinates: [CLLocationCoordinate2D]?
    @Published private(set) var hasReachedRouteDestination = false
    private(set) var routeTravelMode: RouteTravelMode = .driving
    private(set) var routeSegmentSpeeds: [CLLocationSpeed]?
    private var resendTimer: Timer?
    private var resendOperation: (() -> Void)?
    private var routeID: UUID?
    private var resumeRoute: CheckedContinuation<Bool, Never>?
    private var isPaused = false
    private var routeProgress = 0.0
    private var routeMetrics: KeepAliveActivityAttributes.RouteMetrics?
    private var activity: KeepAliveLiveActivity.Session?
    private var lastRouteActivityUpdate = Date()
    /// Pas ajoutés à Apple Santé pendant un itinéraire à pied (nil sinon).
    private var walkingStepRecorder: WalkingStepRecorder?

    private init() {}

    private func start(at coordinate: CLLocationCoordinate2D, work: KeepAliveLiveActivity.Work) {
        self.coordinate = coordinate
        isPaused = false
        let detail = work == .location ? String(localized: "Holding a fixed position") : nil
        let progress = work == .route ? routeProgress : nil
        if isActive {
            KeepAliveLiveActivity.update(activity, work: work, detail: detail, isPaused: false,
                                         routeProgress: progress, routeMetrics: routeMetrics)
        } else {
            isActive = true
            activity = KeepAliveLiveActivity.start(work, detail: detail, routeProgress: progress, routeMetrics: routeMetrics)
            BackgroundAudioManager.shared.requestStart()
            BackgroundLocationManager.shared.requestStart()
        }
        KeepAliveLiveActivity.requestFirstBackgroundAlert(activity)
    }

    func startResending(at coordinate: CLLocationCoordinate2D, _ operation: @escaping () -> Void) {
        start(at: coordinate, work: .location)
        repeatLocationUpdate(operation)
    }

    func holdRouteDestination(at coordinate: CLLocationCoordinate2D, _ operation: @escaping () -> Void) {
        if let recorder = walkingStepRecorder {
            let total = routeMetrics?.distance ?? 0
            let previous = min(1, max(0, routeProgress))
            if total > 0 && previous < 1 {
                recorder.add(distanceMeters: (1 - previous) * total)
            }
            recorder.finish()
            walkingStepRecorder = nil
        }
        routeID = nil
        self.coordinate = coordinate
        hasReachedRouteDestination = true
        routeProgress = 1
        isPaused = false
        updateRouteActivity()
        repeatLocationUpdate(operation)
    }

    private func repeatLocationUpdate(_ operation: @escaping () -> Void) {
        pauseResending()
        resendOperation = operation
        let timer = Timer(timeInterval: 4, repeats: true) { _ in operation() }
        RunLoop.main.add(timer, forMode: .common)
        resendTimer = timer
    }

    func startRoute(at coordinate: CLLocationCoordinate2D, coordinates: [CLLocationCoordinate2D],
                    travelMode: RouteTravelMode, segmentSpeeds: [CLLocationSpeed]?,
                    distance: CLLocationDistance, duration: TimeInterval) -> UUID {
        walkingStepRecorder?.finish()
        walkingStepRecorder = (travelMode == .walking) ? WalkingStepRecorder() : nil
        pauseResending()
        resendOperation = nil
        hasReachedRouteDestination = false
        let routeID = UUID()
        self.routeID = routeID
        routeTravelMode = travelMode
        routeSegmentSpeeds = segmentSpeeds
        routeMetrics = .init(distance: distance, duration: duration)
        routeProgress = 0
        routeCoordinates = coordinates
        lastRouteActivityUpdate = Date()
        start(at: coordinate, work: .route)
        return routeID
    }

    func isCurrentRoute(_ routeID: UUID) -> Bool {
        self.routeID == routeID
    }

    func clearRoute() {
        walkingStepRecorder?.finish()
        walkingStepRecorder = nil
        routeID = nil
        routeCoordinates = nil
        routeSegmentSpeeds = nil
        hasReachedRouteDestination = false
        routeProgress = 0
        isPaused = false
        routeMetrics = nil
        resumeRoute?.resume(returning: false)
        resumeRoute = nil
    }

    func pauseResending() {
        resendTimer?.invalidate()
        resendTimer = nil
    }

    func resumeResending() {
        guard isActive, let resendOperation else { return }
        resendOperation()
        repeatLocationUpdate(resendOperation)
    }

    @MainActor
    func waitUntilPlaying(_ routeID: UUID) async -> Bool {
        guard isCurrentRoute(routeID) else { return false }
        guard isPaused else { return true }
        return await withCheckedContinuation { resumeRoute = $0 }
    }

    @MainActor
    func setPaused(_ paused: Bool, activityID: String) {
        guard routeID != nil, activity?.id == activityID, isPaused != paused else { return }
        isPaused = paused
        if !paused {
            resumeRoute?.resume(returning: true)
            resumeRoute = nil
        }
        updateRouteActivity()
    }

    @MainActor
    func clear(activityID: String) async throws {
        guard isActive, activity?.id == activityID else { return }
        stop()
        let code = await withCheckedContinuation { continuation in
            LocationSimulationCommandQueue.shared.async {
                continuation.resume(returning: clear_simulated_location())
            }
        }
        guard code == 0 else {
            throw NSError(domain: "Notes", code: Int(code), userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Could not clear simulated location.")
            ])
        }
    }

    func updateCoordinate(_ coordinate: CLLocationCoordinate2D, progress: Double) {
        let previous = min(1, max(0, routeProgress))
        let current = min(1, max(0, progress))
        if current > previous, let recorder = walkingStepRecorder {
            let total = routeMetrics?.distance ?? 0
            if total > 0 {
                recorder.add(distanceMeters: (current - previous) * total)
            }
        }
        self.coordinate = coordinate
        routeProgress = progress
        let now = Date()
        guard activity != nil,
              now.timeIntervalSince(lastRouteActivityUpdate) >= 5 else { return }
        lastRouteActivityUpdate = now
        updateRouteActivity()
    }

    private func updateRouteActivity() {
        KeepAliveLiveActivity.update(activity, work: .route, isPaused: isPaused,
                                     routeProgress: routeProgress, routeMetrics: routeMetrics)
    }

    func stop() {
        pauseResending()
        resendOperation = nil
        clearRoute()
        guard isActive else { return }
        isActive = false
        coordinate = nil
        KeepAliveLiveActivity.end(activity)
        activity = nil
        BackgroundAudioManager.shared.requestStop()
        BackgroundLocationManager.shared.requestStop()
    }
}
