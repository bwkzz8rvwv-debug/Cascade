// Verification stub for the Carbon hot-key API, with the signatures Swift imports.
import Foundation

public typealias OSType = UInt32
public typealias OSStatus = Int32
public typealias OptionBits = UInt32
public typealias EventParamName = OSType
public typealias EventParamType = OSType
public typealias EventHandlerCallRef = OpaquePointer
public typealias EventRef = OpaquePointer
public typealias EventHandlerRef = OpaquePointer
public typealias EventHotKeyRef = OpaquePointer
public typealias EventTargetRef = OpaquePointer
public typealias EventHandlerUPP = @convention(c) (EventHandlerCallRef?, EventRef?, UnsafeMutableRawPointer?) -> OSStatus

public struct EventHotKeyID {
    public var signature: OSType
    public var id: UInt32
    public init() { signature = 0; id = 0 }
    public init(signature: OSType, id: UInt32) { self.signature = signature; self.id = id }
}

public struct EventTypeSpec {
    public var eventClass: OSType
    public var eventKind: UInt32
    public init() { eventClass = 0; eventKind = 0 }
    public init(eventClass: OSType, eventKind: UInt32) { self.eventClass = eventClass; self.eventKind = eventKind }
}

public func GetEventParameter(_ inEvent: EventRef!, _ inName: EventParamName, _ inDesiredType: EventParamType, _ outActualType: UnsafeMutablePointer<EventParamType>!, _ inBufferSize: Int, _ outActualSize: UnsafeMutablePointer<Int>!, _ outData: UnsafeMutableRawPointer!) -> OSStatus { return 0 }
public func InstallEventHandler(_ inTarget: EventTargetRef!, _ inHandler: EventHandlerUPP!, _ inNumTypes: Int, _ inList: UnsafePointer<EventTypeSpec>!, _ inUserData: UnsafeMutableRawPointer!, _ outRef: UnsafeMutablePointer<EventHandlerRef?>!) -> OSStatus { return 0 }
public func GetEventDispatcherTarget() -> EventTargetRef! { return nil }
public func GetApplicationEventTarget() -> EventTargetRef! { return nil }
public func RegisterEventHotKey(_ inHotKeyCode: UInt32, _ inHotKeyModifiers: UInt32, _ inHotKeyID: EventHotKeyID, _ inTarget: EventTargetRef!, _ inOptions: OptionBits, _ outRef: UnsafeMutablePointer<EventHotKeyRef?>!) -> OSStatus { return 0 }
public func UnregisterEventHotKey(_ inHotKey: EventHotKeyRef!) -> OSStatus { return 0 }

// Carbon also exports many short global names. A few are declared here on purpose, so that
// accidental use of (or collision with) them shows up during verification.
public var cmdKey: Int { return 256 }
public var shiftKey: Int { return 512 }
public var optionKey: Int { return 2048 }
public var controlKey: Int { return 4096 }
public var noErr: OSStatus { return 0 }
public struct Point { public var v: Int16; public var h: Int16 }
public struct Rect { public var top: Int16; public var left: Int16; public var bottom: Int16; public var right: Int16 }
