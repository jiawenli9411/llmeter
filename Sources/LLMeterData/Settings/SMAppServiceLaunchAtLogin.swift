import Foundation
import LLMeterDomain
import ServiceManagement

/// `LaunchAtLoginProviding` over `SMAppService` for the main app.
public struct SMAppServiceLaunchAtLogin: LaunchAtLoginProviding {
    public init() {}

    public var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
