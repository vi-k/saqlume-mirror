import 'package:flutter/foundation.dart' show listEquals;

import '../ipc/protocol_codec.dart';
import 'device_row_kind.dart';
import 'protocol_values.dart';

/// What state the adb server sees a device in.
///
/// The list is held to `protocol/fixtures/adb-device-states.json` from both
/// sides. `other` is the server's own invention travelling as words in
/// [AdbDevice.stateText]; `unknown` is a code from a later helper that this
/// build has no word for at all.
/// What the owner asked of adb from the devices block, while its answer has
/// not come back.
///
/// Kept by kind and not only as «busy»: the block says in words what is going
/// on under the row, by the owner's word of 2026-09-24 — a row whose buttons
/// simply vanished for twelve seconds told him nothing.
///
/// [prepare] is the iPhone's: what Xcode does to a phone before a build, done
/// on a press when Flutter would refuse the phone over Developer Mode. [pair]
/// is the iPhone's too: pairing with Xcode a phone Flutter would refuse as
/// unpaired.
enum AdbPress {
  toWifi,
  connectAgain,
  forget,
  disconnect,
  startServer,
  prepare,
  pair,

  /// The owner taking a phone's lease, or ending one: see
  /// `AppController.setDeviceLease`.
  takeLease,
  releaseLease,

  /// The owner asking the session holding a phone to finish and give it
  /// back: see `AppController.handOverDeviceLease`.
  handOverLease,

  /// The owner turning a simulator or an emulator off: see
  /// `AppController.shutDownDevice`.
  shutDown,

  /// The owner bringing an emulator's window forward, and starting one that
  /// is not running: see `AppController.showEmulator`. [startEmulator] stays
  /// under way until adb lists the emulator it started.
  showEmulator,
  startEmulator,

  /// The same two for an iOS simulator: see `AppController.showSimulator`.
  /// [startSimulator] stays under way until the helper lists it booted.
  showSimulator,
  startSimulator,
}

/// The name the row of a stopped AVD goes by: prefixed, so that it can
/// never be taken for a serial or an address.
String avdRowKey(String avd) => 'avd-$avd';

enum AdbDeviceState {
  device,
  offline,
  unauthorized,
  authorizing,
  connecting,
  bootloader,
  recovery,
  sideload,
  noPermissions,
  other,
  unknown;

  static AdbDeviceState fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// How the server reaches the device.
enum AdbDeviceLink {
  /// On the cable, which is the only place a switch to Wi-Fi can start.
  usb,

  /// Somewhere on the network, at an address of its own.
  network,

  /// An emulator, or anything else neither side has a word for.
  other,

  /// A word from a later helper. Never sent, only read.
  unknown;

  static AdbDeviceLink fromWire(Object? value) =>
      enumFromWireName(value, values) ?? unknown;
}

/// One device, as the helper saw it.
class AdbDevice {
  const AdbDevice({
    required this.serial,
    required this.state,
    required this.link,
    this.stateText,
    this.model,
    this.address,
    this.phoneSerial,
    this.manufacturer,
    this.phoneName,
    this.androidRelease,
    this.androidSdk,
    this.avdName,
    this.avdWindow,
    this.wirelessDebugging = false,
  });

  factory AdbDevice.fromJson(Map<String, Object?> json) => AdbDevice(
    serial: requiredString(json, 'serial'),
    state: AdbDeviceState.fromWire(json['state']),
    link: AdbDeviceLink.fromWire(json['link']),
    stateText: optionalString(json, 'state_text'),
    model: optionalString(json, 'model'),
    address: optionalString(json, 'address'),
    phoneSerial: optionalString(json, 'phone_serial'),
    manufacturer: optionalString(json, 'manufacturer'),
    phoneName: optionalString(json, 'phone_name'),
    androidRelease: optionalString(json, 'android_release'),
    androidSdk: _optionalLevel(json),
    avdName: optionalString(json, 'avd_name'),
    avdWindow: switch (json['avd_window']) {
      final bool window => window,
      _ => null,
    },
    wirelessDebugging: json['wireless_debugging'] == true,
  );

  final String serial;
  final AdbDeviceState state;
  final AdbDeviceLink link;

  /// The server's own word, and only when [state] is [AdbDeviceState.other].
  final String? stateText;
  final String? model;

  /// `<host>:<port>`, and only for a device on the network. For a phone on
  /// Android's «Wireless debugging» it is the name of the service it announces,
  /// `adb-<serial>-<suffix>._adb-tls-connect._tcp`: the server knows it by no
  /// address, and that name is where it disconnects the phone.
  final String? address;

  /// The serial printed on the phone, when the helper could learn it: its own
  /// name on the cable, and what it answered on the network. Nothing for an
  /// emulator, for a phone that did not answer, and from a helper too old to
  /// ask.
  ///
  /// This is the phone's identity, and [serial] is not: on the network that one
  /// is the address, and DHCP hands an address to whoever asks next.
  final String? phoneSerial;

