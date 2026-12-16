import Foundation
import CoreAudio
import AudioToolbox

/// Системная громкость выходного устройства по умолчанию.
/// Слушает изменения извне (клавиши громкости, другие приложения).
final class SystemVolume {
    static let shared = SystemVolume()

    /// Вызывается в главном потоке при изменении системной громкости извне.
    var onChange: ((Double?) -> Void)?

    private var deviceID: AudioDeviceID = 0
    private var deviceListeners: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var systemListenerInstalled = false

    private init() {
        installDefaultDeviceListener()
        switchToDevice(defaultDevice())
    }

    // MARK: - Адреса свойств

    private func outputAddress(_ selector: AudioObjectPropertySelector,
                               element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: element)
    }

    private var globalAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    // MARK: - Устройство вывода

    private func defaultDevice() -> AudioDeviceID {
        var device = AudioDeviceID(0)
        var addr = globalAddress
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                                &addr, 0, nil, &size, &device)
        return status == noErr ? device : 0
    }

    private func installDefaultDeviceListener() {
        guard !systemListenerInstalled else { return }
        systemListenerInstalled = true
        var addr = globalAddress
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.switchToDevice(self.defaultDevice())
                self.onChange?(self.readVolume())
            }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                               &addr, DispatchQueue.main, block) == noErr {
            defaultDeviceListener = block
        }
    }

    private func switchToDevice(_ device: AudioDeviceID) {
        removeDeviceListeners()
        deviceID = device
        guard device != 0 else { return }
        addDeviceListener(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, device: device)
        addDeviceListener(kAudioDevicePropertyVolumeScalar, device: device)
        addDeviceListener(kAudioDevicePropertyMute, device: device)
    }

    private func addDeviceListener(_ selector: AudioObjectPropertySelector, device: AudioDeviceID) {
        var addr = outputAddress(selector)
        guard AudioObjectHasProperty(device, &addr) else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.onChange?(self.readVolume())
            }
        }
        if AudioObjectAddPropertyListenerBlock(device, &addr, DispatchQueue.main, block) == noErr {
            deviceListeners.append((selector, block))
        }
    }

    private func removeDeviceListeners() {
        guard deviceID != 0 else { return }
        for (selector, block) in deviceListeners {
            var addr = outputAddress(selector)
            AudioObjectRemovePropertyListenerBlock(deviceID, &addr, DispatchQueue.main, block)
        }
        deviceListeners.removeAll()
        deviceID = 0
    }

    // MARK: - Чтение / запись

    private func readFloat(device: AudioDeviceID,
                           selector: AudioObjectPropertySelector,
                           element: AudioObjectPropertyElement) -> Float32? {
        var addr = outputAddress(selector, element: element)
        guard AudioObjectHasProperty(device, &addr) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func writeFloat(device: AudioDeviceID,
                            selector: AudioObjectPropertySelector,
                            element: AudioObjectPropertyElement,
                            value: Float32) -> Bool {
        var addr = outputAddress(selector, element: element)
        guard AudioObjectHasProperty(device, &addr) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue else {
            return false
        }
        var v = value
        let status = AudioObjectSetPropertyData(device, &addr, 0, nil,
                                                UInt32(MemoryLayout<Float32>.size), &v)
        return status == noErr
    }

    func readVolume() -> Double? {
        let device = deviceID != 0 ? deviceID : defaultDevice()
        guard device != 0 else { return nil }
        if let v = readFloat(device: device,
                             selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                             element: kAudioObjectPropertyElementMain) {
            return Double(min(max(v, 0), 1))
        }
        if let v = readFloat(device: device,
                             selector: kAudioDevicePropertyVolumeScalar,
                             element: kAudioObjectPropertyElementMain) {
            return Double(min(max(v, 0), 1))
        }
        let left = readFloat(device: device, selector: kAudioDevicePropertyVolumeScalar, element: 1)
        let right = readFloat(device: device, selector: kAudioDevicePropertyVolumeScalar, element: 2)
        if let left, let right {
            return Double(min(max((left + right) / 2, 0), 1))
        }
        if let left { return Double(min(max(left, 0), 1)) }
        if let right { return Double(min(max(right, 0), 1)) }
        return nil
    }

    @discardableResult
    func writeVolume(_ value: Double) -> Bool {
        let device = deviceID != 0 ? deviceID : defaultDevice()
        guard device != 0 else { return false }
        let clamped = Float32(min(max(value, 0), 1))

        if writeFloat(device: device,
                      selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                      element: kAudioObjectPropertyElementMain,
                      value: clamped) {
            return true
        }
        if writeFloat(device: device,
                      selector: kAudioDevicePropertyVolumeScalar,
                      element: kAudioObjectPropertyElementMain,
                      value: clamped) {
            return true
        }
        let left = writeFloat(device: device, selector: kAudioDevicePropertyVolumeScalar, element: 1, value: clamped)
        let right = writeFloat(device: device, selector: kAudioDevicePropertyVolumeScalar, element: 2, value: clamped)
        return left || right
    }

    func readMute() -> Bool? {
        let device = deviceID != 0 ? deviceID : defaultDevice()
        guard device != 0 else { return nil }
        var addr = outputAddress(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &addr) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value)
        return status == noErr ? value != 0 : nil
    }

    @discardableResult
    func writeMute(_ muted: Bool) -> Bool {
        let device = deviceID != 0 ? deviceID : defaultDevice()
        guard device != 0 else { return false }
        var addr = outputAddress(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &addr) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue else {
            return false
        }
        var value: UInt32 = muted ? 1 : 0
        let status = AudioObjectSetPropertyData(device, &addr, 0, nil,
                                                UInt32(MemoryLayout<UInt32>.size), &value)
        return status == noErr
    }
}
