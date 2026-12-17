import Darwin
import Foundation

if Bundle.main.bundleURL.pathExtension == "app" {
    runSafariSwipesApp()
    exit(0)
}

let arguments = Array(CommandLine.arguments.dropFirst())
let options = Array(arguments.dropFirst())

switch arguments.first {
case "ax":
    exit(runAccessibilityProbe(arguments: options))
case "scroll":
    exit(runGestureProbe(arguments: options))
case "observe":
    exit(runSwipeObserver(arguments: options))
case "swipe-once":
    exit(runSwipeObserver(arguments: options, switchOnce: true))
case "swipe-guarded":
    exit(runSwipeObserver(arguments: options, switchOnce: true, guardNamedGroups: true))
case "calibrate":
    exit(runSwipeCalibration(arguments: options))
case nil, "-h", "--help":
    print("""
    Usage: safari-probe <command> [options]

      ax       Inspect accessibility support in Safari.
      scroll   Capture a bounded sample of scroll events.
      observe  Report recognized swipes in the candidate Safari tab region.
      swipe-once  Attempt one Tab Group switch from a recognized swipe.
      swipe-guarded  Switch once within the verified named groups (Sidebar, cache + title, or picker).
      calibrate   Measure one labelled horizontal swipe without switching groups.

    Use <command> --help for options.
    """)
default:
    FileHandle.standardError.write(Data("Unknown command. Use safari-probe --help.\n".utf8))
    exit(64)
}
