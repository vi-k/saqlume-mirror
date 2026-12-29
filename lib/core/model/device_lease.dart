import 'package:flutter/foundation.dart' show listEquals;

import '../ipc/protocol_codec.dart';

/// The name the row of a leased phone goes by while no list of the devices
/// block has the phone: an Android phone off its cable, an iPhone the helper
/// was told to forget. Prefixed apart from the other rows, because the lease
/// is the only list it comes from.
String leasedRowKey(String device) => 'leased-$device';

/// What the names of a held phone in the block of the device queues begin
/// with: its presses and its card go by them, apart from those of the phone's
/// rows in the devices block.
const deviceQueuePrefix = 'device-queue:';

/// The name [device] goes by in the block of the device queues.
String deviceQueueKey(String device) => '$deviceQueuePrefix$device';

/// Who holds a phone, or waits for it, as the helper names them.
///
/// Two kinds, sealed, so that whoever draws a holder cannot forget the owner:
/// a lease he took from the panel stands for the agents exactly as a session's
/// does, and the panel is where he sees that it is his. See
/// `docs/records/2026-11-04-device-lease-design.md`.
sealed class LeaseHolderView {
  const LeaseHolderView();

  /// The holder the wire describes, or nothing for a kind this build has no
  /// case for. Nothing rather than a guess: a lease drawn under somebody it is
  /// not would tell the owner the wrong hand is on his phone.
  ///
  /// Throws [FormatException] when a holder of a known kind cannot be read.
  static LeaseHolderView? fromJson(Map<String, Object?> json) =>
      switch (json['kind']) {
        'owner' => const OwnerHolder(),
        'session' => SessionHolder(
          vendor: requiredString(json, 'vendor'),
          name: optionalString(json, 'name'),
          cwd: optionalString(json, 'cwd'),
          rowId: optionalString(json, 'row_id'),
          live: switch (json['live']) {
            final bool live => live,
            _ => throw invalidProtocolMessage(),
          },
        ),
        _ => null,
      };
}

/// An agent session, named by what the snapshot already shows of it.
///
/// The helper finds the session's row by the session id the lease was taken
/// under, and hands over what that row shows; none of it is there for a
/// session it no longer sees, and [live] says so. Such a lease still stands
/// until it runs out, but nobody is using the phone.
final class SessionHolder extends LeaseHolderView {
  const SessionHolder({
    required this.vendor,
    this.name,
    this.cwd,
    this.rowId,
    required this.live,
  });

  /// The vendor's wire name — `claude`, `codex` — as the helper wrote it.
  final String vendor;
  final String? name;

  /// As the snapshot writes folders: `~/…` under the home folder.
  final String? cwd;

  /// The session's row in this snapshot's agents, by its id.
  final String? rowId;
  final bool live;

  @override
  bool operator ==(Object other) =>
      other is SessionHolder &&
      other.vendor == vendor &&
      other.name == name &&
      other.cwd == cwd &&
      other.rowId == rowId &&
      other.live == live;

  @override
  int get hashCode => Object.hash(vendor, name, cwd, rowId, live);
}

/// The owner himself, who took the phone from the panel.
final class OwnerHolder extends LeaseHolderView {
  const OwnerHolder();

  @override
  bool operator ==(Object other) => other is OwnerHolder;

  @override
  int get hashCode => (OwnerHolder).hashCode;
}

/// One place in the line for a phone, and how long its holder will wait.
class LeaseWaiterView {
  const LeaseWaiterView({
    required this.holder,
    required this.until,
    this.among = const [],
  });

  final LeaseHolderView holder;
  final DateTime until;

  /// The names of the devices it waits for any one of, this one among them, in
  /// the order it asked; empty for one that waits for this one alone (task
  /// 549).
  final List<String> among;

  @override
  bool operator ==(Object other) =>
      other is LeaseWaiterView &&
      other.holder == holder &&
      other.until == until &&
      listEquals(other.among, among);

  @override
  int get hashCode => Object.hash(holder, until, Object.hashAll(among));
}

/// Where a phone goes when its holder has finished: to the owner, or to the
/// next in line.
enum HandoverTarget { owner, queue }

/// The owner's hand-over of a session's lease: the holder finishes by
/// [until], then the phone goes [to] the owner or the line. See
/// `docs/records/2026-11-06-lease-handover-design.md`.
class LeaseHandoverView {
  const LeaseHandoverView({required this.to, required this.until});

