import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/device_row_kind.dart';
import 'package:saqlume/core/model/ios_facts.dart';

/// What the panel reads of an iOS device, and what it does without.
void main() {
  test('reads what the phone said about itself', () {
    final facts = IosFacts.fromJson({
      'devices': [
        {
          'udid': '00008110-001600DE0E0B801E',
          'link': 'usb',
          'name': 'iPhone (nashol)',
          'model': 'iPhone 13 mini',
          'system_version': '26.6.2',
        },
      ],
    });

    final phone = facts.devices.single;
    expect(phone.udid, '00008110-001600DE0E0B801E');
    expect(phone.link, IosDeviceLink.usb);
    expect(phone.name, 'iPhone (nashol)');
    expect(phone.title, 'iPhone (nashol)');
    expect(phone.model, 'iPhone 13 mini');
    expect(phone.systemVersion, '26.6.2');
    expect(facts.isEmpty, isFalse);
  });

  /// A phone that would not say — locked, or attached to a Mac it has not been
  /// told to trust — is still a device, and the UDID is still its identity.
  test('a device that said nothing keeps its UDID for a name', () {
    final facts = IosFacts.fromJson({
      'devices': [
        {'udid': '00008110-001600DE0E0B801E', 'link': 'network'},
      ],
    });

    final phone = facts.devices.single;
    expect(phone.name, isNull);
    expect(phone.model, isNull);
    expect(phone.systemVersion, isNull);
    expect(phone.title, '00008110-001600DE0E0B801E');
    expect(phone.link, IosDeviceLink.network);
  });

  /// A word from a helper newer than this build. The panel draws no mark for it
  /// rather than inventing one — the same bargain adb's states made.
  test('a link this build has no word for reads as unknown', () {
    final facts = IosFacts.fromJson({
      'devices': [
        {'udid': 'A', 'link': 'thunderbolt'},
      ],
    });

    expect(facts.devices.single.link, IosDeviceLink.unknown);
  });

  /// The helper collapses a phone listed on the cable and on Wi-Fi sync at
  /// once, and this stands behind it: rows are keyed by the UDID, and two of
  /// them under one key blank the block rather than doubling a row.
  test('one device per UDID, whatever came down the wire', () {
    final facts = IosFacts.fromJson({
      'devices': [
        {'udid': 'A', 'link': 'usb', 'name': 'iPhone (nashol)'},
        {'udid': 'A', 'link': 'network'},
        {'udid': 'B', 'link': 'network'},
      ],
    });

    expect(facts.devices.map((device) => device.udid), ['A', 'B']);
    expect(facts.devices.first.link, IosDeviceLink.usb);
    expect(facts.devices.first.name, 'iPhone (nashol)');
  });

  /// What the helper remembers of a phone that is not attached, by the
  /// owner's word of 2026-09-25 — the row stays when the phone goes.
  test('reads a phone that is remembered but not attached', () {
    final facts = IosFacts.fromJson({
      'devices': <Object?>[],
      'remembered': [
        {
          'udid': '00008110-001600DE0E0B801E',
          'name': 'iPhone (nashol)',
          'model': 'iPhone 13 mini',
          'system_version': '26.6.2',
        },
      ],
    });

    final phone = facts.remembered.single;
    expect(phone.udid, '00008110-001600DE0E0B801E');
    expect(phone.title, 'iPhone (nashol)');
    expect(phone.model, 'iPhone 13 mini');
    expect(phone.systemVersion, '26.6.2');
    expect(facts.isEmpty, isFalse);
  });

  /// A helper from before 2026-09-25 knew only what is attached, and the
  /// panel reads it as it always did.
  test('an answer without remembered phones is read all the same', () {
    final facts = IosFacts.fromJson({
      'devices': [
        {'udid': 'A', 'link': 'usb'},
      ],
    });

    expect(facts.devices.map((device) => device.udid), ['A']);
    expect(facts.remembered, isEmpty);
  });

  /// The block keys an iPhone's row by its UDID attached or not, so one in
  /// both lists would be two rows under one key — a blank block. Attached wins:
  /// that is where the phone is.
  test('a phone attached and remembered at once is only attached', () {
    final facts = IosFacts.fromJson({
      'devices': [
        {'udid': 'A', 'link': 'network'},
      ],
      'remembered': [
        {'udid': 'A', 'name': 'iPhone (nashol)'},
        {'udid': 'B', 'name': 'iPad'},
        {'udid': 'B'},
      ],
    });

    expect(facts.devices.map((device) => device.udid), ['A']);
    expect(facts.remembered.map((device) => device.udid), ['B']);
    expect(facts.remembered.single.name, 'iPad');
  });

  test('nothing attached is an empty list rather than a silence', () {
    final facts = IosFacts.fromJson({'devices': <Object?>[]});

    expect(facts.devices, isEmpty);
    expect(facts.isEmpty, isTrue);
    expect(IosFacts.unknown.isEmpty, isTrue);
  });

  group('what Xcode says', () {
    /// In Flutter's order: unpaired first, then Developer Mode, then reach.
    test('reads as flutter run would act on it', () {
      XcodeReadiness of(Map<String, Object?> xcode) =>
          IosDevice.fromJson({'udid': 'A', 'link': 'network', 'xcode': xcode})
              .xcode!
              .readiness;

      expect(
        of({'developer_mode': 'enabled', 'paired': true, 'reach': 'network'}),
        XcodeReadiness.ready,
      );
      expect(
        of({'developer_mode': 'disabled', 'paired': false, 'reach': 'network'}),
        XcodeReadiness.unpaired,
      );
      expect(
        of({'developer_mode': 'disabled', 'paired': true}),
        XcodeReadiness.developerMode,
      );
      expect(
        of({'developer_mode': 'enabled', 'paired': true}),
        XcodeReadiness.unreachable,
      );
    });

    /// 2026-10-07: CoreDevice reached the phone and `xcdevice` did not list
    /// it, so `flutter devices` showed no wireless device. Only a said «no»
    /// counts — a helper that has not heard says nothing — and it comes
    /// last: a phone Flutter refuses for a nearer reason says that one.
    test('a ready phone flutter devices does not list is not ready', () {
      XcodeReadiness of(Map<String, Object?> more) => XcodeView.fromJson({
        'developer_mode': 'enabled',
        'paired': true,
        'reach': 'network',
        ...more,
      }).readiness;

      expect(of({'listed': false}), XcodeReadiness.unlisted);
      expect(of({'listed': true}), XcodeReadiness.ready);
      expect(of({}), XcodeReadiness.ready);
      expect(of({'listed': 'no'}), XcodeReadiness.ready);
      expect(of({'listed': false, 'paired': false}), XcodeReadiness.unpaired);
      expect(
        of({'listed': false, 'developer_mode': 'disabled'}),
        XcodeReadiness.developerMode,
      );
    });

    /// The refusal of 2026-09-26: Flutter takes anything but `enabled` as
    /// off, a word it does not know included.
    test('an unknown developer mode is not enabled', () {
      final xcode = XcodeView.fromJson({
        'developer_mode': 'unknown',
        'paired': true,
        'reach': 'usb',
      });

      expect(xcode.readiness, XcodeReadiness.developerMode);
      expect(xcode.reach, IosDeviceLink.usb);
    });

    /// Only where there is something to do and a way to do it: never on an
    /// unpaired phone, which the same command could ask to trust this Mac.
    test('prepare is offered only for developer mode on a reachable phone', () {
      bool can(Map<String, Object?> xcode) =>
          XcodeView.fromJson(xcode).canPrepare;

      expect(
        can({'developer_mode': 'unknown', 'paired': true, 'reach': 'network'}),
        isTrue,
      );
      expect(can({'developer_mode': 'unknown', 'paired': true}), isFalse);
      expect(
        can({'developer_mode': 'unknown', 'paired': false, 'reach': 'network'}),
        isFalse,
      );
      expect(
        can({'developer_mode': 'enabled', 'paired': true, 'reach': 'network'}),
        isFalse,
      );
    });

    /// By the owner's word of 2026-10-05: the phone Flutter refuses as unpaired
    /// is paired from its row — where Xcode reaches it, which is the only place
    /// the pairing has a way to go.
    test('pair is offered only for an unpaired phone Xcode reaches', () {
      bool can(Map<String, Object?> xcode) => XcodeView.fromJson(xcode).canPair;

      expect(
        can({'developer_mode': 'unknown', 'paired': false, 'reach': 'usb'}),
        isTrue,
      );
      expect(can({'developer_mode': 'unknown', 'paired': false}), isFalse);
      expect(
        can({'developer_mode': 'unknown', 'paired': true, 'reach': 'usb'}),
        isFalse,
      );
      expect(
        can({'developer_mode': 'enabled', 'paired': true, 'reach': 'usb'}),
        isFalse,
      );
    });

    test('a row without Xcode carries nothing of it', () {
      final facts = IosFacts.fromJson({
        'devices': [
          {'udid': 'A', 'link': 'usb'},
        ],
        'remembered': [
          {
            'udid': 'B',
            'xcode': {'developer_mode': 'enabled', 'paired': false},
          },
        ],
      });

      expect(facts.devices.single.xcode, isNull);
      expect(facts.remembered.single.xcode?.readiness, XcodeReadiness.unpaired);
    });
  });

  /// The simulators travel beside the phones since 2026-11-06, booted or
  /// not: the block draws a stopped one when it is leased or pinned.
  group('simulators', () {
    final facts = IosFacts.fromJson({
      'devices': const <Object?>[],
      'simulators': [
        {
          'udid': 'FA115A0C',
          'name': 'HisBible bench',
          'system_version': '26.5',
          'booted': true,
        },
        {
          'udid': 'SEVENTEEN',
          'name': 'iPhone 17',
          'system_version': '26.5',
          'booted': false,
        },
        // Twice: the block keys its rows by the UDID.
        {
          'udid': 'SEVENTEEN',
          'name': 'iPhone 17 again',
          'system_version': '26.5',
          'booted': true,
        },
      ],
    });

    test('reads what each simulator said', () {
      expect(facts.simulators, hasLength(2));
      final bench = facts.simulators.first;
      expect(bench.udid, 'FA115A0C');
      expect(bench.name, 'HisBible bench');
      expect(bench.systemVersion, '26.5');
      expect(bench.booted, isTrue);
      expect(facts.simulators.last.name, 'iPhone 17');
      expect(facts.simulators.last.booted, isFalse);
      expect(facts.isEmpty, isFalse);
    });

    test('a booted one is a device row, a stopped one a stopped row', () {
      expect(facts.rowOf(simulatorRowKey('FA115A0C')), DeviceRowKind.device);
      expect(facts.rowOf(simulatorRowKey('SEVENTEEN')), DeviceRowKind.stopped);
      expect(facts.rowOf(simulatorRowKey('NONE')), isNull);
      expect(simulatorRowKey('FA115A0C'), isNot(iosRowKey('FA115A0C')));
    });

    test('a helper older than the simulators sends none', () {
      final old = IosFacts.fromJson({'devices': const <Object?>[]});
      expect(old.simulators, isEmpty);
      expect(old.isEmpty, isTrue);
    });
  });
}
