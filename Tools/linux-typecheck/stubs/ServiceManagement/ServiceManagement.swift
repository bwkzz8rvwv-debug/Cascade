// Verification stub for ServiceManagement (macOS 13+ API).
import Foundation

open class SMAppService: NSObject {
    public enum Status: Int {
        case notRegistered = 0
        case enabled = 1
        case requiresApproval = 2
        case notFound = 3
    }
    open class var mainApp: SMAppService { return SMAppService() }
    open var status: SMAppService.Status { return .notRegistered }
    open func register() throws {}
    open func unregister() throws {}
}
