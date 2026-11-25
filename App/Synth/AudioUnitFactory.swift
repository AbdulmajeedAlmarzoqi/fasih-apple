import AVFoundation

/// The extension's principal class: the system asks it for the speech synthesizer audio unit.
/// (The extension point is com.apple.AudioUnit, without a UI: with com.apple.AudioUnit-UI the
/// system never asks the unit for its voices.)
public final class AudioUnitFactory: NSObject, AUAudioUnitFactory {
    public func beginRequest(with context: NSExtensionContext) {}

    @objc public func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        try FasihSynthAudioUnit(componentDescription: componentDescription, options: [])
    }
}
