/// The iPhone app's entry point. Blood owns the app, as on the Mac: `app_start`, from `build.sh`, calls
/// the start function the app exports, which hands the state to `BloodApp`.
@main
enum Start {
    static func main() {
        app_start()
        checkTrap() // Only reached if starting failed.
    }
}
