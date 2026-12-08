import 'package:flutter/foundation.dart' show listEquals;

import '../ipc/protocol_codec.dart';
import 'device_row_kind.dart';
import 'protocol_values.dart';

/// The name the row of this iPhone goes by in the devices block, attached or
/// not, and so the name a press on it and the sentence under it go by.
///
/// Prefixed, unlike the names of adb rows: a UDID could not collide with a
/// serial or an address in practice, but the block tells its rows apart by this
/// string and two lists feed it. A prefix says which list a row came from
/// without anyone having to know what a UDID looks like.
String iosRowKey(String udid) => 'ios-$udid';

/// The name the row of an iOS simulator goes by, booted or not: prefixed
/// apart from an iPhone's, because the two come from two lists.
String simulatorRowKey(String udid) => 'sim-$udid';

/// Where an iOS device is attached.
///
/// `usbmuxd` knows the cable and Wi-Fi sync and nothing else; [unknown] is a
/// word from a later helper, which the panel draws no mark for rather than
/// inventing one.
enum IosDeviceLink {
  usb,
  network,
  other,
  unknown;

  static IosDeviceLink fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// What Flutter would say about an iPhone, in the order it says it:
/// `runner/target_devices.dart` refuses an unpaired phone first, then one whose
/// Developer Mode it cannot see as on, then one it cannot reach. Before any of
/// that it has to list the phone at all, and that it asks `xcdevice`:
/// [unlisted] is a phone CoreDevice calls ready and `flutter devices` does not
/// show — 2026-10-07, for eight minutes after the Mac changed networks.
enum XcodeReadiness { ready, unpaired, developerMode, unreachable, unlisted }

/// What Xcode says about an iPhone — the three things `flutter run` decides by,
/// by the owner's word of 2026-09-26: «мне же нужен не сам факт наличия
/// телефона в сети, а отладка на нём».
///
/// Absent from a row whenever there is no Xcode, or it failed, or it does not
/// know the phone; the row is then what it was before. See
/// `docs/records/2026-09-26-an-iphone-ready-for-debugging-design.md`.
class XcodeView {
  const XcodeView({
    required this.developerModeEnabled,
    required this.paired,
    this.reach,
    this.listed,
  });

  /// Anything but `enabled` is off, a missing word included: that is how
  /// Flutter reads it, and how it refused a phone that had Developer Mode on
  /// all along on 2026-09-26.
  factory XcodeView.fromJson(Map<String, Object?> json) => XcodeView(
    developerModeEnabled: json['developer_mode'] == 'enabled',
    paired: json['paired'] == true,
    reach: json['reach'] == null ? null : IosDeviceLink.fromWire(json['reach']),
    listed: json['listed'] is bool ? json['listed']! as bool : null,
  );

  static XcodeView? maybe(Map<String, Object?> json) => json['xcode'] == null
      ? null
      : XcodeView.fromJson(requiredObject(json, 'xcode'));

  final bool developerModeEnabled;
  final bool paired;

  /// How Xcode reaches the phone now, and nothing when it cannot.
  final IosDeviceLink? reach;

  /// Whether `xcdevice list` calls the phone available, which is the list
  /// `flutter devices` is drawn from. Null when the helper has not heard —
  /// an older helper, the first seconds of an open panel, an Xcode without
  /// the tool — and null is not a «no».
  final bool? listed;

  XcodeReadiness get readiness => !paired
      ? XcodeReadiness.unpaired
      : !developerModeEnabled
      ? XcodeReadiness.developerMode
      : reach == null
      ? XcodeReadiness.unreachable
      : listed == false
      ? XcodeReadiness.unlisted
      : XcodeReadiness.ready;

  /// Whether «prepare» has something to do and a way to do it: Developer Mode
  /// unconfirmed on a paired phone Xcode reaches. Never on an unpaired one —
  /// the same command there could ask the owner on the phone whether to trust
  /// this Mac.
  bool get canPrepare =>
      readiness == XcodeReadiness.developerMode && reach != null;

  /// Whether «pair» has something to do and a way to do it: an unpaired phone
  /// Xcode reaches. On 2026-10-05 that was a phone on the cable — `paired:
  /// false`, `reach: usb` — and CoreDevice paired it in 0.27 s.
  bool get canPair => readiness == XcodeReadiness.unpaired && reach != null;

