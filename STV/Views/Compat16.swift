import SwiftUI
import UIKit

// MARK: - iOS 18+ Compatibility Shims (kept as thin aliases so existing call sites stay clean)

extension Animation {
    static let compatSnappy: Animation = .snappy(duration: 0.3)
}

extension View {
    func compatOnChange<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        self.onChange(of: value) { _, newValue in action(newValue) }
    }

    func compatOnChange<V: Equatable>(of value: V, perform action: @escaping () -> Void) -> some View {
        self.onChange(of: value) { _, _ in action() }
    }

    func compatOnFrame(in space: CoordinateSpace, action: @escaping (CGRect) -> Void) -> some View {
        self.onGeometryChange(for: CGRect.self) { $0.frame(in: space) } action: { action($0) }
    }

    func compatOnSize(action: @escaping (CGSize) -> Void) -> some View {
        self.onGeometryChange(for: CGSize.self) { $0.size } action: { action($0) }
    }

    func compatOnScrolled(threshold: CGFloat = 4, action: @escaping (Bool) -> Void) -> some View {
        self.onScrollGeometryChange(for: Bool.self) {
            $0.contentOffset.y + $0.contentInsets.top > threshold
        } action: { _, v in action(v) }
    }

    func compatOnScrollY(action: @escaping (CGFloat) -> Void) -> some View {
        self.onScrollGeometryChange(for: CGFloat.self) {
            $0.contentOffset.y + $0.contentInsets.top
        } action: { _, y in action(y) }
    }

    func compatScrollBounceBasedOnSize(axes: Axis.Set = [.vertical]) -> some View {
        self.scrollBounceBehavior(.basedOnSize, axes: axes)
    }

    func compatDefaultScrollAnchor(_ anchor: UnitPoint?) -> some View {
        self.defaultScrollAnchor(anchor)
    }

    func compatSelectionFeedback<T: Equatable>(trigger: T) -> some View {
        self.sensoryFeedback(.selection, trigger: trigger)
    }

    func compatSymbolReplace() -> some View {
        self.contentTransition(.symbolEffect(.replace))
    }

    func compatSymbolVariableColor(isActive: Bool) -> some View {
        self.symbolEffect(.variableColor.iterative, isActive: isActive)
    }

    func compatPresentationBackground<S: ShapeStyle>(_ style: S) -> some View {
        self.presentationBackground(style)
    }

    func compatPresentationCornerRadius(_ radius: CGFloat?) -> some View {
        self.presentationCornerRadius(radius)
    }
}

struct CompatUnevenRoundedRectangle: Shape {
    var topLeadingRadius: CGFloat = 0
    var bottomLeadingRadius: CGFloat = 0
    var bottomTrailingRadius: CGFloat = 0
    var topTrailingRadius: CGFloat = 0
    var style: RoundedCornerStyle = .continuous

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(
            topLeadingRadius: topLeadingRadius,
            bottomLeadingRadius: bottomLeadingRadius,
            bottomTrailingRadius: bottomTrailingRadius,
            topTrailingRadius: topTrailingRadius,
            style: style
        ).path(in: rect)
    }
}

struct CompatEmptyStateView: View {
    let title: String
    let systemImage: String
    var description: String? = nil

    var body: some View {
        if let description {
            ContentUnavailableView(title, systemImage: systemImage, description: Text(description))
        } else {
            ContentUnavailableView(title, systemImage: systemImage)
        }
    }
}