  /// Who made the phone, as it said so when the helper asked: the server's
  /// list has no word for it. Nothing for a phone that did not answer, and
  /// from a helper too old to ask.
  final String? manufacturer;

  /// The name the phone goes by — «Galaxy A55 5G» where the server prints
  /// `SM_A556E` — as it said so when the helper asked. Nothing for a phone
  /// that did not answer, and from a helper too old to ask.
  final String? phoneName;

  /// The Android it runs as a person says it, `16`, and its API level, `36`.
  /// Nothing for a phone that did not say.
  final String? androidRelease;
  final int? androidSdk;

  /// The name of the emulator's AVD, `Pixel_4`, as the emulator said it.
  /// Nothing for a phone, for an emulator that did not say, and from a
  /// helper too old to ask. The lease keeps an emulator under it: the port
  /// in [serial] is only where it runs today.
  final String? avdName;

  /// Whether the emulator was started with a window, as the helper read it
  /// off the emulator's command line: false for one started with
  /// `-no-window`, which has nothing to bring forward. Nothing for a phone,
  /// for an emulator whose process the helper could not read, and from a
  /// helper too old to look — and then the card offers the press, and the
  /// press says what it found.
  final bool? avdWindow;

  /// Whether this is a phone on Android's «Wireless debugging», which the
  /// server names by the service it announces — see [address]. The same phone
  /// on `adb tcpip` can stand beside it under the same name, and this is what
  /// tells the two rows apart. False from a helper too old to say.
  final bool wirelessDebugging;

  /// What to call it: the name the phone goes by, then the model when the
  /// server printed one, then the serial. A serial is a sticker on the back of
  /// the phone, a model is a code, and the name is what a person calls it — by
  /// the owner's word of 2026-10-14, «имя показывать и в ряду и в карточке».
  ///
  /// An emulator that named its AVD goes by it, with spaces where the AVD has
  /// underscores: `Medium Phone API 36.1`, as Android Studio shows it. Its
  /// own name is the build's, `sdk_gphone64_arm64`, the same on every AVD.
  String get name =>
      avdName?.replaceAll('_', ' ') ?? phoneName ?? model ?? serial;

  /// What tells this phone from another of the same model, and the name its
  /// lease is kept under. An emulator's AVD, else the serial when it is
  /// known, and otherwise the name the server uses — an address, which is at
  /// least where this one answers today.
  String get identity => avdName ?? phoneSerial ?? serial;

  /// An emulator: a device the server reaches on its own and names
  /// `emulator-<port>`.
  bool get isEmulator =>
      link == AdbDeviceLink.other && _emulatorSerial.hasMatch(serial);

  static final _emulatorSerial = RegExp(r'^emulator-[0-9]+$');

  @override
  bool operator ==(Object other) =>
      other is AdbDevice &&
      other.serial == serial &&
      other.state == state &&
      other.link == link &&
      other.stateText == stateText &&
      other.model == model &&
      other.address == address &&
      other.phoneSerial == phoneSerial &&
      other.manufacturer == manufacturer &&
      other.phoneName == phoneName &&
      other.androidRelease == androidRelease &&
      other.androidSdk == androidSdk &&
      other.avdName == avdName &&
      other.avdWindow == avdWindow &&
      other.wirelessDebugging == wirelessDebugging;

  @override
  int get hashCode => Object.hash(
    serial,
    state,
    link,
    stateText,
    model,
    address,
    phoneSerial,
    manufacturer,
    phoneName,
    androidRelease,
    androidSdk,
    avdName,
    avdWindow,
    wirelessDebugging,
  );
}

/// An address that worked once, kept for the minute the server is gone.
class RememberedAdbAddress {
  const RememberedAdbAddress({
    required this.serial,
    required this.address,
    required this.rememberedAt,
    this.model,
    this.manufacturer,
    this.phoneName,
    this.androidRelease,
    this.androidSdk,
  });

  factory RememberedAdbAddress.fromJson(Map<String, Object?> json) =>
      RememberedAdbAddress(
        serial: requiredString(json, 'serial'),
        address: requiredString(json, 'address'),
        rememberedAt: requiredDateTime(json, 'remembered_at'),
        model: optionalString(json, 'model'),
        manufacturer: optionalString(json, 'manufacturer'),
        phoneName: optionalString(json, 'phone_name'),
        androidRelease: optionalString(json, 'android_release'),
        androidSdk: _optionalLevel(json),
      );

  final String serial;
  final String address;
  final DateTime rememberedAt;
  final String? model;

