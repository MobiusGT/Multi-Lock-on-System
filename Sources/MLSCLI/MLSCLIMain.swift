import Darwin
import Foundation
import MultiLockOnSystemKit

@main
struct MLSCLIMain {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let args = Array(CommandLine.arguments.dropFirst())
        let result = MLSCLICommandEngine.run(arguments: args)
        if !result.stdout.isEmpty {
            FileHandle.standardOutput.write(Data(result.stdout.utf8))
        }
        if !result.stderr.isEmpty {
            FileHandle.standardError.write(Data(result.stderr.utf8))
        }
        exit(result.exitCode.rawValue)
    }
}
