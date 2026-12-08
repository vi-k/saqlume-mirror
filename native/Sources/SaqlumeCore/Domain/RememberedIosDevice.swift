import Foundation

/// What one iOS device said about itself, kept between runs of the helper.
///
/// The key is the UDID rather than a name or a place, for the reason the panel
/// keys its rows by it: a phone changes its name, its address and its cable,
/// and never this.
struct RememberedIosDevice: Equatable, Sendable {
    let udid: String
    let details: IosDeviceDetails
    /// When the phone said it. The age is what decides whether the next cable
    /// asks again — see `LiveHelperDaemon.details(of:)`.
    let rememberedAt: Date
}
