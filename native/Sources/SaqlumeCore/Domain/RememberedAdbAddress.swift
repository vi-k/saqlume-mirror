import Foundation

/// The address a phone answered at, and when it did.
///
/// Kept because the adb server does not keep itself: on 2026-09-21 it vanished
/// three times in an afternoon, each time taking the owner's `logcat` with it
/// while the phone went on listening on 5555. Reconnecting then needs one
/// `host:connect` and no cable — but the address is readable only off the
/// phone, and the phone is reachable only over USB. So it is remembered.
///
/// Written only after a connect that worked, so a failure cannot spoil what is
/// known. The moment travels with it because an address is a promise that ages:
/// yesterday's may belong to another device today, and the owner is shown how
/// old it is rather than being asked to trust it.
struct RememberedAdbAddress: Codable, Equatable, Sendable {
    let serial: String
    let model: String?
    /// Who made the phone, as it said so at the press — see
    /// `AdbActions.whatThePhoneSays(onTransport:)`. Nothing for a row written
    /// before anybody asked, and for a phone that would not say. The same for
    /// the three below, so that the row and the card of a phone that has gone
    /// still call it what it called itself.
    let manufacturer: String?
    let phoneName: String?
    let androidRelease: String?
    let androidSdk: Int?
    let address: String
    let rememberedAt: Date

    init(
        serial: String,
        model: String?,
        manufacturer: String? = nil,
        phoneName: String? = nil,
        androidRelease: String? = nil,
        androidSdk: Int? = nil,
        address: String,
        rememberedAt: Date
    ) {
        self.serial = serial
        self.model = model
        self.manufacturer = manufacturer
        self.phoneName = phoneName
        self.androidRelease = androidRelease
        self.androidSdk = androidSdk
        self.address = address
        self.rememberedAt = rememberedAt
    }

    init(serial: String, model: String?, said: AdbPhoneSays, address: String, rememberedAt: Date) {
        self.init(
            serial: serial,
            model: model,
            manufacturer: said.maker,
            phoneName: said.name,
            androidRelease: said.release,
            androidSdk: said.sdk,
            address: address,
            rememberedAt: rememberedAt
        )
    }

    /// What the phone said about itself when it was remembered.
    var said: AdbPhoneSays {
        AdbPhoneSays(maker: manufacturer, name: phoneName, release: androidRelease, sdk: androidSdk)
    }
}
