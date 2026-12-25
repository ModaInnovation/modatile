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
        var writes: [Bool] = []
        let result = await WindowService.withEnhancedUIDisabled(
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
            try await WindowService.withEnhancedUIDisabled(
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
        let untouched = await WindowService.withEnhancedUIDisabled(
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
        let afterFailedDisable = await WindowService.withEnhancedUIDisabled(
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
        let skipped = await WindowService.withEnhancedUIDisabled(
            for: 0,
            read: { _ in invalidReadCalled = true; return true },
            write: { _, _ in invalidWriteCalled = true; return true }
        ) { 7 }
        #expect(skipped == 7)
        #expect(!invalidReadCalled)
        #expect(!invalidWriteCalled)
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

    @Test @MainActor func placementControllerCachesDisplaysUntilScreenChanged() {
        var calls = 0
        var available: [Display] = []
        let controller = PlacementController(templates: Templates()) {
            calls += 1
            return available
        }

        // Empty results are not cached.
        #expect(controller.currentDisplays().isEmpty)
        #expect(controller.currentDisplays().isEmpty)
        #expect(calls == 2)

        available = [primary]
        #expect(controller.currentDisplays() == [primary])
        #expect(controller.currentDisplays() == [primary])
        #expect(calls == 3)

        controller.screenChanged()
        #expect(controller.currentDisplays() == [primary])
        #expect(calls == 4)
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
