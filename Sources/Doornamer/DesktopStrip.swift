import AppKit
import SwiftUI

struct StripHover {
    enum Action: Equatable { case none, show(CGDirectDisplayID), hide }

    private var pendingScreen: CGDirectDisplayID?
    private var since: TimeInterval = 0
    private var outsideSince: TimeInterval?

    static func trigger(in screen: CGRect) -> CGRect {
        let width = min(240, screen.width)
        return CGRect(x: screen.midX - width / 2, y: screen.maxY - 24, width: width, height: 24)
    }

    static func isAtTrigger(_ point: CGPoint, screen: CGRect) -> Bool {
        let zone = trigger(in: screen)
        return point.x >= zone.minX && point.x <= zone.maxX && point.y >= zone.minY && point.y <= zone.maxY
    }

    static func keepsStripOpen(_ point: CGPoint, strip: CGRect, screen: CGRect) -> Bool {
        let trigger = trigger(in: screen)
        let bridge = CGRect(x: trigger.minX, y: strip.midY, width: trigger.width, height: screen.maxY - strip.midY)
        return strip.insetBy(dx: -5, dy: -5).contains(point) || bridge.contains(point) || isAtTrigger(point, screen: screen)
    }

    mutating func step(trigger: CGDirectDisplayID?, shownOn: CGDirectDisplayID?, inside: Bool,
                       now: TimeInterval, delay: TimeInterval) -> Action {
        if let shownOn {
            pendingScreen = nil
            if inside || trigger == shownOn {
                outsideSince = nil
            } else if let since = outsideSince {
                if now - since >= 0.15 { outsideSince = nil; return .hide }
            } else {
                outsideSince = now
            }
            return .none
        }
        outsideSince = nil
        if trigger != pendingScreen { pendingScreen = trigger; since = now }
        guard let trigger, now - since >= delay else { return .none }
        pendingScreen = nil
        return .show(trigger)
    }
}

struct DesktopStrip: View {
    @ObservedObject var model: DeskModel
    let select: (Space, AppEntry?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            HStack(spacing: 4) {
                ForEach(model.spaces) { space in
                    let apps = model.apps[space.id] ?? []
                    VStack(alignment: .leading, spacing: 4) {
                        Button { select(space, nil) } label: {
                            HStack {
                                SpaceMark(style: model.style(space), number: space.number, size: 20)
                                Text(model.style(space).name).lineLimit(1)
                            }
                        }.buttonStyle(.plain)
                        ScrollView(.horizontal, showsIndicators: false) {
                            AppIcons(apps: apps) { app in select(space, app) }
                        }
                    }.padding(6).frame(width: 108, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(apps.contains { $0.badge > 0 } ? Color.red :
                        (space.current ? Color.accentColor : .clear), lineWidth: 1))
                }
            }.padding(6)
        }.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}
