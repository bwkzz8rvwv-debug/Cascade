import Foundation

/// Works out how to reach a required stacking order when the only available operation is
/// "bring this window to the front".
///
/// macOS offers no public way to place another application's window at an arbitrary depth,
/// so an order that differs from the natural one has to be produced by raising windows one
/// after the other, back to front.
public enum ZOrderPlanner {
    /// Returns the windows to raise, in the order in which to raise them, so that the
    /// windows end up in `required` order (frontmost first). Windows that are not present
    /// in `actual` are ignored. An empty result means the order is already correct.
    public static func raisesNeeded(required: [WinID], actual: [WinID]) -> [WinID] {
        var position = Dictionary<WinID, Int>()
        for (index, id) in actual.enumerated() where position[id] == nil {
            position[id] = index
        }
        let wanted = required.filter { position[$0] != nil }
        if wanted.count < 2 {
            return Array<WinID>()
        }
        // Windows that are not raised keep their relative order and end up behind all
        // raised windows. Find the longest tail of the required order that is already in
        // the right relative order; everything in front of it has to be raised.
        var firstKept = wanted.count - 1
        while firstKept > 0 {
            let current = wanted[firstKept - 1]
            let behind = wanted[firstKept]
            guard let currentPosition = position[current], let behindPosition = position[behind] else {
                break
            }
            if currentPosition < behindPosition {
                firstKept -= 1
            } else {
                break
            }
        }
        if firstKept == 0 {
            // The relative order is right, but other windows of the same set might still be
            // interleaved; since `wanted` only contains known windows there is nothing to do.
            return Array<WinID>()
        }
        var raises = Array<WinID>()
        var index = firstKept - 1
        while index >= 0 {
            raises.append(wanted[index])
            index -= 1
        }
        return raises
    }

    /// The order that results from raising `raises` (in sequence) starting from `actual`.
    public static func simulate(actual: [WinID], raises: [WinID]) -> [WinID] {
        var order = actual
        for id in raises {
            if let index = order.firstIndex(of: id) {
                order.remove(at: index)
                order.insert(id, at: 0)
            }
        }
        return order
    }
}
