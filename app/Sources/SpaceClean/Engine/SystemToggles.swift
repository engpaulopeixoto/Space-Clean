import Foundation
import IOKit.pwr_mgt
import Observation
import ServiceManagement

/// Switches the menu bar panel offers: keep the screen on, open at login.
@MainActor
@Observable
final class SystemToggles {
    /// Keeps the display (and so the Mac) awake while on. Lasts until it is
    /// turned off or the app quits; macOS drops the assertion with the process.
    private(set) var keepAwake = false
    private(set) var openAtLogin = SMAppService.mainApp.status == .enabled
    private(set) var loginError: String?
    private var assertion: IOPMAssertionID = 0

    func setKeepAwake(_ on: Bool) {
        if on, !keepAwake {
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Space-Clean: tela ligada" as CFString,
                &assertion
            )
            keepAwake = result == kIOReturnSuccess
        } else if !on, keepAwake {
            IOPMAssertionRelease(assertion)
            keepAwake = false
        }
    }

    /// Registers the app itself as a login item (System Settings › General ›
    /// Login Items lists it, and it can be turned off there too).
    func setOpenAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = nil
        } catch {
            loginError = Bundle.main.bundleIdentifier == nil
                ? "Disponível só no app gerado (build_app.sh)."
                : error.localizedDescription
        }
        refresh()
    }

    func refresh() {
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}
