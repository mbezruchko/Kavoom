import Foundation
// Sends a debug command to a running Debug build of Kavoom.
let command = CommandLine.arguments.dropFirst().joined(separator: " ")
DistributedNotificationCenter.default().postNotificationName(.init("app.mn.debug"), object: command, userInfo: nil, deliverImmediately: true)
