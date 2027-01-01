/// The iPhone app's entry point. Blood owns the app, as on the Mac: `todo_start` runs
/// `todo.launch`, which hands the state to `BloodApp`.
@main
enum Start {
    static func main() {
        todo_start()
        checkTrap() // Only reached if starting failed.
    }
}
