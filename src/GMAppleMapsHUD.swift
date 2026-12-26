import SwiftUI
import UIKit

// MARK: - Observable Live State Synced from Google Maps

final class GMAppleHUDModel: ObservableObject {
    @Published var weatherText: String = "26°"
    @Published var hasWeather: Bool = true
    @Published var isNight: Bool = true
    @Published var avatarImage: UIImage? = nil
    @Published var isSavedTabActive: Bool = false

    var onWeatherTap: (() -> Void)?
    var onLayersTap: (() -> Void)?
    var onLocationTap: (() -> Void)?
    var onSearchTap: (() -> Void)?
    var onVoiceTap: (() -> Void)?
    var onProfileTap: (() -> Void)?
    var onDirectionsTap: (() -> Void)?
    var onSavedTap: (() -> Void)?
    var onExploreTap: (() -> Void)?
    var onRestaurantTap: (() -> Void)?
    var onCoffeeTap: (() -> Void)?
}

// MARK: - Native iOS 26/27 Liquid Glass View Modifiers (with iOS 16-25 fallback)

private struct GMGlassCapsuleModifier: ViewModifier {
    var interactive: Bool = true
    var tint: Color? = nil

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: .capsule
                )
            } else {
                content.glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: .capsule
                )
            }
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        }
    }
}

private struct GMGlassCircleModifier: ViewModifier {
    var interactive: Bool = true
    var tint: Color? = nil

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                content.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: .circle
                )
            } else {
                content.glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: .circle
                )
            }
        } else {
            content
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        }
    }
}

// MARK: - 1. Top-Left Apple Maps Weather Pill (matches Apple Maps frame_01 / Image 2)

struct GMAppleWeatherPillView: View {
    @ObservedObject var model: GMAppleHUDModel

    var body: some View {
        if model.hasWeather {
            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                model.onWeatherTap?()
            }) {
                HStack(spacing: 4) {
                    Image(systemName: model.isNight ? "moon.stars.fill" : "sun.max.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                    Text(model.weatherText)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .frame(height: 32)
                .modifier(GMGlassCapsuleModifier(interactive: true))
            }
            .buttonStyle(.plain)
            .fixedSize()
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }
}

// MARK: - 2. Right-Edge Apple Maps Unified Vertical Liquid Glass Capsule [Map Mode | Location]

struct GMAppleMapControlsView: View {
    @ObservedObject var model: GMAppleHUDModel

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 12) {
                controlsCapsule
            }
        } else {
            controlsCapsule
        }
    }

    private var controlsCapsule: some View {
        VStack(spacing: 0) {
            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                model.onLayersTap?()
            }) {
                Image(systemName: "car.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Rectangle()
                .fill(Color.primary.opacity(0.14))
                .frame(width: 24, height: 0.5)

            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                model.onLocationTap?()
            }) {
                Image(systemName: "location.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: 44, height: 89)
        .modifier(GMGlassCapsuleModifier(interactive: true))
    }
}

// MARK: - 3. Apple Maps In-Sheet Search Bar + Avatar + "Địa điểm >" Circular Badges (Image 2 1:1)

