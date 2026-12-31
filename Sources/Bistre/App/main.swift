import Cocoa

// Only the packaged release owns an InvokeAI session. Xcode and swift run
// default to the offline preview even if a production service is listening.
#if DEBUG
let isDevPreview = true
guard Bundle.main.bundleIdentifier != "dev.bistre.invoke" else {
    fputs("Use the Bistre Dev bundle for a Debug build.\n", stderr)
    exit(1)
}
#else
let isDevPreview = false
guard Bundle.main.bundleIdentifier == "dev.bistre.invoke" else {
    fputs("Run ./Scripts/bundle.sh release and open dist/Bistre.app.\n", stderr)
    exit(1)
}
#endif

let app = NSApplication.shared
#if DEBUG
let delegate = DevAppDelegate()
#else
let delegate = AppDelegate()
#endif
app.delegate = delegate
app.run()
