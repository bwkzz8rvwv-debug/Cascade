// Verification stub: the subset of Combine the application uses, with the same shapes.
public final class ObservableObjectPublisher {
    public init() {}
    public func send() {}
}

public protocol ObservableObject: AnyObject {
    associatedtype ObjectWillChangePublisher = ObservableObjectPublisher
    var objectWillChange: ObjectWillChangePublisher { get }
}

extension ObservableObject where ObjectWillChangePublisher == ObservableObjectPublisher {
    public var objectWillChange: ObservableObjectPublisher { return ObservableObjectPublisher() }
}

@propertyWrapper
public struct Published<Value> {
    public struct Publisher {}
    private var storage: Value
    public init(wrappedValue: Value) { storage = wrappedValue }
    public init(initialValue: Value) { storage = initialValue }
    public var wrappedValue: Value {
        get { return storage }
        set { storage = newValue }
    }
    public var projectedValue: Publisher { return Publisher() }
}
