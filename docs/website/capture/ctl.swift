import Foundation
// ctl <command…>: posts a debug command on the site test copy's own channel.
let command = CommandLine.arguments.dropFirst().joined(separator: " ")
DistributedNotificationCenter.default().postNotificationName(.init("app.mn.debug.site"), object: command, userInfo: nil, deliverImmediately: true)
