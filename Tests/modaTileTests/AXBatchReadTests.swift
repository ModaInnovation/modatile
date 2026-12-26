import AppKit
import ApplicationServices
import Testing
@testable import modaTile

struct AXBatchReadTests {
    private func axValue<T>(_ type: AXValueType, _ value: inout T) -> AXValue {
        withUnsafePointer(to: &value) { AXValueCreate(type, $0)! }
    }

    private func axErrorValue(_ error: AXError = .noValue) -> AXValue {
        var value = error
        return withUnsafePointer(to: &value) { AXValueCreate(.axError, $0)! }
    }

    @Test func sanitizedValueTreatsMissingErrorAndNullAsAbsent() {
        #expect(AXAttributeBatch.sanitizedValue(nil) == nil)
        #expect(AXAttributeBatch.sanitizedValue(kCFNull) == nil)
        #expect(AXAttributeBatch.sanitizedValue(axErrorValue()) == nil)
        #expect(AXAttributeBatch.sanitizedValue(axErrorValue(.attributeUnsupported)) == nil)

        let role = kAXWindowRole as CFString
        #expect(AXAttributeBatch.stringValue(role) == kAXWindowRole)
        #expect(AXAttributeBatch.boolValue(kCFBooleanTrue) == true)
        #expect(AXAttributeBatch.boolValue(kCFBooleanFalse) == false)
        #expect(AXAttributeBatch.boolValue(nil) == false)
        #expect(AXAttributeBatch.boolValue(axErrorValue()) == false)
    }

    @Test func valuesFromArrayKeepsKeyAlignmentAndDropsFailedSlots() {
        var point = CGPoint(x: 12, y: 34)
        let position = axValue(.cgPoint, &point)
        let keys = [kAXPositionAttribute, kAXSizeAttribute, kAXRoleAttribute]
        let unpacked = AXAttributeBatch.values(
            from: [position, axErrorValue(), kCFNull as AnyObject],
            keys: keys
        )
        #expect(unpacked[kAXPositionAttribute] != nil)
        #expect(unpacked[kAXSizeAttribute] == nil)
        #expect(unpacked[kAXRoleAttribute] == nil)
        #expect(unpacked.count == 1)

        let short = AXAttributeBatch.values(from: [position], keys: keys)
        #expect(short.count == 1)
        #expect(short[kAXPositionAttribute] != nil)
    }

    @Test func batchedFrameUnpackingMatchesLegacyGuards() {
        var origin = CGPoint(x: 40, y: 80)
        var size = CGSize(width: 640, height: 480)
        let position = axValue(.cgPoint, &origin)
        let dimensions = axValue(.cgSize, &size)
        #expect(AXAttributeBatch.frame(position: position, size: dimensions) == CGRect(x: 40, y: 80, width: 640, height: 480))

        var zero = CGSize(width: 0, height: 480)
        #expect(AXAttributeBatch.frame(position: position, size: axValue(.cgSize, &zero)) == nil)

        var infinite = CGPoint(x: CGFloat.infinity, y: 80)
        #expect(AXAttributeBatch.frame(position: axValue(.cgPoint, &infinite), size: dimensions) == nil)

        #expect(AXAttributeBatch.frame(position: position, size: axErrorValue()) == nil)
        #expect(AXAttributeBatch.frame(position: kCFNull, size: dimensions) == nil)
        #expect(AXAttributeBatch.frame(position: position, size: nil) == nil)
        #expect(AXAttributeBatch.frame(position: dimensions, size: dimensions) == nil)

        let values: [String: CFTypeRef] = [
            kAXPositionAttribute: position,
            kAXSizeAttribute: dimensions,
        ]
        #expect(AXAttributeBatch.frame(from: values) == CGRect(x: 40, y: 80, width: 640, height: 480))
        #expect(AXAttributeBatch.frame(from: [:]) == nil)
    }

