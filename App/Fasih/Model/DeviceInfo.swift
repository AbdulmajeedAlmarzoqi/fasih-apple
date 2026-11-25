import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// The device Fasih is running on, so that every instruction names it and follows its own
/// steps: Settings on iPhone, iPad and Apple Vision Pro, System Settings and VoiceOver
/// Utility on Mac (including an iPhone or iPad app running on a Mac).
enum DeviceKind: Sendable {
    case iPhone, iPad, mac, visionPro

    @MainActor static let current: DeviceKind = {
        #if os(macOS)
        return .mac
        #elseif os(visionOS)
        return .visionPro
        #else
        let process = ProcessInfo.processInfo
        if process.isiOSAppOnMac || process.isMacCatalystApp { return .mac }
        if #available(iOS 26.1, *), process.isiOSAppOnVision { return .visionPro }
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: return .iPad
        case .vision: return .visionPro
        case .mac: return .mac
        default: return .iPhone
        }
        #endif
    }()

    /// Apple's name for the device. Apple writes it the same way in every language.
    var name: String {
        switch self {
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        case .mac: "Mac"
        case .visionPro: "Apple Vision Pro"
        }
    }

    /// True where VoiceOver is set up in the Settings app (iPhone, iPad, Apple Vision Pro).
    var usesSettingsApp: Bool { self != .mac }

    /// An iPhone or iPad with a Home button has no bottom safe area (the Home indicator of
    /// newer models needs one).
    @MainActor static var hasHomeButton: Bool {
        #if os(iOS)
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return (window?.safeAreaInsets.bottom ?? 1) == 0
        #else
        return false
        #endif
    }
}

/// Whether the device's own language is Arabic. VoiceOver speaks the device's language with
/// its main voice; any other language needs Arabic added to the Rotor Languages.
enum DeviceLanguage {
    static var isArabic: Bool { (Locale.preferredLanguages.first ?? "").hasPrefix("ar") }
}

/// Apple's names for system features that differ between releases.
enum SystemNames {
    /// The Accessibility setting for Speak Selection and Speak Screen: Spoken Content, called
    /// Read & Speak from iOS, iPadOS, macOS and visionOS 26.
    static var spokenContent: String {
        if #available(iOS 26, macOS 26, visionOS 26, *) { return String(localized: "Read & Speak") }
        return String(localized: "Spoken Content")
    }

    /// True from iOS and iPadOS 26, where VoiceOver's Speech settings have a Primary Voice and
    /// Add Rotor Voice; earlier releases have Voice and Add New Language.
    static var hasPrimaryVoice: Bool {
        if #available(iOS 26, macOS 26, visionOS 26, *) { return true }
        return false
    }
}
