import Foundation
// ctl <channel> <command…>: posts a debug command to the test copy that listens on this channel.
let arguments = CommandLine.arguments
guard arguments.count > 2 else { print("ctl <channel> <command…>"); exit(1) }
DistributedNotificationCenter.default().postNotificationName(.init(arguments[1]), object: arguments.dropFirst(2).joined(separator: " "),
                                                             userInfo: nil, deliverImmediately: true)
