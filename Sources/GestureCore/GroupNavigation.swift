/// Returns the adjacent named group without wrapping or leaving the list.
public func adjacentGroupIndex(in direction: SwipeDirection, currentIndex: Int, groupCount: Int) -> Int? {
    guard groupCount > 0 else { return nil }
    let indices = 0..<groupCount
    guard indices.contains(currentIndex) else { return nil }
    let neighbor = currentIndex + (direction == .next ? 1 : -1)
    return indices.contains(neighbor) ? neighbor : nil
}
