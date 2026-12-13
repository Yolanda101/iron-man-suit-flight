import Foundation

@main enum FlightChecks {
    static func main() {
        RigidBodyChecks().testGameFlightRegression()
        PoweredSuitFlightChecks().testGameFlightRegression()
        JarvisFlightChecks().testGameFlightRegression()
        ControllerChecks().testController()
        print("SuitFlight: \(FlightRegression.assertions) checks, \(FlightRegression.failures) failures")
        if FlightRegression.failures > 0 { exit(1) }
    }
}
