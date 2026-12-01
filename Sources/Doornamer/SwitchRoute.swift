import Foundation

/// Plans a user-requested switch using only shortcuts the user already has enabled.
/// Re-read the row between steps because macOS can reorder desktops during a transition.
@MainActor enum SwitchRoute {
    static func activate(_ target: Space, current: () -> Space?, snapshot: () -> [Space],
                         press: (Int) -> Bool, wait: (Space) async -> Bool,
                         mission: () async throws -> Void) async throws {
        guard let start = current(), start.display == target.display else { try await mission(); return }
        if start.key == target.key { return }
        if let n = target.number, n <= 10, press(117 + n) {
            if await wait(target) { return }
            try await mission()
            return
        }
        let limit = snapshot().filter { $0.display == target.display }.count
        for _ in 0..<limit {
            let row = snapshot().filter { $0.display == target.display }
            guard let from = row.first(where: \.current), let to = row.first(where: { $0.key == target.key }) else { break }
            if from.key == to.key { return }
            let delta = to.slot > from.slot ? 1 : -1
            guard let neighbor = row.first(where: { $0.slot == from.slot + delta }),
                  press(delta > 0 ? 81 : 79), await wait(neighbor) else { break }
            if neighbor.key == target.key { return }
        }
        try await mission()
    }
}