struct GMAppleHomeSheetTopView: View {
    @ObservedObject var model: GMAppleHUDModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Row 1: Recessed Apple Maps Search Field + User Avatar Circle
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Button(action: {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                        model.onSearchTap?()
                    }) {
                        HStack(spacing: 7) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("Tìm kiếm bản đồ")
                                .font(.system(size: 17, weight: .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button(action: {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                        model.onVoiceTap?()
                    }) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .frame(height: 40)
                .background(
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.07))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.12 : 0.20), lineWidth: 0.5)
                )

                Button(action: {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
                    model.onProfileTap?()
                }) {
                    Group {
                        if let img = model.avatarImage {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .scaledToFit()
                                .foregroundStyle(.secondary)
                                .padding(2)
                        }
                    }
                    .frame(width: 38, height: 38)
                    .clipShape(Circle())
                    .overlay(
                        Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1.0)
                    )
                }
                .buttonStyle(.plain)
            }

            // Row 2: "Địa điểm >" Section Header + Apple Maps Circular 60pt Quick Badges
            VStack(alignment: .leading, spacing: 12) {
                Button(action: {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
                    model.onSavedTap?()
                }) {
                    HStack(spacing: 4) {
                        Text("Địa điểm")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                HStack(alignment: .top, spacing: 16) {
                    appleQuickBadge(
                        symbol: "bookmark.fill",
                        title: "Đã lưu",
                        subtitle: "Địa điểm",
                        featured: false,
                        action: { model.onSavedTap?() }
                    )
                    appleQuickBadge(
                        symbol: "arrow.trianglehead.turn.up.right.diamond.fill",
                        fallbackSymbol: "arrow.triangle.turn.up.right.diamond.fill",
                        title: "Chỉ đường",
                        subtitle: "Xe máy",
                        featured: true,
                        action: { model.onDirectionsTap?() }
                    )
                    appleQuickBadge(
                        symbol: "fork.knife",
                        title: "Nhà hàng",
                        subtitle: "Gần đây",
                        featured: false,
                        action: { model.onRestaurantTap?() }
                    )
                    appleQuickBadge(
                        symbol: "cup.and.saucer.fill",
                        title: "Cà phê",
                        subtitle: "Gần đây",
                        featured: false,
                        action: { model.onCoffeeTap?() }
                    )
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func appleQuickBadge(
        symbol: String,
        fallbackSymbol: String? = nil,
        title: String,
        subtitle: String,
        featured: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let resolvedSymbol = UIImage(systemName: symbol) != nil ? symbol : (fallbackSymbol ?? symbol)
        Button(action: {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
            action()
        }) {
            VStack(spacing: 6) {
                ZStack {
                    if featured {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.34, green: 0.84, blue: 0.92),
                                        Color(red: 0.14, green: 0.62, blue: 0.84)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .shadow(color: Color.cyan.opacity(0.28), radius: 8, x: 0, y: 3)
                    } else {
                        Circle()
                            .fill(
                                colorScheme == .dark
                                    ? Color(red: 0.25, green: 0.55, blue: 0.82).opacity(0.28)
                                    : Color.blue.opacity(0.14)
                            )
                    }

                    Image(systemName: resolvedSymbol)
                        .font(.system(size: featured ? 26 : 24, weight: .semibold))
                        .foregroundStyle(
                            featured
                                ? Color.white
                                : (colorScheme == .dark
                                    ? Color(red: 0.44, green: 0.80, blue: 0.98)
                                    : Color.blue)
                        )
                }
                .frame(width: 60, height: 60)

                VStack(spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(featured ? .secondary : Color(red: 0.38, green: 0.72, blue: 0.98))
                        .lineLimit(1)
                }
            }
            .frame(width: 72)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 4. Floating Close Button When Inside "Đã lưu" Sheet (matches Apple Maps frame_03)

struct GMAppleSavedCloseView: View {
    @ObservedObject var model: GMAppleHUDModel

    var body: some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.55)
            model.onExploreTap?()
        }) {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .modifier(GMGlassCircleModifier(interactive: true))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - C-ABI Bridge for GMLiquidGlassUI.m (ARC-safe singleton controller)

private final class GMAppleHUDBridge {
    static let shared = GMAppleHUDBridge()
    let model = GMAppleHUDModel()

    lazy var weatherHost: UIHostingController<GMAppleWeatherPillView> = {
        let vc = UIHostingController(rootView: GMAppleWeatherPillView(model: model))
        vc.view.backgroundColor = .clear
        vc.view.isOpaque = false
        return vc
    }()

    lazy var controlsHost: UIHostingController<GMAppleMapControlsView> = {
        let vc = UIHostingController(rootView: GMAppleMapControlsView(model: model))
        vc.view.backgroundColor = .clear
        vc.view.isOpaque = false
        return vc
    }()

    lazy var sheetTopHost: UIHostingController<GMAppleHomeSheetTopView> = {
        let vc = UIHostingController(rootView: GMAppleHomeSheetTopView(model: model))
        vc.view.backgroundColor = .clear
        vc.view.isOpaque = false
        return vc
    }()

    lazy var savedCloseHost: UIHostingController<GMAppleSavedCloseView> = {
        let vc = UIHostingController(rootView: GMAppleSavedCloseView(model: model))
        vc.view.backgroundColor = .clear
        vc.view.isOpaque = false
        return vc
    }()
}

public typealias GMVoidCallback = @convention(c) () -> Void

@_cdecl("GMSwiftHUDGetWeatherView")
public func GMSwiftHUDGetWeatherView() -> Unmanaged<UIView> {
    Unmanaged.passUnretained(GMAppleHUDBridge.shared.weatherHost.view)
}

@_cdecl("GMSwiftHUDGetControlsView")
public func GMSwiftHUDGetControlsView() -> Unmanaged<UIView> {
    Unmanaged.passUnretained(GMAppleHUDBridge.shared.controlsHost.view)
}

@_cdecl("GMSwiftHUDGetSheetTopView")
public func GMSwiftHUDGetSheetTopView() -> Unmanaged<UIView> {
    Unmanaged.passUnretained(GMAppleHUDBridge.shared.sheetTopHost.view)
}

@_cdecl("GMSwiftHUDGetSavedCloseView")
public func GMSwiftHUDGetSavedCloseView() -> Unmanaged<UIView> {
    Unmanaged.passUnretained(GMAppleHUDBridge.shared.savedCloseHost.view)
}

@_cdecl("GMSwiftHUDSetCallbacks")
public func GMSwiftHUDSetCallbacks(
    _ onWeather: GMVoidCallback?,
    _ onLayers: GMVoidCallback?,
    _ onLocation: GMVoidCallback?,
    _ onSearch: GMVoidCallback?,
    _ onVoice: GMVoidCallback?,
    _ onProfile: GMVoidCallback?,
    _ onDirections: GMVoidCallback?,
    _ onSaved: GMVoidCallback?,
    _ onExplore: GMVoidCallback?,
    _ onRestaurant: GMVoidCallback?,
    _ onCoffee: GMVoidCallback?
) {
    let m = GMAppleHUDBridge.shared.model
    m.onWeatherTap = { onWeather?() }
    m.onLayersTap = { onLayers?() }
    m.onLocationTap = { onLocation?() }
    m.onSearchTap = { onSearch?() }
    m.onVoiceTap = { onVoice?() }
    m.onProfileTap = { onProfile?() }
    m.onDirectionsTap = { onDirections?() }
    m.onSavedTap = { onSaved?() }
    m.onExploreTap = { onExplore?() }
    m.onRestaurantTap = { onRestaurant?() }
    m.onCoffeeTap = { onCoffee?() }
}

@_cdecl("GMSwiftHUDUpdateWeather")
public func GMSwiftHUDUpdateWeather(_ textPtr: UnsafePointer<CChar>?, _ isNight: Bool) {
    let m = GMAppleHUDBridge.shared.model
    if let ptr = textPtr {
        let txt = String(cString: ptr).trimmingCharacters(in: .whitespacesAndNewlines)
        if !txt.isEmpty {
            if m.weatherText != txt { m.weatherText = txt }
            if !m.hasWeather { m.hasWeather = true }
            if m.isNight != isNight { m.isNight = isNight }
        }
    }
}

@_cdecl("GMSwiftHUDUpdateAvatar")
public func GMSwiftHUDUpdateAvatar(_ imgPtr: UnsafeRawPointer?) {
    let m = GMAppleHUDBridge.shared.model
    guard let ptr = imgPtr else { return }
    let img = Unmanaged<UIImage>.fromOpaque(ptr).takeUnretainedValue()
    if m.avatarImage !== img {
        m.avatarImage = img
    }
}

@_cdecl("GMSwiftHUDSetSavedTabActive")
public func GMSwiftHUDSetSavedTabActive(_ active: Bool) {
    let m = GMAppleHUDBridge.shared.model
    if m.isSavedTabActive != active {
        m.isSavedTabActive = active
    }
}
