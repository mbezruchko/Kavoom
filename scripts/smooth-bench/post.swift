import Foundation
// post <channel> <command...>: a debug command on a test copy's own channel.
let args = Array(CommandLine.arguments.dropFirst())
DistributedNotificationCenter.default().postNotificationName(.init(args[0]), object: args.dropFirst().joined(separator: " "), userInfo: nil, deliverImmediately: true)
