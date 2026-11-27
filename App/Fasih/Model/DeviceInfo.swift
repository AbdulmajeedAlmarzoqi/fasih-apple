import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// The device Fasih is running on, so that every instruction names it and follows its own
/// steps: Settings on iPhone and iPad, System Settings and VoiceOver Utility on Mac
/// (including an iPhone or iPad app running on a Mac).
enum DeviceKind: Sendable {
    case iPhone, iPad, mac

    @MainActor static let current: DeviceKind = {
        #if os(macOS)
        return .mac
        #else
        let process = ProcessInfo.processInfo
        if process.isiOSAppOnMac || process.isMacCatalystApp { return .mac }
        switch UIDevice.current.userInterfaceIdiom {
        case .pad: return .iPad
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
        }
    }

    /// True where VoiceOver is set up in the Settings app (iPhone, iPad).
    var usesSettingsApp: Bool { self != .mac }

    /// True on an iPhone or iPad with a Home button. These are the models that run iOS and
    /// iPadOS 18, Fasih's earliest release: iPhone SE (2nd and 3rd generation), iPad (7th to
    /// 9th generation), iPad Air (3rd generation) and iPad mini (5th generation). Apple makes
    /// no new models with a Home button, so the list is complete.
    static let hasHomeButton = homeButtonModels.contains(modelIdentifier)

    private static let homeButtonModels: Set<String> = [
        "iPhone12,8", "iPhone14,6",   // iPhone SE (2nd, 3rd generation)
        "iPad7,11", "iPad7,12",       // iPad (7th generation)
        "iPad11,6", "iPad11,7",       // iPad (8th generation)
        "iPad12,1", "iPad12,2",       // iPad (9th generation)
        "iPad11,3", "iPad11,4",       // iPad Air (3rd generation)
        "iPad11,1", "iPad11,2",       // iPad mini (5th generation)
    ]

    /// The hardware model, such as "iPhone14,6"; in Simulator, the simulated model.
    private static var modelIdentifier: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

/// How a foldable iPhone (iPhone Duo) stands: closed, using its outer display, or open (fully
/// or partly), using its inner display. `none` on a device without a hinge, and before iOS
/// 27.1, which reports the hinge.
enum Fold: Equatable, Sendable {
    case none, closed, open
}

/// Whether the device's own language is Arabic. VoiceOver speaks the device's language with
/// its main voice; any other language needs Arabic added to the Rotor Languages.
enum DeviceLanguage {
    static var isArabic: Bool { (Locale.preferredLanguages.first ?? "").hasPrefix("ar") }
}

/// Apple's names for system features that differ between releases.
enum SystemNames {
    /// The Accessibility setting for Speak Selection and Speak Screen: Spoken Content, called
    /// Read & Speak from iOS, iPadOS and macOS 26.
    static var spokenContent: String {
        if #available(iOS 26, macOS 26, *) { return String(localized: "Read & Speak") }
        return String(localized: "Spoken Content")
    }

    /// True from iOS and iPadOS 26, where VoiceOver's Speech settings have a Primary Voice and
    /// Add Rotor Voice; earlier releases have Voice and Add New Language.
    static var hasPrimaryVoice: Bool {
        if #available(iOS 26, macOS 26, *) { return true }
        return false
    }
}
