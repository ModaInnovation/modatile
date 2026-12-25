import AppKit
import ModaAppCore
import Testing
@testable import modaTile

struct AXRobustnessTests {
    private let primary = Display(
        id: 1,
        frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visible: CGRect(x: 0, y: 0, width: 1440, height: 875),
        primaryTop: 900,
        key: "primary"
    )

    private struct SampleError: Error {}

    @Test func enhancedUIDisabledRestoresOnlyWhenOriginallyEnabledAndDisabled() async {
        let service = WindowService()
        var writes: [Bool] = []
        let result = await service.withEnhancedUIDisabled(
            for: 123,
            read: { _ in true },
            write: { value, _ in
                writes.append(value)
                return true
            }
        ) {
            #expect(writes == [false])
            return 42
        }
        #expect(result == 42)
        #expect(writes == [false, true])

        var throwWrites: [Bool] = []
        var caught = false
        do {
            try await service.withEnhancedUIDisabled(
                for: 123,
                read: { _ in true },
                write: { value, _ in
                    throwWrites.append(value)
                    return true
                }
            ) {
                #expect(throwWrites == [false])
                throw SampleError()
            }
        } catch is SampleError {
            caught = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(caught)
        #expect(throwWrites == [false, true])

        var untouchedWrites: [Bool] = []
        let untouched = await service.withEnhancedUIDisabled(
            for: 123,
            read: { _ in false },
            write: { value, _ in
                untouchedWrites.append(value)
                return true
            }
        ) { "ok" }
        #expect(untouched == "ok")
        #expect(untouchedWrites.isEmpty)

        var failedDisableWrites: [Bool] = []
        let afterFailedDisable = await service.withEnhancedUIDisabled(
            for: 123,
            read: { _ in true },
            write: { value, _ in
                failedDisableWrites.append(value)
                return false
            }
        ) { "still-ran" }
        #expect(afterFailedDisable == "still-ran")
        #expect(failedDisableWrites == [false])

        var invalidReadCalled = false
        var invalidWriteCalled = false
        let skipped = await service.withEnhancedUIDisabled(
            for: 0,
            read: { _ in invalidReadCalled = true; return true },
            write: { _, _ in invalidWriteCalled = true; return true }
        ) { 7 }
        #expect(skipped == 7)
        #expect(!invalidReadCalled)
        #expect(!invalidWriteCalled)

        // Nested/overlapping scopes for the same PID ref-count disable/restore so inner exit never re-enables early.
        var nestedReads = 0
        var nestedWrites: [Bool] = []
        await service.withEnhancedUIDisabled(
            for: 456,
            read: { _ in nestedReads += 1; return true },
            write: { value, _ in nestedWrites.append(value); return true }
        ) {
            #expect(nestedReads == 1)
            #expect(nestedWrites == [false])
            await service.withEnhancedUIDisabled(
                for: 456,
                read: { _ in nestedReads += 1; return false },
                write: { value, _ in nestedWrites.append(value); return true }
            ) {
                #expect(nestedReads == 1)
                #expect(nestedWrites == [false])
            }
            #expect(nestedWrites == [false])
        }
        #expect(nestedReads == 1)
        #expect(nestedWrites == [false, true])
    }

    @Test func moveFrameKeepsAlignedRepositionInsideEnhancedUIDisabled() async throws {
        let service = WindowService()
        let workArea = primary.workArea
        let target = Tile.right.frame(in: workArea, gap: 10)
        let widerActual = CGRect(x: target.minX, y: target.minY, width: target.width + 80, height: target.height)
        let expectedOrigin = WindowService.alignedOrigin(size: widerActual.size, target: target, tile: .right, area: workArea)
        let aligned = CGRect(origin: expectedOrigin, size: widerActual.size)

        var events: [String] = []
        var capturedOrigin: CGPoint?
        let result = try await service.moveFrame(
            pid: 789,
            target: target,
            tile: .right,
            workArea: workArea,
            alignmentArea: workArea,
            readEnhancedUI: { _ in true },
            writeEnhancedUI: { value, _ in
                events.append("enhanced:\(value)")
                return true
            },
            writeFrame: { _ in
                events.append("write")
                return widerActual
            },
            reposition: { origin in
                events.append("reposition")
                capturedOrigin = origin
            },
            currentFrame: {
                events.append("frame")
                return aligned
            }
        )
        #expect(result == aligned)
        #expect(capturedOrigin == expectedOrigin)
        #expect(events == ["enhanced:false", "write", "reposition", "frame", "enhanced:true"])

        var failureEvents: [String] = []
        var threwFailed = false
        do {
            _ = try await service.moveFrame(
                pid: 790,
                target: target,
                tile: .right,
                workArea: workArea,
                alignmentArea: workArea,
                readEnhancedUI: { _ in true },
                writeEnhancedUI: { value, _ in
                    failureEvents.append("enhanced:\(value)")
                    return true
                },
                writeFrame: { _ in
                    failureEvents.append("write")
                    return widerActual
                },
                reposition: { _ in
                    failureEvents.append("reposition")
                },
                currentFrame: {
                    failureEvents.append("frame")
                    return CGRect(x: 0, y: workArea.minY, width: widerActual.width, height: widerActual.height)
                }
            )
        } catch WindowProblem.failed {
            threwFailed = true
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
        #expect(threwFailed)
        #expect(failureEvents == ["enhanced:false", "write", "reposition", "frame", "enhanced:true"])
    }

    @Test func standardWindowSubroleFilteringAndValidation() {
        #expect(WindowService.isStandardWindow(role: kAXWindowRole, subrole: kAXStandardWindowSubrole))
        #expect(!WindowService.isStandardWindow(role: kAXWindowRole, subrole: kAXDialogSubrole))
        #expect(!WindowService.isStandardWindow(role: kAXWindowRole, subrole: kAXSystemDialogSubrole))
        #expect(!WindowService.isStandardWindow(role: kAXWindowRole, subrole: kAXFloatingWindowSubrole))
        #expect(!WindowService.isStandardWindow(role: kAXWindowRole, subrole: kAXSystemFloatingWindowSubrole))
        #expect(!WindowService.isStandardWindow(role: kAXWindowRole, subrole: "AXSheet"))
        #expect(!WindowService.isStandardWindow(role: kAXWindowRole, subrole: nil))

        var subroleEvaluated = false
        func readSubrole() -> String? {
            subroleEvaluated = true
            return kAXStandardWindowSubrole
        }
        let isButtonStandard = WindowService.isStandardWindow(role: kAXButtonRole, subrole: readSubrole())
        #expect(!isButtonStandard)
        #expect(!subroleEvaluated)

        #expect(throws: Never.self) {
            try WindowService.validateWindowAttributes(
                fullScreen: false,
                role: kAXWindowRole,
                subrole: kAXStandardWindowSubrole,
                minimized: false,
                modal: false,
                canMove: true,
                canResize: true
            )
        }

        func assertProblem(
            _ expected: WindowProblem,
            fullScreen: Bool = false,
            role: String? = kAXWindowRole,
            subrole: String? = kAXStandardWindowSubrole,
            minimized: Bool = false,
            modal: Bool = false,
            canMove: Bool = true,
            canResize: Bool = true
        ) {
            do {
                try WindowService.validateWindowAttributes(
                    fullScreen: fullScreen,
                    role: role,
                    subrole: subrole,
                    minimized: minimized,
                    modal: modal,
                    canMove: canMove,
                    canResize: canResize
                )
                Issue.record("Expected \(expected)")
            } catch let problem as WindowProblem {
                #expect(problem == expected)
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
        }

        assertProblem(.fullScreen, fullScreen: true)
        assertProblem(.unavailable, subrole: kAXFloatingWindowSubrole)
        assertProblem(.unavailable, subrole: "AXSheet")
        assertProblem(.unavailable, subrole: nil)
        assertProblem(.unavailable, minimized: true)
        assertProblem(.unavailable, modal: true)
        assertProblem(.fixed, canMove: false)
        assertProblem(.fixed, canResize: false)
    }

    @Test func resolvePointerWindowPrecedenceUsesFallbackWhenHitMissingOrFailed() {
        var fallbackCalls = 0
        let fromParent = WindowService.resolvePointerWindow(
            status: .success,
            hit: "child",
            windowForHit: { _ in "parent" },
            fallback: { fallbackCalls += 1; return "fallback" }
        )
        #expect(fromParent == "parent")
        #expect(fallbackCalls == 0)

        let fromHit = WindowService.resolvePointerWindow(
            status: .success,
            hit: "window",
            windowForHit: { _ in nil },
            fallback: { fallbackCalls += 1; return "fallback" }
        )
        #expect(fromHit == "window")
        #expect(fallbackCalls == 0)

        let fromNilHit = WindowService.resolvePointerWindow(
            status: .success,
            hit: nil as String?,
            windowForHit: { _ in Issue.record("windowForHit should not run for nil hit"); return "parent" },
            fallback: { fallbackCalls += 1; return "fallback" }
        )
        #expect(fromNilHit == "fallback")
        #expect(fallbackCalls == 1)

        var windowForHitCalled = false
        let fromError = WindowService.resolvePointerWindow(
            status: .cannotComplete,
            hit: "stale",
            windowForHit: { _ in windowForHitCalled = true; return "parent" },
            fallback: { fallbackCalls += 1; return "fallback" }
        )
        #expect(fromError == "fallback")
        #expect(!windowForHitCalled)
        #expect(fallbackCalls == 2)
    }

    @Test func validateFrameToleranceAcceptsTwoPointsAndRejectsBeyond() {
        #expect(WindowService.validateFrameTolerance == 2)
        let expected = CGRect(x: 100, y: 200, width: 800, height: 600)
        #expect(WindowService.matchesValidatedFrame(expected, expected: expected))
        #expect(WindowService.matchesValidatedFrame(CGRect(x: 101, y: 199, width: 801, height: 599), expected: expected))
        #expect(WindowService.matchesValidatedFrame(CGRect(x: 102, y: 198, width: 802, height: 598), expected: expected))
        #expect(!WindowService.matchesValidatedFrame(CGRect(x: 102.1, y: 200, width: 800, height: 600), expected: expected))
        #expect(!WindowService.matchesValidatedFrame(CGRect(x: 100, y: 197, width: 800, height: 600), expected: expected))
        #expect(!WindowService.matchesValidatedFrame(CGRect(x: 100, y: 200, width: 803, height: 600), expected: expected))
        #expect(!WindowService.matchesValidatedFrame(CGRect(x: 100, y: 200, width: 800, height: 597.5), expected: expected))
        #expect(!WindowService.matchesValidatedFrame(nil, expected: expected))
    }

    @Test func allowPointerDragIsRestrictedToAppDragQuirks() async {
        let weChatAllowed = await PlacementController.shouldAllowPointerDrag(
            bundleIdentifier: "com.tencent.xinWeChat",
            pointerHitUnavailable: { true }
        )
        #expect(weChatAllowed)

        let weChatDenied = await PlacementController.shouldAllowPointerDrag(
            bundleIdentifier: "com.tencent.xinWeChat",
            pointerHitUnavailable: { false }
        )
        #expect(!weChatDenied)

        for bundleID in ["com.apple.Safari", "com.microsoft.VSCode", "com.google.Chrome", nil] {
            var queried = false
            let allowed = await PlacementController.shouldAllowPointerDrag(
                bundleIdentifier: bundleID,
                pointerHitUnavailable: {
                    queried = true
                    return true
                }
            )
            #expect(!allowed)
            #expect(!queried)
        }
    }

    @Test @MainActor func displayCurrentCachesMetadataWhileKeepingLiveGeometryFresh() {
        Display.invalidateMetadataCache()
        defer { Display.invalidateMetadataCache() }

        let syntheticID: CGDirectDisplayID = 999_001
        var providerCalls = 0
        let provider: (CGDirectDisplayID) -> Display.Metadata = { id in
            providerCalls += 1
            return Display.Metadata(key: "uuid-\(id)", model: "1-2-3")
        }

        let dockHidden = Display.ScreenSnapshot(
            id: syntheticID,
            frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            visible: CGRect(x: 0, y: 0, width: 1440, height: 875),
            name: "Main"
        )
        let first = Display.current(screens: [dockHidden], metadataProvider: provider)
        #expect(providerCalls == 1)
        #expect(first.first?.key == "uuid-999001")
        #expect(first.first?.workArea == CGRect(x: 0, y: 25, width: 1440, height: 875))

        let dockShown = Display.ScreenSnapshot(
            id: syntheticID,
            frame: CGRect(x: 0, y: 0, width: 1440, height: 1000),
            visible: CGRect(x: 0, y: 64, width: 1440, height: 911),
            name: "Main"
        )
        let second = Display.current(screens: [dockShown], metadataProvider: provider)
        #expect(providerCalls == 1)
        #expect(second.first?.key == "uuid-999001")
        #expect(second.first?.primaryTop == 1000)
        #expect(second.first?.visible == dockShown.visible)
        #expect(second.first?.workArea == CGRect(x: 0, y: 25, width: 1440, height: 911))

        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let third = Display.current(screens: [dockShown], metadataProvider: provider)
        #expect(providerCalls == 2)
        #expect(third.first?.key == "uuid-999001")
    }

    @Test @MainActor func onboardingWindowTitleTracksLocale() {
        let locale = ModaLocale.shared
        let originalSaved = UserDefaults.standard.string(forKey: ModaLocale.defaultsKey)
        let originalPref = locale.preference
        defer {
            locale.preference = originalPref
            if let originalSaved {
                UserDefaults.standard.set(originalSaved, forKey: ModaLocale.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: ModaLocale.defaultsKey)
            }
            _ = locale.refresh()
        }

        locale.preference = .english
        #expect(OnboardingView.windowTitle == "Welcome to modaTile")
        locale.preference = .chinese
        #expect(OnboardingView.windowTitle == "欢迎使用 modaTile")
    }
}