  final HandoverTarget to;
  final DateTime until;

  /// The hand-over, or nothing for none and for one this build cannot read:
  /// the lease is drawn either way, only without the line about it.
  static LeaseHandoverView? tryFromJson(Object? json) {
    if (json == null) return null;
    try {
      final map = objectMap(json);
      final to = switch (map['to']) {
        'owner' => HandoverTarget.owner,
        'queue' => HandoverTarget.queue,
        _ => null,
      };
      if (to == null) return null;
      return LeaseHandoverView(to: to, until: requiredDateTime(map, 'until'));
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LeaseHandoverView && other.to == to && other.until == until;

  @override
  int get hashCode => Object.hash(to, until);
}

/// A phone lease: the phone, who holds it until when, the applications the
/// holder declared it would touch, and the line behind it in order.
class DeviceLease {
  const DeviceLease({
    required this.device,
    this.title,
    required this.platform,
    required this.holder,
    required this.until,
    this.apps = const [],
    this.waiting = const [],
    this.handover,
    this.claim = false,
    this.takenAt,
  });

  /// The phone's own identity — `ro.serialno` or the UDID — which is how the
  /// devices block names its phones too, whichever cable or address a row
  /// reaches it by.
  final String device;

  /// The name the phone went by when the helper last listed it — a
  /// simulator's «HisBible bench», an iPhone's own name, a model — and
  /// nothing before the helper has listed it, or from a helper older than
  /// 2026-11-18.
  final String? title;

  /// `android` or `ios`.
  final String platform;
  final LeaseHolderView holder;
  final DateTime until;
  final List<String> apps;

  /// The waiters this build can name, in the helper's order. One of a kind it
  /// cannot name is left out of the line rather than taking the lease with it:
  /// the phone is held all the same, and that is what the panel must not miss.
  final List<LeaseWaiterView> waiting;

  /// The owner's hand-over under way, if he started one.
  final LeaseHandoverView? handover;

  /// Whether the phone was given to the holder from the queue and it has not
  /// taken it yet (task 468). Never from a helper too old to say.
  final bool claim;

  /// When the lease was taken, as the helper wrote it: it tells this lease
  /// from the holder's next one, and an extension keeps it. Null from a
  /// helper older than task 606.
  final String? takenAt;

  /// Throws [FormatException] for a lease that cannot be read, its holder's
  /// kind included — see [tryFromJson] for the snapshot's way of taking that.
  factory DeviceLease.fromJson(Map<String, Object?> json) => DeviceLease(
    device: requiredString(json, 'device'),
    title: optionalString(json, 'title'),
    platform: requiredString(json, 'platform'),
    holder:
        LeaseHolderView.fromJson(requiredObject(json, 'holder')) ??
        (throw invalidProtocolMessage()),
    until: requiredDateTime(json, 'until'),
    apps: List.unmodifiable([
      for (final app in _list(json, 'apps'))
        app is String ? app : throw invalidProtocolMessage(),
    ]),
    waiting: _waiting(json),
    handover: LeaseHandoverView.tryFromJson(json['handover']),
    claim: json['claim'] == true,
    takenAt: optionalString(json, 'taken_at'),
  );

  /// The lease, or nothing when it cannot be read.
  ///
  /// A lease is one phone's: one this build cannot read is not drawn, and
  /// the snapshot it came in — the sessions, the machine, the other phones —
  /// is read all the same. The phone then shows as free, which is what it
  /// showed before leases existed.
  static DeviceLease? tryFromJson(Object? json) {
    try {
      return DeviceLease.fromJson(objectMap(json));
    } on FormatException {
      return null;
    }
  }

  /// One place in the line, or nothing for one this build cannot read: of a
  /// kind it cannot name, or of a known kind and broken. Either way the waiter
  /// goes and the lease stays — the phone is held whatever its line says.
  static LeaseWaiterView? _waiter(Object? entry) {
    try {
      final json = objectMap(entry);
      return switch (LeaseHolderView.fromJson(requiredObject(json, 'holder'))) {
        final holder? => LeaseWaiterView(
          holder: holder,
          until: requiredDateTime(json, 'until'),
          among: switch (json['among']) {
            final List<Object?> names => List.unmodifiable(
              names.whereType<String>(),
            ),
            _ => const [],
          },
        ),
        null => null,
      };
    } on FormatException {
      return null;
    }
  }

  static List<Object?> _list(Map<String, Object?> json, String key) =>
      switch (json[key]) {
        final List<Object?> list => list,
        _ => throw invalidProtocolMessage(),
      };

  static List<LeaseWaiterView> _waiting(Map<String, Object?> json) =>
      List.unmodifiable([
        for (final entry in _list(json, 'waiting')) ?_waiter(entry),
      ]);

  @override
  bool operator ==(Object other) =>
      other is DeviceLease &&
      other.device == device &&
      other.title == title &&
      other.platform == platform &&
      other.holder == holder &&
      other.until == until &&
      listEquals(other.apps, apps) &&
      listEquals(other.waiting, waiting) &&
      other.handover == handover &&
      other.claim == claim &&
      other.takenAt == takenAt;

  @override
  int get hashCode => Object.hash(
    device,
    title,
    platform,
    holder,
    until,
    Object.hashAll(apps),
    Object.hashAll(waiting),
    handover,
    claim,
    takenAt,
  );
}

/// The line for a phone, an emulator or a simulator nobody holds because it is
/// not there: shut down, or not connected. Only a session that waits for any
/// one of several stands in such a line (task 549).
class DeviceQueue {
  const DeviceQueue({
    required this.device,
    this.title,
    required this.platform,
    required this.off,
    required this.waiting,
  });

  /// As [DeviceLease.device], [DeviceLease.title] and [DeviceLease.platform].
  final String device;
  final String? title;
  final String platform;

  /// Whether it is a simulator or an emulator of this machine that does not
  /// run; else it is a phone that is not connected.
  final bool off;

  /// As [DeviceLease.waiting].
  final List<LeaseWaiterView> waiting;

  /// The line, or nothing when it cannot be read, as [DeviceLease.tryFromJson].
  static DeviceQueue? tryFromJson(Object? json) {
    try {
      final map = objectMap(json);
      return DeviceQueue(
        device: requiredString(map, 'device'),
        title: optionalString(map, 'title'),
        platform: requiredString(map, 'platform'),
        off: map['off'] == true,
        waiting: DeviceLease._waiting(map),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceQueue &&
      other.device == device &&
      other.title == title &&
      other.platform == platform &&
      other.off == off &&
      listEquals(other.waiting, waiting);

  @override
  int get hashCode =>
      Object.hash(device, title, platform, off, Object.hashAll(waiting));
}

/// One thing done to a phone that no lease covered, as the helper's journal
/// keeps it: an install the guard let through because nobody held the phone.
///
/// The panel shows the newest few of a phone on its card, under «Без аренды»,
/// so that the owner can see who touched a phone nobody had taken. See
/// `docs/records/2026-11-05-lease-journal-design.md`, «Панель».
class DeviceLeaseJournalEntry {
  const DeviceLeaseJournalEntry({
    required this.device,
    required this.platform,
    required this.at,
    required this.what,
    this.app,
    required this.holder,
  });

  /// The phone's own identity, the key a [DeviceLease] goes by.
  final String device;

  /// `android` or `ios`.
  final String platform;
  final DateTime at;

  /// The command's phrase as the helper wrote it, such as `adb install`.
  final String what;

  /// The application the command touched, when the helper could tell.
  final String? app;

  /// Whose command it was.
  final LeaseHolderView holder;

  /// Throws [FormatException] for an entry that cannot be read, its holder's
  /// kind included — see [tryFromJson] for the snapshot's way of taking that.
  factory DeviceLeaseJournalEntry.fromJson(Map<String, Object?> json) =>
      DeviceLeaseJournalEntry(
        device: requiredString(json, 'device'),
        platform: requiredString(json, 'platform'),
        at: requiredDateTime(json, 'at'),
        what: requiredString(json, 'what'),
        app: optionalString(json, 'app'),
        holder:
            LeaseHolderView.fromJson(requiredObject(json, 'holder')) ??
            (throw invalidProtocolMessage()),
      );

  /// The entry, or nothing when it cannot be read: one line of the journal
  /// is not worth the snapshot it came in.
  static DeviceLeaseJournalEntry? tryFromJson(Object? json) {
    try {
      return DeviceLeaseJournalEntry.fromJson(objectMap(json));
    } on FormatException {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is DeviceLeaseJournalEntry &&
      other.device == device &&
      other.platform == platform &&
      other.at == at &&
      other.what == what &&
      other.app == app &&
      other.holder == holder;

  @override
  int get hashCode => Object.hash(device, platform, at, what, app, holder);
}
