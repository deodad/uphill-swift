import Darwin
import Foundation

enum ProbeExit {
  static func validate(_ status: Int) throws {
    let signal = status & 0x7f
    guard signal == 0 else { throw Failure("Benchmark terminated by signal \(signal). Discarding its output.") }
    guard status == 0 else { throw Failure("Benchmark exited with status \((status >> 8) & 255). Discarding its output.") }
  }

  static func wait(pid: Int32, timeout: TimeInterval = 300) throws {
    let queue = kqueue()
    guard queue >= 0 else { throw Failure("Cannot create benchmark exit monitor.") }
    defer { close(queue) }
    let events = NOTE_EXIT | UInt32(NOTE_EXITSTATUS)
    var change = kevent(ident: UInt(pid), filter: Int16(EVFILT_PROC), flags: UInt16(EV_ADD | EV_ONESHOT),
                        fflags: events, data: 0, udata: nil)
    guard kevent(queue, &change, 1, nil, 0, nil) == 0 else {
      throw Failure("Cannot observe benchmark exit status (\(errno)). The app may have already exited. No verdict.")
    }
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    while true {
      let left = deadline - ProcessInfo.processInfo.systemUptime
      guard left > 0 else { throw Failure("Benchmark timed out. Finish the trace and exit in your benchmark build.") }
      var delay = timespec(tv_sec: Int(left), tv_nsec: Int(left.truncatingRemainder(dividingBy: 1) * 1_000_000_000))
      var event = kevent()
      let count = kevent(queue, nil, 0, &event, 1, &delay)
      if count == 0 || (count < 0 && errno == EINTR) { continue }
      guard count == 1, event.ident == UInt(pid), event.flags & UInt16(EV_ERROR) == 0,
            event.fflags & events == events else { throw Failure("No verified benchmark exit status. No verdict.") }
      try validate(event.data)
      return
    }
  }
}
