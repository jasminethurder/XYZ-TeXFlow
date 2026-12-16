import Foundation
import Observation

/// 把 Observation 的变化桥接给 AppKit：`tracking` 中读取的属性一旦变化，就在主线程调用 `onChange`，并继续观察。
@MainActor
final class ObservationLoop {
    private var active = true
    private let tracking: @MainActor () -> Void
    private let onChange: @MainActor () -> Void

    init(tracking: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) {
        self.tracking = tracking
        self.onChange = onChange
        arm()
    }

    private func arm() {
        guard active else { return }
        withObservationTracking {
            tracking()
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.active else { return }
                    self.onChange()
                    self.arm()
                }
            }
        }
    }

    func cancel() { active = false }
}

extension NSObject {
    /// 便捷写法：观察 `tracking` 里读取到的属性
    @MainActor
    func observe(_ tracking: @escaping @MainActor () -> Void, onChange: @escaping @MainActor () -> Void) -> ObservationLoop {
        ObservationLoop(tracking: tracking, onChange: onChange)
    }
}
