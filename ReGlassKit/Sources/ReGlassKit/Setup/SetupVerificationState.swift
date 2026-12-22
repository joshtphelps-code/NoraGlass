import Foundation

/// One verification attempt's observed progress and required readings. Pure bookkeeping: no session, key or storage.
/// A result still requires READY, both trust directions, the expected serial and a measured battery reading.
struct SetupVerificationState {
    struct Verified: Sendable, Equatable {
        let battery: Int
        let info: PeerDeviceInfo
    }

    struct Update {
        var stage: SetupStage?
        var requestReadings = false
        var verified: Verified?
    }

    let expectedSerial: String
    private var ready = false
    private var info: PeerDeviceInfo?
    private var battery: Int?

    init(expectedSerial: String) {
        self.expectedSerial = expectedSerial
    }

    mutating func receive(_ event: LinkEvent, trustComplete: Bool,
                          keyRefused: Bool, keyRefusedWithCanary: Bool) throws -> Update {
        var update = Update()
        switch event {
        case .state(.connecting, _):
            ready = false
            info = nil
            battery = nil
            update.stage = .connect
        case .state(.linkSetup, _), .state(.trust, _):
            update.stage = .secure
        case .state(.ready, _):
            if keyRefused { throw ReGlassError.keyRefused }
            ready = true
            update.stage = .finish
            update.requestReadings = true
        case .state(.lost, _), .state(.disconnected, _):
            ready = false
            if keyRefused { throw ReGlassError.keyRefused }
        case .connectFailure(let error):
            // The session can name a Bluetooth/pairing failure. Do not hide it behind the overall 60 s deadline.
            throw error
        case .serviceMessage(let service, let type, let payload):
            if service == DataXService.peerBuildInfo, type == PeerBuildInfoMessageType.peerDeviceInfo,
               let decoded = try? PeerDeviceInfo.decode(payload) {
                if !decoded.serial.isEmpty, decoded.serial != expectedSerial { throw ReGlassError.serialMismatch }
                if keyRefusedWithCanary { throw ReGlassError.keyRefused }
                info = decoded
            } else if service == DataXService.status, DeviceStateReading.isDeviceState(type),
                      let percent = (try? DeviceStateReading.decode(payload))?.batteryPercent {
                battery = percent
            }
        default:
            break
        }
        if ready, trustComplete, let info, info.serial == expectedSerial, let battery {
            update.verified = Verified(battery: battery, info: info)
        }
        return update
    }
}