  /// Who made the phone, written down at the press that remembered it.
  /// Nothing for a row written before anybody asked — and the same for the
  /// three below.
  final String? manufacturer;
  final String? phoneName;
  final String? androidRelease;
  final int? androidSdk;

  /// What to call it, by the same rule as [AdbDevice.name].
  String get name => phoneName ?? model ?? serial;

  @override
  bool operator ==(Object other) =>
      other is RememberedAdbAddress &&
      other.serial == serial &&
      other.address == address &&
      other.rememberedAt == rememberedAt &&
      other.model == model &&
      other.manufacturer == manufacturer &&
      other.phoneName == phoneName &&
      other.androidRelease == androidRelease &&
      other.androidSdk == androidSdk;

  @override
  int get hashCode => Object.hash(
    serial,
    address,
    rememberedAt,
    model,
    manufacturer,
    phoneName,
    androidRelease,
    androidSdk,
  );
}

/// An API level the helper may leave out.
int? _optionalLevel(Map<String, Object?> json) =>
    json['android_sdk'] == null ? null : requiredInt(json, 'android_sdk');

/// Whether an adb server is running, and which one.
class AdbServerState {
  const AdbServerState({required this.live, this.version});

  factory AdbServerState.fromJson(Map<String, Object?> json) {
    final live = json['live'];
    if (live is! bool) throw invalidProtocolMessage();
    return AdbServerState(
      live: live,
      version: json['version'] == null ? null : requiredInt(json, 'version'),
    );
  }

  final bool live;
  final int? version;

  @override
  bool operator ==(Object other) =>
      other is AdbServerState && other.live == live && other.version == version;

  @override
  int get hashCode => Object.hash(live, version);
}

/// Everything the devices block draws itself from.
class AdbFacts {
  const AdbFacts({
    required this.server,
    required this.devices,
    required this.remembered,
    this.avds = const [],
  });

  factory AdbFacts.fromJson(Map<String, Object?> json) => AdbFacts(
    server: AdbServerState.fromJson(requiredObject(json, 'server')),
    devices: List.unmodifiable(
      requiredObjectList(json, 'devices').map(AdbDevice.fromJson),
    ),
    remembered: List.unmodifiable(
      requiredObjectList(json, 'remembered').map(RememberedAdbAddress.fromJson),
    ),
    avds: switch (json['avds']) {
      final List<Object?> names => List.unmodifiable(names.whereType<String>()),
      _ => const [],
    },
  );

  /// Before anything was asked, and on a helper too old to know the route.
  static const AdbFacts unknown = AdbFacts(
    server: AdbServerState(live: false),
    devices: [],
    remembered: [],
  );

  final AdbServerState server;

  /// What the server lists, less the dead addresses of phones that answer
  /// somewhere else: it lists transports, and this block draws phones. One
  /// that changed address is listed twice — where it answers, and where it
  /// answered until the server noticed. The helper drops the second, and
  /// keeps two rows that both answer, which is the ordinary picture right
  /// after a press on «Wi-Fi».
  final List<AdbDevice> devices;

  /// Only phones missing from [devices]: the helper drops the rest, because a
  /// remembered row beside a live one would say the same thing twice. It
  /// matches on both names a phone answers to — its serial on the cable, its
  /// address on the network — and nothing here needs to match them again.
  final List<RememberedAdbAddress> remembered;

  /// The AVDs of this Mac, by name, whether running or not: the files the
  /// Android SDK keeps them in. None from a helper too old to look.
  final List<String> avds;

  /// The AVDs no emulator in [devices] runs. The block draws a row for one
  /// of them only while it is leased — see
  /// `docs/records/2026-11-05-emulator-window-design.md`.
  List<String> get stoppedAvds {
    final running = {for (final device in devices) ?device.avdName};
    return [
      for (final avd in avds)
        if (!running.contains(avd)) avd,
    ];
  }

  /// Which kind of row goes by [key] in this answer. Null for a key no row
  /// goes by — the server's, or a phone this answer no longer lists.
  DeviceRowKind? rowOf(String key) {
    if (devices.any((device) => device.serial == key)) {
      return DeviceRowKind.device;
    }
    if (remembered.any((address) => address.address == key)) {
      return DeviceRowKind.remembered;
    }
    if (stoppedAvds.any((avd) => avdRowKey(avd) == key)) {
      return DeviceRowKind.stopped;
    }
    return null;
  }

  bool get isEmpty =>
      !server.live && devices.isEmpty && remembered.isEmpty;

  @override
  bool operator ==(Object other) =>
      other is AdbFacts &&
      other.server == server &&
      listEquals(other.devices, devices) &&
      listEquals(other.remembered, remembered) &&
      listEquals(other.avds, avds);

  @override
  int get hashCode => Object.hash(
    server,
    Object.hashAll(devices),
    Object.hashAll(remembered),
    Object.hashAll(avds),
  );
}
