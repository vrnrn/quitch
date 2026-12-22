import Darwin

// Waits, asleep, for Quitch to end. Its stdin is a pipe that only Quitch holds open.
//   "q" then closed: normal quit, nothing to do
//   "c" then closed: crash, put ⌘Tab back and reopen Quitch
//   closed:          force-quit, put ⌘Tab back and stay out of the way
let started = time(nil)
var last: UInt8 = 0
var byte: UInt8 = 0
while true {
    let n = read(0, &byte, 1)
    if n == 1 { last = byte } else if n == 0 || errno != EINTR { break }
}
if last == UInt8(ascii: "q") { exit(0) }

// Loaded only now, so the guard stays tiny while it waits.
typealias SetHotKey = @convention(c) (Int32, Bool) -> Int32
if let cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
   let symbol = dlsym(cg, "CGSSetSymbolicHotKeyEnabled") {
    let set = unsafeBitCast(symbol, to: SetHotKey.self)
    _ = set(1, true)
    _ = set(2, true)
    if CommandLine.arguments[2] == "1" { _ = set(64, true) }
}

// A crash right after launch would only repeat itself.
if last == UInt8(ascii: "c"), time(nil) - started > 10 {
    var pid: pid_t = 0
    var args: [UnsafeMutablePointer<CChar>?] = ["/usr/bin/open", "-g", CommandLine.arguments[1]].map { strdup($0) } + [nil]
    posix_spawn(&pid, "/usr/bin/open", nil, nil, &args, environ)
    var status: Int32 = 0
    waitpid(pid, &status, 0)
}
