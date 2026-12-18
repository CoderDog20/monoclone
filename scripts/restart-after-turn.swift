import AppKit
import Darwin
import Foundation

// Run outside MonoClone so closing its old process cannot cancel the relaunch.
let arguments = CommandLine.arguments
let inspect = arguments.contains("--inspect")
let values = arguments.dropFirst().filter { $0 != "--inspect" }
guard values.count == 2, let parentPID = Int32(values.first!) else {
    print("Usage: restart-after-turn [--inspect] <agent-pid> <latest-app>")
    exit(2)
}
let target = URL(fileURLWithPath: values.last!)
func instances() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == "app.monoclone.MonoClone" }
}
func note(_ text: String) { print(Date().description + " " + text); fflush(stdout) }
if inspect {
    note("Waiting target: \(parentPID). App: \(target.path)")
    for app in instances() { note("Running MonoClone PID \(app.processIdentifier)") }
    exit(FileManager.default.fileExists(atPath: target.path) ? 0 : 1)
}
while Darwin.kill(parentPID, 0) == 0 { Thread.sleep(forTimeInterval: 0.25) }
// Allow the old app's completion callback to finish saving the conversation.
Thread.sleep(forTimeInterval: 3)
for app in instances() { note("Requesting quit: \(app.processIdentifier)"); app.terminate() }
let deadline = Date().addingTimeInterval(10)
while !instances().isEmpty && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
for app in instances() { note("Closing remaining instance: \(app.processIdentifier)"); app.forceTerminate() }
var opened = false
var failed = false
let configuration = NSWorkspace.OpenConfiguration()
configuration.activates = true
NSWorkspace.shared.openApplication(at: target, configuration: configuration) { application, error in
    if let error { note("Open failed: \(error.localizedDescription)"); failed = true }
    else { note("Opened latest MonoClone PID \(application?.processIdentifier ?? 0)") }
    opened = true
}
let openDeadline = Date().addingTimeInterval(30)
while !opened && Date() < openDeadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
exit(opened && !failed ? 0 : 1)
