import AppKit
import ObjectiveC

/// Works around an AppKit leak on macOS 26.
///
/// On 26 a status item is scene-backed (`NSSceneStatusItem`). Whenever the system needs a
/// copy of the item for another menu bar — every Universal Control crossing, some Space
/// transitions — it asks the app for a *replicant* scene. AppKit answers by building a second
/// `NSStatusBarWindow` of the item's length, with its own `CAContext`: a layer tree hosted in
/// the window server, backed by a surface the size of the window. When the system tears the
/// replicant down, the window is freed but the context never is, and its surface stays
/// charged to the app. For the screen-wide separator that's ~0.9 MB per crossing; the live
/// v1.1 build reached 900 MB with 1081 leaked contexts and only 4 windows left.
///
/// So: remember the context each replicant scene creates, and when that scene is destroyed,
/// invalidate the context ourselves once nothing hosts it any more. Everything here is private
/// API, looked up by name, and a no-op where it doesn't exist (macOS 13–15).
enum ReplicantLeak {

    private struct Pending {
        weak var scene: AnyObject?
        weak var context: NSObject?
        let contextID: UInt32
    }
    private static var pending: [ObjectIdentifier: Pending] = [:]

    static func install() {
        guard let item = NSClassFromString("NSSceneStatusItem"), NSClassFromString("CAContext") != nil else { return }
        swizzle(item, "_setupReplicantScene:") { orig, me, sel, scene in
            let before = Set(allContexts().map(ObjectIdentifier.init))
            orig(me, sel, scene)
            guard let scene else { return }
            let created = allContexts().filter { !before.contains(ObjectIdentifier($0)) }
            // One window, one context. Anything else means AppKit changed; leave it alone.
            guard created.count == 1, let context = created.first else { return }
            pending[ObjectIdentifier(scene)] = Pending(scene: scene, context: context, contextID: contextID(of: context))
        }
        swizzle(item, "_destroyReplicantScene:") { orig, me, sel, scene in
            orig(me, sel, scene)
            guard let scene, let entry = pending.removeValue(forKey: ObjectIdentifier(scene)) else { return }
            // Let the teardown finish its own run loop turn before checking what's left.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { release(entry, attempt: 1) }
        }
    }

    private static func release(_ entry: Pending, attempt: Int) {
        guard let context = entry.context, contextID(of: context) == entry.contextID else { return }
        if hostedContexts().contains(ObjectIdentifier(context)) {
            // Still behind a window. Normal teardown would have let go by now; check once more.
            if attempt < 3 { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { release(entry, attempt: attempt + 1) } }
            return
        }
        context.setValue(nil, forKey: "layer")
        context.perform(NSSelectorFromString("invalidate"))
    }

    // MARK: - CAContext, by name

    private static func allContexts() -> [NSObject] {
        guard let cls = NSClassFromString("CAContext") as? NSObject.Type,
              cls.responds(to: NSSelectorFromString("allContexts")),
              let list = cls.perform(NSSelectorFromString("allContexts"))?.takeUnretainedValue() as? [NSObject] else { return [] }
        return list
    }

    private static func contextID(of context: NSObject) -> UInt32 {
        (context.value(forKey: "contextId") as? UInt32) ?? 0
    }

    /// Contexts that still host a window of ours: the root layer of each window knows its context.
    private static func hostedContexts() -> Set<ObjectIdentifier> {
        var hosted = Set<ObjectIdentifier>()
        for window in NSApp.windows {
            guard var layer = window.contentView?.layer ?? window.contentView?.superview?.layer else { continue }
            while let above = layer.superlayer { layer = above }
            if let context = layer.value(forKey: "context") as? NSObject { hosted.insert(ObjectIdentifier(context)) }
        }
        return hosted
    }

    // MARK: - Swizzling

    private typealias OneArg = @convention(c) (AnyObject, Selector, AnyObject?) -> Void

    private static func swizzle(_ cls: AnyClass, _ name: String,
                                _ body: @escaping (_ orig: OneArg, _ me: AnyObject, _ sel: Selector, _ arg: AnyObject?) -> Void) {
        let sel = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(cls, sel) else { return }
        let orig = unsafeBitCast(method_getImplementation(method), to: OneArg.self)
        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { me, arg in body(orig, me, sel, arg) }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}
