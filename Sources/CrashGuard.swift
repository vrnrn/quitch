import AppKit

/// Write end of the guard's pipe. Global and plain so a signal handler may touch it.
nonisolated(unsafe) private var guardPipe: Int32 = -1

/// Starts the small helper that puts ⌘Tab back if Quitch dies without quitting. See Guard/main.swift.
@MainActor enum CrashGuard {
    static func start(tookSpotlight: Bool) {
        let helper = Bundle.main.bundlePath + "/Contents/MacOS/QuitchGuard"
        var ends: [Int32] = [0, 0]
        guard pipe(&ends) == 0 else { return }
        signal(SIGPIPE, SIG_IGN)

        var files: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&files)
        posix_spawn_file_actions_adddup2(&files, ends[0], 0)
        posix_spawn_file_actions_addopen(&files, 1, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&files, 2, "/dev/null", O_WRONLY, 0)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        var all = sigset_t()
        sigfillset(&all)
        posix_spawnattr_setsigdefault(&attributes, &all)
        // CLOEXEC_DEFAULT: the helper must not inherit the write end, or it would never see it close.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSID))
        var args: [UnsafeMutablePointer<CChar>?] = [helper, Bundle.main.bundlePath, tookSpotlight ? "1" : "0"].map { strdup($0) } + [nil]
        var pid: pid_t = 0
        let status = posix_spawn(&pid, helper, &files, &attributes, &args, environ)
        args.forEach { free($0) }
        posix_spawn_file_actions_destroy(&files)
        posix_spawnattr_destroy(&attributes)
        close(ends[0])
        guard status == 0 else {
            close(ends[1])
            NSLog("Quitch: could not start the crash guard (%d)", status)
            return
        }
        _ = fcntl(ends[1], F_SETFD, FD_CLOEXEC)
        guardPipe = ends[1]

        for number in [SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE] {
            var action = sigaction()
            action.__sigaction_u.__sa_handler = { number in
                var crashed = UInt8(ascii: "c")
                write(guardPipe, &crashed, 1)
                raise(number)  // now with the default action: never carry on after a crash
            }
            action.sa_flags = Int32(SA_RESETHAND)  // then crash normally, so macOS still writes a report
            sigaction(number, &action, nil)
        }
    }

    static func quitNormally() {
        var quit = UInt8(ascii: "q")
        write(guardPipe, &quit, 1)
    }
}