  @override
  bool operator ==(Object other) =>
      other is XcodeView &&
      other.developerModeEnabled == developerModeEnabled &&
      other.paired == paired &&
      other.reach == reach &&
      other.listed == listed;

  @override
  int get hashCode => Object.hash(developerModeEnabled, paired, reach, listed);
}

/// One iOS device, as the helper saw it.
class IosDevice {
  const IosDevice({
    required this.udid,
    required this.link,
    this.name,
    this.model,
    this.systemVersion,
    this.xcode,
  });

  factory IosDevice.fromJson(Map<String, Object?> json) => IosDevice(
    udid: requiredString(json, 'udid'),
    link: IosDeviceLink.fromWire(json['link']),
    name: optionalString(json, 'name'),
    model: optionalString(json, 'model'),
    systemVersion: optionalString(json, 'system_version'),
    xcode: XcodeView.maybe(json),
  );

  /// What `usbmuxd` knows the device by, and the only field it cannot decline:
  /// it outlives cables, addresses and names, which is why it is the identity
  /// here where an Android phone needs a serial asked for.
  final String udid;
  final IosDeviceLink link;

  /// What its owner called it — «iPhone (nashol)». Nothing from a phone that
  /// would not say: locked, or attached to a Mac it has not been told to trust.
  final String? name;

  /// «iPhone 13 mini», said by the phone itself, or the model code from one too
  /// old to know the friendly name.
  final String? model;
  final String? systemVersion;

  /// What Xcode says of it. A phone `usbmuxd` has lost can be here all the
  /// same, lit by Xcode's own reach and link — 2026-09-26 23:12.
  final XcodeView? xcode;

  /// What to call it: its own name, and the UDID when it gave none. A UDID is a
  /// poor name and an honest one.
  String get title => name ?? udid;

  @override
  bool operator ==(Object other) =>
      other is IosDevice &&
      other.udid == udid &&
      other.link == link &&
      other.name == name &&
      other.model == model &&
      other.systemVersion == systemVersion &&
      other.xcode == xcode;

  @override
  int get hashCode =>
      Object.hash(udid, link, name, model, systemVersion, xcode);
}

/// An iPhone the helper knows by what it once said on the cable, and that
/// `usbmuxd` does not list right now.
///
/// No link and no age. It is not attached, so it has no link; and the helper
/// looks at `usbmuxd` only while the devices block is on screen, so «not seen
/// since» would count the hours the panel was shut as hours the phone was
/// away — by the owner's word of 2026-09-25, the row says neither.
class RememberedIosDevice {
  const RememberedIosDevice({
    required this.udid,
    this.name,
    this.model,
    this.systemVersion,
    this.xcode,
  });

  factory RememberedIosDevice.fromJson(Map<String, Object?> json) =>
      RememberedIosDevice(
        udid: requiredString(json, 'udid'),
        name: optionalString(json, 'name'),
        model: optionalString(json, 'model'),
        systemVersion: optionalString(json, 'system_version'),
        xcode: XcodeView.maybe(json),
      );

  final String udid;
  final String? name;
  final String? model;
  final String? systemVersion;

  /// What Xcode says of it: never that it reaches it — that phone is among
  /// the attached ones — but it can still say it is unpaired.
  final XcodeView? xcode;

  /// What to call it, by the rule [IosDevice.title] follows.
  String get title => name ?? udid;

  @override
  bool operator ==(Object other) =>
      other is RememberedIosDevice &&
      other.udid == udid &&
      other.name == name &&
      other.model == model &&
      other.systemVersion == systemVersion &&
      other.xcode == xcode;

  @override
  int get hashCode => Object.hash(udid, name, model, systemVersion, xcode);
}

/// An iOS simulator of this Mac, as CoreSimulator lists it — booted or not.
///
/// Leased like a phone since 2026-11-06, under its UDID: see
/// `docs/records/2026-11-06-simulator-lease-design.md`. The block draws a
/// booted one, and a stopped one that is leased or pinned.
class IosSimulator {
  const IosSimulator({
    required this.udid,
    required this.name,
    required this.systemVersion,
    required this.booted,
  });

  factory IosSimulator.fromJson(Map<String, Object?> json) {
    final booted = json['booted'];
    if (booted is! bool) throw invalidProtocolMessage();
    return IosSimulator(
      udid: requiredString(json, 'udid'),
      name: requiredString(json, 'name'),
      systemVersion: requiredString(json, 'system_version'),
      booted: booted,
    );
  }

