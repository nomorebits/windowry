// SPDX-License-Identifier: GPL-3.0-or-later
// Invoked by update-local.sh after verification of both signatures.
import AppKit

let app = "/Applications/Windowry.app"
let bundleID = "io.github.nomorebits.windowry"

struct Status: Decodable {
    let version: String
    let accessibilityTrusted: Bool
    let screenRecordingTrusted: Bool

    func report(_ step: String) {
        print("\(step) Windowry \(version) — Accessibility: \(accessibilityTrusted), Screen Recording: \(screenRecordingTrusted)")
    }
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func runningCopy() -> NSRunningApplication? {
    let copies = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    guard copies.count <= 1, copies.allSatisfy({ $0.bundleURL?.path == app }) else {
        fail("Quit other copies of Windowry before updating.")
    }
    return copies.first
}

func quit(_ copy: NSRunningApplication) {
    guard copy.terminate() else { fail("Windowry declined to quit.") }
    let deadline = Date().addingTimeInterval(10)
    while !copy.isTerminated, Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    guard copy.isTerminated else { fail("Windowry did not quit in time.") }
}

func readStatus() -> Status? {
    // Decode only permission flags and version. Never log window titles.
    let cli = Process()
    let pipe = Pipe()
    cli.executableURL = URL(fileURLWithPath: app + "/Contents/CLI/windowry")
    cli.arguments = ["--json", "status"]
    cli.standardOutput = pipe
    cli.standardError = FileHandle.nullDevice
    do { try cli.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    cli.waitUntilExit()
    guard cli.terminationStatus == 0 else { return nil }
    return try? JSONDecoder().decode(Status.self, from: data)
}

func launch() -> Status? {
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-n", app, "--args", "--settings"]
    do { try open.run() } catch { return nil }
    open.waitUntilExit()
    guard open.terminationStatus == 0 else { return nil }
    let deadline = Date().addingTimeInterval(12)
    repeat {
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        if runningCopy() != nil, let status = readStatus() { return status }
    } while Date() < deadline
    return nil
}

guard CommandLine.arguments.count == 2,
      let staged = CommandLine.arguments.last,
      staged.range(of: #"^/Applications/\.Windowry-update\.[a-zA-Z0-9]+/Windowry\.app$"#, options: .regularExpression) != nil,
      Bundle(path: staged)?.bundleIdentifier == bundleID
else {
    fail("Use Scripts/update-local.sh to stage a verified local build.")
}

guard let before = runningCopy() == nil ? launch() : readStatus() else {
    fail("Could not verify the installed app before updating.")
}

before.report("Before")
guard let original = runningCopy() else { fail("Windowry exited before the update.") }
quit(original)
guard renamex_np(app, staged, UInt32(RENAME_SWAP)) == 0 else {
    _ = launch()
    fail("Unable to swap the app bundles.")
}

guard let after = launch() else {
    if let copy = runningCopy() { quit(copy) }
    guard renamex_np(app, staged, UInt32(RENAME_SWAP)) == 0 else {
        fail("Rollback failed. Restore the ZIP backup.")
    }
    _ = launch()
    fail("The new app did not respond. Restored the previous installation.")
}

after.report("After")
if (before.accessibilityTrusted && !after.accessibilityTrusted) ||
    (before.screenRecordingTrusted && !after.screenRecordingTrusted)
{
    fail("The update is installed but a permission changed. Check Settings → General.")
}
