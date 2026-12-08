import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/adb_facts.dart';
import 'package:saqlume/core/model/device_row_kind.dart';

void main() {
  test('reads the server, the devices and the remembered addresses', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true, 'version': 41},
      'devices': [
        {
          'serial': 'RZCX61HDS1H',
          'state': 'device',
          'link': 'usb',
          'model': 'SM_A556E',
        },
      ],
      'remembered': [
        {
          'serial': 'R5CX1',
          'address': '192.168.14.9:5555',
          'remembered_at': '2026-09-21T11:05:00Z',
        },
      ],
    });

    expect(facts.server.live, isTrue);
    expect(facts.server.version, 41);
    expect(facts.devices.single.link, AdbDeviceLink.usb);
    expect(facts.devices.single.state, AdbDeviceState.device);
    expect(facts.devices.single.model, 'SM_A556E');
    expect(facts.devices.single.name, 'SM_A556E');
    expect(facts.devices.single.address, isNull);
    expect(facts.remembered.single.address, '192.168.14.9:5555');
    expect(
      facts.remembered.single.rememberedAt,
      DateTime.utc(2026, 9, 21, 11, 5),
    );
    expect(facts.remembered.single.name, 'R5CX1');
  });

  /// What the helper asked the phone for, and what the panel does without it: a
  /// device on the network is named by its address, and an address is not an
  /// identity. A helper too old to ask sends nothing, and the address is then
  /// the most that can be said about which phone this is.
  test('a phone on the network carries the serial it answered with', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {
          'serial': '192.168.15.157:5555',
          'state': 'device',
          'link': 'network',
          'model': 'SM_A556E',
          'address': '192.168.15.157:5555',
          'phone_serial': 'RZCXC0LYZ8Y',
        },
        {
          'serial': '192.168.14.184:5555',
          'state': 'device',
          'link': 'network',
          'model': 'SM_A556E',
          'address': '192.168.14.184:5555',
        },
      ],
      'remembered': <Object?>[],
    });

    expect(facts.devices.first.phoneSerial, 'RZCXC0LYZ8Y');
    expect(facts.devices.first.identity, 'RZCXC0LYZ8Y');
    expect(facts.devices.last.phoneSerial, isNull);
    expect(facts.devices.last.identity, '192.168.14.184:5555');
  });

  /// The one thing that tells a phone on «Wireless debugging» from the same
  /// phone on `adb tcpip`: both are on the network, under the same name. A
  /// helper too old to say sends nothing, and the phone reads as on Wi-Fi.
  test('a phone on wireless debugging says so', () {
    const service = 'adb-0I73C30I23101BED-xtsyJc._adb-tls-connect._tcp';
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {
          'serial': service,
          'state': 'device',
          'link': 'network',
          'address': service,
          'wireless_debugging': true,
        },
        {
          'serial': '192.168.15.52:5555',
          'state': 'device',
          'link': 'network',
          'address': '192.168.15.52:5555',
        },
      ],
      'remembered': <Object?>[],
    });

    expect(facts.devices.map((device) => device.wirelessDebugging), [
      true,
      false,
    ]);
  });

  /// Who made the phone, when it said so, on a live phone and on a remembered
  /// one alike. A helper too old to ask sends nothing.
  test('a phone carries who made it when it said so', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {
          'serial': 'RZCX61HDS1H',
          'state': 'device',
          'link': 'usb',
          'model': 'SM_A556E',
          'manufacturer': 'samsung',
        },
        {
          'serial': '192.168.14.184:5555',
          'state': 'device',
          'link': 'network',
          'address': '192.168.14.184:5555',
        },
      ],
      'remembered': [
        {
          'serial': '6xu8r8mzvgvomzhu',
          'model': '24117RN76O',
          'manufacturer': 'Xiaomi',
          'address': '192.168.16.248:5555',
          'remembered_at': '2026-10-08T14:54:53.042Z',
        },
      ],
    });

    expect(facts.devices.first.manufacturer, 'samsung');
    expect(facts.devices.last.manufacturer, isNull);
    expect(facts.remembered.single.manufacturer, 'Xiaomi');
  });

  /// The name the phone goes by and its Android, on a live phone and on a
  /// remembered one. The name is what both are called by; without it the model
  /// is, as before.
  test('a phone carries its name and its Android when it said them', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {
          'serial': '192.168.15.157:5555',
          'state': 'device',
          'link': 'network',
          'model': 'SM_A556E',
          'phone_name': 'Galaxy A55 5G',
          'android_release': '16',
          'android_sdk': 36,
        },
        {
          'serial': 'RZCX61HDS1H',
          'state': 'device',
          'link': 'usb',
          'model': 'SM_A556E',
        },
      ],
      'remembered': [
        {
          'serial': '6xu8r8mzvgvomzhu',
          'model': '24117RN76O',
          'phone_name': 'Redmi Note 14',
          'android_release': '15',
          'android_sdk': 35,
          'address': '192.168.16.248:5555',
          'remembered_at': '2026-10-08T14:54:53.042Z',
        },
      ],
    });

    final live = facts.devices.first;
    expect(live.name, 'Galaxy A55 5G');
    expect(live.androidRelease, '16');
    expect(live.androidSdk, 36);
    expect(facts.devices.last.name, 'SM_A556E');
    expect(facts.devices.last.androidSdk, isNull);
    expect(facts.remembered.single.name, 'Redmi Note 14');
    expect(facts.remembered.single.androidSdk, 35);
  });

  test('an emulator goes by its AVD, with spaces for underscores', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {
          'serial': 'emulator-5556',
          'state': 'device',
          'link': 'other',
          'model': 'sdk_gphone64_arm64',
          'phone_name': 'sdk_gphone64_arm64',
          'avd_name': 'Medium_Phone_API_36.1',
        },
      ],
      'remembered': <Object?>[],
    });

    final emulator = facts.devices.single;
    expect(emulator.avdName, 'Medium_Phone_API_36.1');
    expect(emulator.isEmulator, isTrue);
    expect(emulator.identity, 'Medium_Phone_API_36.1');
    expect(emulator.name, 'Medium Phone API 36.1');
  });

  test('an emulator that named no AVD keeps the name a phone has', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {
          'serial': 'emulator-5554',
          'state': 'device',
          'link': 'other',
          'model': 'sdk_gphone64_arm64',
        },
      ],
      'remembered': <Object?>[],
    });

    final emulator = facts.devices.single;
    expect(emulator.avdName, isNull);
    expect(emulator.isEmulator, isTrue);
    expect(emulator.identity, 'emulator-5554');
    expect(emulator.name, 'sdk_gphone64_arm64');
  });

  /// The block keeps a row for a leased AVD that is not running, and offers
  /// to show an emulator's window only where there is one — see
  /// `docs/records/2026-11-05-emulator-window-design.md`.
  test('the facts name the AVDs and which emulator has a window', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {
          'serial': 'emulator-5554',
          'state': 'device',
          'link': 'other',
          'avd_name': 'Pixel_4',
          'avd_window': true,
        },
        {
          'serial': 'emulator-5556',
          'state': 'device',
          'link': 'other',
          'avd_name': 'Medium_Phone_API_36.1',
          'avd_window': false,
        },
        {'serial': 'RZCX61HDS1H', 'state': 'device', 'link': 'usb'},
      ],
      'remembered': <Object?>[],
      'avds': ['Medium_Phone_API_36.1', 'Pixel_4', 'Small_Phone'],
    });

    expect(facts.avds, ['Medium_Phone_API_36.1', 'Pixel_4', 'Small_Phone']);
    expect(facts.devices.map((device) => device.avdWindow), [
      true,
      false,
      null,
    ]);
    expect(facts.stoppedAvds, ['Small_Phone']);
    expect(facts.rowOf(avdRowKey('Small_Phone')), DeviceRowKind.stopped);
    expect(facts.rowOf(avdRowKey('Pixel_4')), isNull);
    expect(facts.rowOf(avdRowKey('Nexus_5')), isNull);
  });

  test('a helper too old to name the AVDs names none', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': <Object?>[],
      'remembered': <Object?>[],
    });

    expect(facts.avds, isEmpty);
    expect(facts.stoppedAvds, isEmpty);
  });

  test('a phone is no emulator', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {
          'serial': 'RZCX61HDS1H',
          'state': 'device',
          'link': 'usb',
          'model': 'SM_A556E',
        },
        {
          'serial': '192.168.15.157:5555',
          'state': 'device',
          'link': 'network',
          'model': 'SM_A556E',
        },
      ],
      'remembered': <Object?>[],
    });

    expect(facts.devices.map((device) => device.isEmulator), [false, false]);
  });

  /// An API level that is not a whole number is a broken answer, as any other
  /// field of the wrong kind is.
  test('an API level that is not a number is refused', () {
    expect(
      () => AdbFacts.fromJson({
        'server': {'live': true},
        'devices': [
          {
            'serial': 'RZCX61HDS1H',
            'state': 'device',
            'link': 'usb',
            'android_sdk': '36',
          },
        ],
        'remembered': <Object?>[],
      }),
      throwsA(anything),
    );
  });

  test('a state this build does not know keeps the words the server sent', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {
          'serial': 'X',
          'state': 'other',
          'state_text': 'weird-new-state',
          'link': 'other',
        },
      ],
      'remembered': <Object?>[],
    });

    expect(facts.devices.single.state, AdbDeviceState.other);
    expect(facts.devices.single.stateText, 'weird-new-state');
  });

  test('a code from a later helper reads as unknown rather than throwing', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': true},
      'devices': [
        {'serial': 'X', 'state': 'teleporting', 'link': 'quantum'},
      ],
      'remembered': <Object?>[],
    });

    expect(facts.devices.single.state, AdbDeviceState.unknown);
    expect(facts.devices.single.link, AdbDeviceLink.unknown);
  });

  test('no server, nothing seen, nothing remembered is an empty answer', () {
    final facts = AdbFacts.fromJson({
      'server': {'live': false},
      'devices': <Object?>[],
      'remembered': <Object?>[],
    });

    expect(facts.isEmpty, isTrue);
    expect(AdbFacts.unknown.isEmpty, isTrue);
  });

  /// The same file the Swift side is held to. A state added on one side and
  /// forgotten on the other reaches the owner as a blank row.
  test('every state in the shared fixture has a case here', () {
    final fixture =
        jsonDecode(
              File('protocol/fixtures/adb-device-states.json').readAsStringSync(),
            )
            as Map<String, Object?>;

    final states = (fixture['states'] as List).cast<String>();
    expect(
      states.toSet(),
      AdbDeviceState.values
          .where((state) => state != AdbDeviceState.unknown)
          .map((state) => state.name)
          .toSet(),
    );

    final links = (fixture['links'] as List).cast<String>();
    expect(
      links.toSet(),
      AdbDeviceLink.values
          .where((link) => link != AdbDeviceLink.unknown)
          .map((link) => link.name)
          .toSet(),
    );
  });
}
