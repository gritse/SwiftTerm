//
//  IOSApplicationStateTests.swift
//  SwiftTermTests
//
//  The frame driver of an iOS view draws nothing while the app is in the
//  background, and draws again once the app is back. These pin how it learns
//  of both, also when it was made in the background and the notification
//  that the app enters the foreground was over by then.
//

#if os(iOS) || os(visionOS)
import UIKit
import Testing
@testable import SwiftTerm

@MainActor
struct IOSApplicationStateTests {
    /// The app as a driver sees it: its state, and its notifications in a
    /// center of the test's own, so that no other driver hears them.
    private final class FakeApplication {
        let center = NotificationCenter()
        var isInBackground: Bool

        init(isInBackground: Bool) {
            self.isInBackground = isInBackground
        }

        func post(_ name: Notification.Name) {
            center.post(name: name, object: nil)
        }
    }

    /// A driver that follows `application`, with its ticks counted. As the
    /// view does with a fresh driver, it is told at once that it has no
    /// window.
    private func makeDriver(
        following application: FakeApplication
    ) -> (FrameDriver, ManualTickSource, () -> Int) {
        let source = ManualTickSource()
        let driver = FrameDriver(
            tickSource: source,
            applicationCenter: application.center,
            applicationIsInBackground: { [unowned application] in application.isInBackground })
        var ticks = 0
        driver.onTick = { ticks += 1 }
        driver.setWindowAttachedOnMain(false)
        return (driver, source, { ticks })
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    /// A host that makes its view while it handles the notification that the
    /// app enters the foreground gets a driver that never hears it. The app
    /// becomes active after it, and that shows the driver.
    @Test func aDriverMadeInTheBackgroundDrawsOnceTheAppIsActive() async {
        let application = FakeApplication(isInBackground: true)
        let (driver, source, ticks) = makeDriver(following: application)
        defer { driver.invalidate() }

        // The window comes while the state still says background.
        driver.setWindowAttachedOnMain(true)
        driver.markDirty()
        await drainMainQueue()
        #expect(driver.isVisibilitySuspended)
        #expect(!source.isRunning)
        #expect(ticks() == 0)

        application.isInBackground = false
        application.post(UIApplication.didBecomeActiveNotification)

        #expect(!driver.isVisibilitySuspended)
        #expect(source.isRunning)
        #expect(ticks() == 1)
    }

    /// A view made in the background and put in a window only when the app is
    /// in front again was told of nothing in between. Its driver asks the
    /// app's state when the window comes.
    @Test func aDriverMadeInTheBackgroundDrawsWhenItsWindowComesInFront() async {
        let application = FakeApplication(isInBackground: true)
        let (driver, source, ticks) = makeDriver(following: application)
        defer { driver.invalidate() }

        driver.markDirty()
        await drainMainQueue()
        #expect(ticks() == 0)

        application.isInBackground = false
        driver.setWindowAttachedOnMain(true)

        #expect(!driver.isVisibilitySuspended)
        #expect(source.isRunning)
        #expect(ticks() == 1)
    }

    /// iOS ends an app that draws with the GPU in the background, so neither a
    /// window nor new output may start a driver there.
    @Test func aWindowInTheBackgroundDrawsNothing() async {
        let application = FakeApplication(isInBackground: true)
        let (driver, source, ticks) = makeDriver(following: application)
        defer { driver.invalidate() }

        driver.setWindowAttachedOnMain(true)
        for _ in 0..<100 { driver.markDirty() }
        await drainMainQueue()
        driver.setWindowAttachedOnMain(false)
        driver.setWindowAttachedOnMain(true)
        driver.requestImmediateTick()
        await drainMainQueue()

        #expect(driver.isVisibilitySuspended)
        #expect(!source.isRunning)
        #expect(ticks() == 0)
    }

    /// The background is heard of by its notification, whatever was asked
    /// before, and both ways back end it.
    @Test func theBackgroundHidesADriverUntilTheAppIsBack() async {
        let application = FakeApplication(isInBackground: false)
        let (driver, source, ticks) = makeDriver(following: application)
        defer { driver.invalidate() }
        driver.setWindowAttachedOnMain(true)
        driver.markDirty()
        await drainMainQueue()
        #expect(ticks() == 1)

        for back in [UIApplication.willEnterForegroundNotification,
                     UIApplication.didBecomeActiveNotification] {
            let before = ticks()
            application.isInBackground = true
            application.post(UIApplication.didEnterBackgroundNotification)
            #expect(driver.isVisibilitySuspended)
            #expect(!source.isRunning)

            driver.markDirty()
            await drainMainQueue()
            #expect(ticks() == before)

            // The state still says background while the app is told that it
            // enters the foreground.
            application.post(back)
            #expect(!driver.isVisibilitySuspended)
            application.isInBackground = false
            source.tick()
            #expect(ticks() == before + 1)
        }
    }

    /// While the app is told that it enters the foreground, its state still
    /// says background. A view that is moved to a window then, after its
    /// driver heard the notification, stays shown: the state is asked to show
    /// a driver, never to hide one.
    @Test func theStateAskedAtAWindowNeverHidesADriver() async {
        let application = FakeApplication(isInBackground: false)
        let (driver, source, ticks) = makeDriver(following: application)
        defer { driver.invalidate() }
        driver.setWindowAttachedOnMain(true)

        application.isInBackground = true
        application.post(UIApplication.didEnterBackgroundNotification)
        application.post(UIApplication.willEnterForegroundNotification)
        driver.setWindowAttachedOnMain(false)
        driver.setWindowAttachedOnMain(true)
        driver.markDirty()
        await drainMainQueue()

        #expect(!driver.isVisibilitySuspended)
        #expect(source.isRunning)
        #expect(ticks() == 1)
    }

    /// The host is told that the terminal is visible when the driver is shown
    /// by either of the two new ways, as it is by the old one.
    @Test func showingADriverReportsItsVisibility() {
        for showsByWindow in [false, true] {
            let application = FakeApplication(isInBackground: true)
            let (driver, _, _) = makeDriver(following: application)
            var values: [Bool] = []
            driver.onVisibilityChanged = { values.append($0) }

            if showsByWindow {
                application.isInBackground = false
                driver.setWindowAttachedOnMain(true)
            } else {
                driver.setWindowAttachedOnMain(true)
                #expect(values.isEmpty)
                application.isInBackground = false
                application.post(UIApplication.didBecomeActiveNotification)
            }

            #expect(values == [true])
            driver.invalidate()
        }
    }

    /// A driver that was shut down left the center, and hears nothing more.
    @Test func aDriverThatWasShutDownHearsNothing() {
        let application = FakeApplication(isInBackground: true)
        let (driver, source, ticks) = makeDriver(following: application)
        driver.setWindowAttachedOnMain(true)
        driver.invalidate()

        application.isInBackground = false
        application.post(UIApplication.didBecomeActiveNotification)
        application.post(UIApplication.willEnterForegroundNotification)

        #expect(driver.isVisibilitySuspended)
        #expect(!source.isRunning)
        #expect(ticks() == 0)
    }
}
#endif
