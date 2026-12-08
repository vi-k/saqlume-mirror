/// Which list a row of the devices block comes from.
///
/// Not told by its name alone: a remembered address and the phone the server
/// lists at that address go by the same one, and they are not the same row —
/// one is where the phone answered once, the other where it answers now. An
/// iPhone is the same twice over: attached and remembered, it goes by its UDID
/// either way.
///
/// A stopped AVD is a third: an emulator not running, whose row stands while
/// it is leased — see `docs/records/2026-11-05-emulator-window-design.md`.
///
/// A lease on a phone no list has is a fourth: its row stands while the lease
/// does, so that the lease can be seen and released — see `leasedRowKey`.
enum DeviceRowKind { device, remembered, stopped, leased }