  /// What CoreSimulator keeps it under, and what its lease goes by.
  final String udid;

  /// «HisBible bench», or the model it was made as. Two simulators of two
  /// iOS versions can share it.
  final String name;

  /// `26.5`, from the runtime it runs.
  final String systemVersion;
  final bool booted;

  @override
  bool operator ==(Object other) =>
      other is IosSimulator &&
      other.udid == udid &&
      other.name == name &&
      other.systemVersion == systemVersion &&
      other.booted == booted;

  @override
  int get hashCode => Object.hash(udid, name, systemVersion, booted);
}

/// The iOS half of what the devices block draws.
class IosFacts {
  const IosFacts({
    required this.devices,
    this.remembered = const [],
    this.simulators = const [],
  });

  /// One device per UDID, whatever came down the wire.
  ///
  /// The helper already collapses a phone that `usbmuxd` lists twice — on the
  /// cable and on Wi-Fi sync at once — and this stands behind it because the
  /// block keys its rows by the UDID: a repeat would not draw a phone twice, it
  /// would blank the block with a duplicate key. A dropped row is a smaller
  /// lie than a dark panel.
  ///
  /// The same for [remembered], against the attached ones as well: an iPhone
  /// in both lists would be two rows under one name.
  factory IosFacts.fromJson(Map<String, Object?> json) {
    final byUdid = <String, IosDevice>{};
    for (final device in requiredObjectList(
      json,
      'devices',
    ).map(IosDevice.fromJson)) {
      byUdid.putIfAbsent(device.udid, () => device);
    }
    final away = <String, RememberedIosDevice>{};
    // Absent from a helper older than 2026-09-25, which knew only what is
    // attached — and then there is nothing remembered to draw.
    final remembered = json['remembered'] == null
        ? const <Map<String, Object?>>[]
        : requiredObjectList(json, 'remembered');
    for (final device in remembered.map(RememberedIosDevice.fromJson)) {
      if (byUdid.containsKey(device.udid)) continue;
      away.putIfAbsent(device.udid, () => device);
    }
    // Absent from a helper older than 2026-11-06, which listed no simulators.
    final simulators = <String, IosSimulator>{};
    if (json['simulators'] != null) {
      for (final simulator in requiredObjectList(
        json,
        'simulators',
      ).map(IosSimulator.fromJson)) {
        simulators.putIfAbsent(simulator.udid, () => simulator);
      }
    }
    return IosFacts(
      devices: List.unmodifiable(byUdid.values),
      remembered: List.unmodifiable(away.values),
      simulators: List.unmodifiable(simulators.values),
    );
  }

  /// Before anything was asked, and on a helper too old to know the route.
  static const IosFacts unknown = IosFacts(devices: []);

  final List<IosDevice> devices;

  /// What the helper knows of iPhones that are not attached, by the owner's
  /// word of 2026-09-25: a phone on Wi-Fi sync comes and goes by the minute,
  /// and a row that came and went with it made the block jump each time. Only
  /// phones missing from [devices].
  final List<RememberedIosDevice> remembered;

  /// Every iOS simulator of this Mac, one per UDID, booted or not.
  final List<IosSimulator> simulators;

  /// Which kind of row goes by [key] in this answer: an attached iPhone, a
  /// remembered one, a booted simulator or a stopped one. Null for a key no
  /// iOS row goes by.
  DeviceRowKind? rowOf(String key) {
    for (final simulator in simulators) {
      if (simulatorRowKey(simulator.udid) == key) {
        return simulator.booted ? DeviceRowKind.device : DeviceRowKind.stopped;
      }
    }
    if (devices.any((device) => iosRowKey(device.udid) == key)) {
      return DeviceRowKind.device;
    }
    if (remembered.any((device) => iosRowKey(device.udid) == key)) {
      return DeviceRowKind.remembered;
    }
    return null;
  }

  bool get isEmpty =>
      devices.isEmpty && remembered.isEmpty && simulators.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is IosFacts &&
      listEquals(other.devices, devices) &&
      listEquals(other.remembered, remembered) &&
      listEquals(other.simulators, simulators);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(devices),
    Object.hashAll(remembered),
    Object.hashAll(simulators),
  );
}