    @Test func batchedCheckValidationPreservesWindowProblemMapping() throws {
        let valid: [String: CFTypeRef] = [
            "AXFullScreen": kCFBooleanFalse,
            kAXRoleAttribute: kAXWindowRole as CFString,
            kAXSubroleAttribute: kAXStandardWindowSubrole as CFString,
            kAXMinimizedAttribute: kCFBooleanFalse,
            kAXModalAttribute: kCFBooleanFalse,
        ]
        try WindowService.validateBatchedWindowAttributes(valid, canMove: true, canResize: true)

        func assertProblem(_ expected: WindowProblem, values: [String: CFTypeRef], canMove: Bool = true, canResize: Bool = true) {
            do {
                try WindowService.validateBatchedWindowAttributes(values, canMove: canMove, canResize: canResize)
                Issue.record("Expected \(expected)")
            } catch let problem as WindowProblem {
                #expect(problem == expected)
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
        }

        var fullScreen = valid
        fullScreen["AXFullScreen"] = kCFBooleanTrue
        assertProblem(.fullScreen, values: fullScreen)

        var missingRole = valid
        missingRole.removeValue(forKey: kAXRoleAttribute)
        assertProblem(.unavailable, values: missingRole)

        var dialog = valid
        dialog[kAXSubroleAttribute] = kAXDialogSubrole as CFString
        assertProblem(.unavailable, values: dialog)

        var minimized = valid
        minimized[kAXMinimizedAttribute] = kCFBooleanTrue
        assertProblem(.unavailable, values: minimized)

        var modal = valid
        modal[kAXModalAttribute] = kCFBooleanTrue
        assertProblem(.unavailable, values: modal)

        var failedReads = valid
        failedReads[kAXRoleAttribute] = axErrorValue()
        failedReads[kAXSubroleAttribute] = kCFNull
        assertProblem(.unavailable, values: failedReads)

        assertProblem(.fixed, values: valid, canMove: false)
        assertProblem(.fixed, values: valid, canResize: false)
    }

    @Test func messagingTimeoutConstantsMatchExistingGuards() {
        #expect(AXAttributeBatch.messagingTimeout == 0.18)
        #expect(AXAttributeBatch.scanMessagingTimeout == 0.09)
        #expect(AXAttributeBatch.frameAttributes == [kAXPositionAttribute, kAXSizeAttribute])
        #expect(AXAttributeBatch.checkAttributes == [
            "AXFullScreen",
            kAXRoleAttribute,
            kAXSubroleAttribute,
            kAXMinimizedAttribute,
            kAXModalAttribute,
        ])
    }

    @Test func liveBatchedFrameAgreesWithSeparateAttributeReadsWhenTrusted() throws {
        guard AXIsProcessTrusted() else { return }
        guard let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && $0.processIdentifier != getpid() && !$0.isTerminated
        }) else { return }

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        axApp.applyMessagingTimeout()
        guard let window = axApp.child(kAXFocusedWindowAttribute) ?? axApp.child(kAXMainWindowAttribute) ?? (axApp.attribute(kAXWindowsAttribute) as? [AXUIElement])?.first else {
            return
        }

        var point = CGPoint.zero
        var size = CGSize.zero
        let separateOK = window.read(kAXPositionAttribute, type: .cgPoint, into: &point)
            && window.read(kAXSizeAttribute, type: .cgSize, into: &size)
        let batched = window.frame
        if separateOK, size.width > 0, size.height > 0, point.x.isFinite, point.y.isFinite, size.width.isFinite, size.height.isFinite {
            #expect(batched == CGRect(origin: point, size: size))
        } else {
            #expect(batched == nil)
        }

        let checkValues = window.copyAttributes(AXAttributeBatch.checkAttributes)
        #expect(Set(checkValues.keys).isSubset(of: Set(AXAttributeBatch.checkAttributes)))
        #expect(window.processIdentifier == app.processIdentifier)
    }
}
