import Foundation

// Headless CLI entry points used by install.sh and tests.
// The GUI is only started when no CLI mode matches, so these paths never
// touch NSApplication.
let arguments = CommandLine.arguments

if let flagIndex = arguments.firstIndex(of: "--port-config"), arguments.count >= flagIndex + 4 {
    let code = ConfigPorting.runCLI(
        old: arguments[flagIndex + 1],
        template: arguments[flagIndex + 2],
        output: arguments[flagIndex + 3]
    )
    exit(code)
}

if arguments.contains("--version") {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    print(version)
    exit(0)
}

NotProtonRPCConfigApp.main()
