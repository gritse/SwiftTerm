//
//  PtyInheritedDescriptorTests.swift
//  SwiftTermTests
//
//  A program started on a pseudo-terminal gets the terminal on its standard
//  three and none of the host's other descriptors, also one that is not
//  close-on-exec.
//
#if os(macOS) || os(Linux)
#if os(macOS)
import Darwin
#elseif canImport(Musl)
import Musl
#else
import Glibc
#endif
import Foundation
import Testing
@testable import SwiftTerm

@Suite struct PtyInheritedDescriptorTests {
    /// Reads the primary until the child closes its end or the limit passes.
    private func output(of primary: Int32, within limit: TimeInterval) -> String {
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 1024)
        let deadline = Date().addingTimeInterval(limit)

        while Date() < deadline {
            var poller = pollfd(fd: primary, events: Int16(POLLIN), revents: 0)

            guard poll(&poller, 1, 100) > 0 else {
                continue
            }

            let count = read(primary, &buffer, buffer.count)

            guard count > 0 else {
                break
            }

            bytes += buffer[..<count]
        }

        return String(decoding: bytes, as: UTF8.self)
    }

    @Test func descriptorThatIsNotCloseOnExecDoesNotReachTheProgram() throws {
        let opened = open("/dev/null", O_RDONLY)

        try #require(opened > STDERR_FILENO)

        try expectNotInherited(opened)
    }

    /// The child closes up to the highest descriptor open here, so one far above
    /// the others is closed too.
    @Test func highDescriptorDoesNotReachTheProgram() throws {
        let source = open("/dev/null", O_RDONLY | O_CLOEXEC)

        try #require(source > STDERR_FILENO)

        defer {
            close(source)
        }

        let high = fcntl(source, F_DUPFD, min(getdtablesize() - 1, 900))

        try #require(high > source)

        try expectNotInherited(high)
    }

    /// Starts a program that says whether it has the descriptor, which is closed
    /// afterwards.
    private func expectNotInherited(_ inherited: Int32) throws {
        defer {
            close(inherited)
        }

        // Not close-on-exec, as a framework or a FileHandle leaves one.
        #expect(fcntl(inherited, F_GETFD) & FD_CLOEXEC == 0)

        let script = "if [ -e /dev/fd/\(inherited) ]; then echo LEAKED; else echo CLEAN; fi"
        var size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        let started = try #require(PseudoTerminalHelpers.fork(
            andExec: "/bin/sh",
            args: ["sh", "-c", script],
            env: ["PATH=/usr/bin:/bin"],
            desiredWindowSize: &size))

        defer {
            close(started.masterFd)
            var status: Int32 = 0
            while waitpid(started.pid, &status, 0) == -1 && errno == EINTR {}
        }

        let said = output(of: started.masterFd, within: 10)

        #expect(said.contains("CLEAN"), "the program said \(said.debugDescription)")
        #expect(!said.contains("LEAKED"))
    }
}
#endif
