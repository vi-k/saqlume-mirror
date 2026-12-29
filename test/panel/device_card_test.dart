import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/adb_facts.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/core/model/ios_facts.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/hover_card.dart';

/// What the card of a phone says, which is what its row cannot.
///
/// The row is a name, how the phone is reached and a button: at 197 points of
/// room an address in it wrapped onto a second line, and with an age under it
/// one phone took three. So the address and the serial are here — the same
/// bargain the rows of processes and sessions made first.
void main() {
  final now = DateTime.utc(2026, 9, 22, 12);

  Future<void> pump(WidgetTester tester, Widget card) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: localizationDelegates,
      home: Scaffold(body: SizedBox(width: 261, child: card)),
    ),
  );

  /// The owner's word of 2026-11-06: «список последних действий с телефоном
  /// - сделай шрифт меньше». Its lines stand a step under the card's own
  /// small print, at the size of their heading.
  testWidgets('the journal of a phone is in smaller print', (tester) async {
    await pump(
      tester,
      LeaseJournal([
        DeviceLeaseJournalEntry(
          device: 'Pixel_4',
          platform: 'android',
          at: now,
          what: 'adb install',
          holder: const OwnerHolder(),
        ),
      ]),
    );
    final theme = Theme.of(tester.element(find.byType(LeaseJournal)));
    final line = tester.widget<Text>(
      find.descendant(
        of: find.byType(LeaseJournal),
        matching: find.byWidgetPredicate(
          (widget) => widget is Text && widget.textSpan != null,
        ),
      ),
    );

    expect(
      line.style!.fontSize,
      lessThan(theme.textTheme.bodySmall!.fontSize!),
    );
    expect(line.style!.fontSize, cardPathStyle(theme)!.fontSize);
  });

  testWidgets('a phone on the network carries the address', (tester) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: '192.168.14.184:5555',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.network,
          model: 'SM_A556E',
          address: '192.168.14.184:5555',
        ),
      ),
    );

    expect(find.text('SM_A556E'), findsOneWidget);
    expect(find.text('192.168.14.184:5555'), findsOneWidget);
    expect(find.text('on Wi-Fi · ready'), findsOneWidget);
  });

  /// The owner's word of 2026-10-15: the card names Android's «Wireless
  /// debugging» rather than Wi-Fi, because the same phone moved onto Wi-Fi can
  /// stand beside it under the same name.
  testWidgets('a phone on wireless debugging says so', (tester) async {
    const service = 'adb-0I73C30I23101BED-xtsyJc._adb-tls-connect._tcp';
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: service,
          state: AdbDeviceState.device,
          link: AdbDeviceLink.network,
          model: 'RMX3760',
          address: service,
          wirelessDebugging: true,
        ),
      ),
    );

    expect(find.text('on Wireless debugging · ready'), findsOneWidget);
    expect(find.text('on Wi-Fi · ready'), findsNothing);
  });

  /// An emulator is named by its AVD, without the maker the build answers
  /// with («Google»), and says it is an emulator where a phone says its link.
  testWidgets('an emulator says it is one and which AVD it runs', (
    tester,
  ) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: 'emulator-5554',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.other,
          model: 'sdk_gphone64_arm64',
          manufacturer: 'Google',
          phoneName: 'sdk_gphone64_arm64',
          androidRelease: '16',
          androidSdk: 36,
          avdName: 'Medium_Phone_API_36.1',
        ),
      ),
    );

    expect(find.text('Medium Phone API 36.1'), findsOneWidget);
    expect(find.textContaining('Google'), findsNothing);
    expect(find.text('Medium_Phone_API_36.1 · emulator-5554'), findsOneWidget);
    expect(find.text('emulator · ready'), findsOneWidget);
  });

  /// A leased AVD no emulator runs keeps its row, and its card says it is
  /// stopped — see `docs/records/2026-11-05-emulator-window-design.md`.
  testWidgets('a stopped emulator says so and which AVD it is', (tester) async {
    await pump(
      tester,
      const DeviceHoverCard.stopped(stoppedAvd: 'Medium_Phone_API_36.1'),
    );

    expect(find.text('Medium Phone API 36.1'), findsOneWidget);
    expect(find.text('Medium_Phone_API_36.1'), findsOneWidget);
    expect(find.text('emulator · stopped'), findsOneWidget);
  });

  /// A phone on the cable has no address yet — that is the whole reason the row
  /// has a button — so what names it here is its serial.
  testWidgets('a phone on the cable carries its serial', (tester) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: 'RZCX61HDS1H',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.usb,
          model: 'SM_A556E',
        ),
      ),
    );

    expect(find.text('SM_A556E'), findsOneWidget);
    expect(find.text('RZCX61HDS1H'), findsOneWidget);
    expect(find.text('on the cable · ready'), findsOneWidget);
  });

  /// Without a model the name is already the serial, and a card saying it twice
  /// says nothing the second time.
  testWidgets('a phone with no model says its serial once', (tester) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: 'RZCX61HDS1H',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.usb,
        ),
      ),
    );

    expect(find.text('RZCX61HDS1H'), findsOneWidget);
  });

  testWidgets('a phone that has not been allowed says so', (tester) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: 'RZCX61HDS1H',
          state: AdbDeviceState.unauthorized,
          link: AdbDeviceLink.usb,
          model: 'SM_A556E',
        ),
      ),
    );

    expect(find.text('on the cable · not authorised'), findsOneWidget);
  });

  testWidgets('a state this build cannot name keeps the server word', (
    tester,
  ) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: 'RZCX61HDS1H',
          state: AdbDeviceState.other,
          stateText: 'weird-new-state',
          link: AdbDeviceLink.usb,
          model: 'SM_A556E',
        ),
      ),
    );

    expect(find.text('on the cable · weird-new-state'), findsOneWidget);
  });

  /// What the panel knows about a phone it cannot see is where it last answered
  /// and when. An address is a promise that ages — yesterday's may belong to
  /// another phone today — so the age is said rather than implied.
  ///
  /// Both names of the phone, because they answer «which of them is this» over
  /// different lengths of time: the serial is the phone, the address is where
  /// it answered last. The block's row shows the end of the serial when two
  /// phones of one model meet — this is where the whole of it is.
  testWidgets('a remembered address carries its age', (tester) async {
    await pump(
      tester,
      DeviceHoverCard.remembered(
        remembered: RememberedAdbAddress(
          serial: 'RZCX61HDS1H',
          model: 'SM_A556E',
          address: '192.168.14.184:5555',
          rememberedAt: now.subtract(const Duration(hours: 2)),
        ),
        now: now,
      ),
    );

    expect(find.text('SM_A556E'), findsOneWidget);
    expect(find.text('RZCX61HDS1H · 192.168.14.184:5555'), findsOneWidget);
    expect(find.text('was on Wi-Fi · 2 hours ago'), findsOneWidget);
  });

  /// The answer to the owner's question of 2026-09-22 — two `SM_A556E` in the
  /// block, one of them live. The row shows the end of the serial; the card
  /// shows all of it beside the address, which is the pair that says both which
  /// phone this is and where it is now.
  testWidgets('a phone that answered for its serial carries it', (
    tester,
  ) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: '192.168.15.157:5555',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.network,
          model: 'SM_A556E',
          address: '192.168.15.157:5555',
          phoneSerial: 'RZCXC0LYZ8Y',
        ),
      ),
    );

    expect(find.text('SM_A556E'), findsOneWidget);
    expect(find.text('RZCXC0LYZ8Y · 192.168.15.157:5555'), findsOneWidget);
  });

  /// On the cable the two are one string, and a card saying it twice says
  /// nothing the second time.
  testWidgets('a phone on the cable says its serial once', (tester) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: 'RZCX61HDS1H',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.usb,
          model: 'SM_A556E',
          phoneSerial: 'RZCX61HDS1H',
        ),
      ),
    );

    expect(find.text('RZCX61HDS1H'), findsOneWidget);
  });

  /// The owner's word of 2026-10-14: «в устройствах у Андроидов хорошо бы
  /// в карточке писать вендора». A model alone can say nothing to a person —
  /// «24117RN76O» stood in his block as a phone's whole name. The maker goes
  /// before it, as a phone is named aloud, with its first letter raised:
  /// Samsung answers «samsung», and the heading is a name.
  testWidgets('a phone carries who made it before its model', (tester) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: 'RZCX61HDS1H',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.usb,
          model: 'SM_A556E',
          phoneSerial: 'RZCX61HDS1H',
          manufacturer: 'samsung',
        ),
      ),
    );

    expect(find.text('Samsung SM_A556E'), findsOneWidget);
    expect(find.text('RZCX61HDS1H'), findsOneWidget);
  });

  /// And after the phone has gone: the maker was written down beside the
  /// address at the press, so the card of a remembered phone keeps it.
  testWidgets('a remembered phone carries who made it', (tester) async {
    await pump(
      tester,
      DeviceHoverCard.remembered(
        remembered: RememberedAdbAddress(
          serial: '6xu8r8mzvgvomzhu',
          model: '24117RN76O',
          manufacturer: 'Xiaomi',
          address: '192.168.16.248:5555',
          rememberedAt: now.subtract(const Duration(hours: 2)),
        ),
        now: now,
      ),
    );

    expect(find.text('Xiaomi 24117RN76O'), findsOneWidget);
    expect(find.text('6xu8r8mzvgvomzhu · 192.168.16.248:5555'), findsOneWidget);
  });

  /// Some models already begin with the maker, and the heading would then say
  /// it twice.
  testWidgets('a model that begins with its maker says it once', (
    tester,
  ) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: 'HA1KXYZ',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.usb,
          model: 'Lenovo_TB_X606F',
          manufacturer: 'LENOVO',
        ),
      ),
    );

    expect(find.text('Lenovo_TB_X606F'), findsOneWidget);
  });

  /// The owner's words of 2026-10-14: «берём имя и версию / имя показывать
  /// и в ряду и в карточке / вендора только в карточку». The heading is the
  /// maker and the name the phone goes by; the model the server prints moves
  /// down to the line that says what the phone is, beside its Android. The
  /// answers are the ones his Samsung gave that day.
  testWidgets('a phone that said its name carries it, its model and its '
      'Android', (tester) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: '192.168.15.157:5555',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.network,
          model: 'SM_A556E',
          address: '192.168.15.157:5555',
          phoneSerial: 'RZCXC0LYZ8Y',
          manufacturer: 'samsung',
          phoneName: 'Galaxy A55 5G',
          androidRelease: '16',
          androidSdk: 36,
        ),
      ),
    );

    expect(find.text('Samsung Galaxy A55 5G'), findsOneWidget);
    expect(find.text('RZCXC0LYZ8Y · 192.168.15.157:5555'), findsOneWidget);
    expect(find.text('on Wi-Fi · ready'), findsOneWidget);
    expect(find.text('SM_A556E · Android 16 · API 36'), findsOneWidget);
  });

  /// After the phone has gone the press that remembered it kept all of it.
  testWidgets('a remembered phone keeps its name and its Android', (
    tester,
  ) async {
    await pump(
      tester,
      DeviceHoverCard.remembered(
        remembered: RememberedAdbAddress(
          serial: 'RZCXC0LYZ8Y',
          model: 'SM_A556E',
          manufacturer: 'samsung',
          phoneName: 'Galaxy A55 5G',
          androidRelease: '16',
          androidSdk: 36,
          address: '192.168.15.157:5555',
          rememberedAt: now.subtract(const Duration(hours: 2)),
        ),
        now: now,
      ),
    );

    expect(find.text('Samsung Galaxy A55 5G'), findsOneWidget);
    expect(find.text('SM_A556E · Android 16 · API 36'), findsOneWidget);
  });

  /// A phone that gave no name is headed by its model, and the line below
  /// does not say the model a second time — only its Android, when it said
  /// that much.
  testWidgets('a phone without a name of its own says its model once', (
    tester,
  ) async {
    await pump(
      tester,
      const DeviceHoverCard(
        device: AdbDevice(
          serial: 'RZCX61HDS1H',
          state: AdbDeviceState.device,
          link: AdbDeviceLink.usb,
          model: 'SM_A556E',
          manufacturer: 'samsung',
          androidRelease: '16',
        ),
      ),
    );

    expect(find.text('Samsung SM_A556E'), findsOneWidget);
    expect(find.text('Android 16'), findsOneWidget);
    expect(find.textContaining('SM_A556E ·'), findsNothing);
  });

  /// The iOS card, which answers the same question with the phone's own words.
  ///
  /// Everything here was said by the phone: the name its owner gave it, the
  /// marketing name of the model, and the version. No table of model codes is
  /// shipped anywhere — `iPhone14,4` would be what it says only if it were too
  /// old to know better.
  testWidgets('an iPhone carries its UDID, its model and its iOS', (
    tester,
  ) async {
    await pump(
      tester,
      const IosDeviceHoverCard(
        device: IosDevice(
          udid: '00008110-001600DE0E0B801E',
          link: IosDeviceLink.usb,
          name: 'iPhone (nashol)',
          model: 'iPhone 13 mini',
          systemVersion: '26.6.2',
        ),
      ),
    );

    expect(find.text('iPhone (nashol)'), findsOneWidget);
    expect(find.text('00008110-001600DE0E0B801E'), findsOneWidget);
    expect(
      find.text('on the cable · iPhone 13 mini · iOS 26.6.2'),
      findsOneWidget,
    );
  });

  /// A phone that would not say what it is called is already going by its UDID
  /// in the row above, and the card does not print it a second time.
  testWidgets('a silent iPhone says its UDID once', (tester) async {
    await pump(
      tester,
      const IosDeviceHoverCard(
        device: IosDevice(
          udid: '00008110-001600DE0E0B801E',
          link: IosDeviceLink.usb,
        ),
      ),
    );

    expect(find.text('00008110-001600DE0E0B801E'), findsOneWidget);
    expect(find.text('on the cable'), findsOneWidget);
  });

  /// A simulator says what an iPhone says — its name, its UDID, its iOS —
  /// and, where the phone says how it is attached, that it is a simulator
  /// and whether it runs.
  testWidgets('a simulator carries its UDID, its state and its iOS', (
    tester,
  ) async {
    await pump(
      tester,
      const IosDeviceHoverCard.simulator(
        simulator: IosSimulator(
          udid: 'FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA',
          name: 'HisBible bench',
          systemVersion: '26.5',
          booted: true,
        ),
      ),
    );

    expect(find.text('HisBible bench'), findsOneWidget);
    expect(find.text('FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA'), findsOneWidget);
    expect(find.text('simulator · ready · iOS 26.5'), findsOneWidget);
  });

  testWidgets('a stopped simulator says it is stopped', (tester) async {
    await pump(
      tester,
      const IosDeviceHoverCard.simulator(
        simulator: IosSimulator(
          udid: 'SEVENTEEN',
          name: 'iPhone 17',
          systemVersion: '26.5',
          booted: false,
        ),
      ),
    );

    expect(find.text('simulator · stopped · iOS 26.5'), findsOneWidget);
  });

  /// A remembered iPhone that is not attached: its words from the cable, and
  /// in place of the link, that it is not attached. No time — the helper looks
  /// only while the panel is open, by the owner's word of 2026-09-25.
  testWidgets('a remembered iPhone says it is not attached', (tester) async {
    await pump(
      tester,
      const IosDeviceHoverCard.remembered(
        remembered: RememberedIosDevice(
          udid: '00008110-001600DE0E0B801E',
          name: 'iPhone (nashol)',
          model: 'iPhone 13 mini',
          systemVersion: '26.6.2',
        ),
      ),
    );

    expect(find.text('iPhone (nashol)'), findsOneWidget);
    expect(find.text('00008110-001600DE0E0B801E'), findsOneWidget);
    expect(
      find.text('not attached · iPhone 13 mini · iOS 26.6.2'),
      findsOneWidget,
    );
  });

  /// What Xcode says, under how the phone is attached — by the owner's word of
  /// 2026-09-26, what the row is for.
  group('what Xcode says', () {
    Future<void> card(WidgetTester tester, XcodeView? xcode) => pump(
      tester,
      IosDeviceHoverCard(
        device: IosDevice(
          udid: '00008110-001600DE0E0B801E',
          link: IosDeviceLink.network,
          name: 'iPhone (nashol)',
          xcode: xcode,
        ),
      ),
    );

    testWidgets('a ready phone is said to be ready', (tester) async {
      await card(
        tester,
        const XcodeView(
          developerModeEnabled: true,
          paired: true,
          reach: IosDeviceLink.network,
        ),
      );

      expect(find.text('Xcode: ready for debugging'), findsOneWidget);
    });

    testWidgets('a phone flutter devices does not list says so', (
      tester,
    ) async {
      await card(
        tester,
        const XcodeView(
          developerModeEnabled: true,
          paired: true,
          reach: IosDeviceLink.network,
          listed: false,
        ),
      );

      expect(
        find.text(
          'Xcode: not in its device list right now — Flutter will not see it',
        ),
        findsOneWidget,
      );
    });

    testWidgets('each refusal is said in its own words', (tester) async {
      await card(
        tester,
        const XcodeView(
          developerModeEnabled: false,
          paired: true,
          reach: IosDeviceLink.network,
        ),
      );
      expect(
        find.text(
          'Xcode: Developer Mode not confirmed — Flutter will refuse it',
        ),
        findsOneWidget,
      );

      await card(
        tester,
        const XcodeView(developerModeEnabled: true, paired: false),
      );
      expect(
        find.text('Xcode: not paired — Flutter will refuse it'),
        findsOneWidget,
      );

      await card(
        tester,
        const XcodeView(developerModeEnabled: true, paired: true),
      );
      expect(find.text('Xcode does not see it right now'), findsOneWidget);
    });

    testWidgets('a remembered phone says what Xcode knows of it', (
      tester,
    ) async {
      await pump(
        tester,
        const IosDeviceHoverCard.remembered(
          remembered: RememberedIosDevice(
            udid: '00008110-001600DE0E0B801E',
            xcode: XcodeView(developerModeEnabled: true, paired: true),
          ),
        ),
      );

      expect(find.text('Xcode does not see it right now'), findsOneWidget);
    });

    testWidgets('no Xcode, and no line about it', (tester) async {
      await card(tester, null);

      expect(find.textContaining('Xcode'), findsNothing);
    });
  });

  /// Who holds the phone, as the card says it under what the phone is. See
  /// `docs/records/2026-11-04-device-lease-design.md`, «Панель».
  group('leases', () {
    /// 23:10 today on the clock of whoever runs the case, as the card prints
    /// it: a lease that ends on another day is printed with the day.
    final today = DateTime.now();
    final at2310 = DateTime(today.year, today.month, today.day, 23, 10).toUtc();

    const phone = AdbDevice(
      serial: 'R5CX61HDS1H',
      state: AdbDeviceState.device,
      link: AdbDeviceLink.usb,
      model: 'SM_A556E',
    );

    DeviceLease lease(
      LeaseHolderView holder, {
      List<String> apps = const [],
      List<LeaseWaiterView> waiting = const [],
    }) => DeviceLease(
      device: 'R5CX61HDS1H',
      platform: 'android',
      holder: holder,
      until: at2310,
      apps: apps,
      waiting: waiting,
    );

    testWidgets('the card names the conversation and the waiters', (
      tester,
    ) async {
      await pump(
        tester,
        DeviceHoverCard(
          device: phone,
          lease: lease(
            const SessionHolder(
              vendor: 'codex',
              name: 'TT-2356 team_logger',
              cwd: '~/development/my/saqlume',
              rowId: 'codex-42-1755648000',
              live: true,
            ),
            apps: const ['com.example.app', 'com.example.other'],
            waiting: [
              LeaseWaiterView(
                holder: const SessionHolder(
                  vendor: 'claude',
                  name: 'observer',
                  live: true,
                ),
                until: at2310,
              ),
              // No name: its vendor and its folder's own name.
              LeaseWaiterView(
                holder: const SessionHolder(
                  vendor: 'claude',
                  cwd: '~/development/tez/monorepo',
                  live: true,
                ),
                until: at2310,
              ),
            ],
          ),
        ),
      );

      expect(
        find.text('Held: TT-2356 team_logger until 23:10'),
        findsOneWidget,
      );
      expect(find.text('com.example.app, com.example.other'), findsOneWidget);
      expect(find.text('Waiting: observer, Claude · monorepo'), findsOneWidget);
      expect(find.text('Session ended'), findsNothing);
      // The card still says what the phone is.
      expect(find.text('on the cable · ready'), findsOneWidget);
    });

    /// The owner asked the session for the phone: the card says by when it
    /// is his, or the next one's. See
    /// `docs/records/2026-11-06-lease-handover-design.md`.
    testWidgets('a hand-over under way says to whom and by when', (
      tester,
    ) async {
      final at2305 = at2310.subtract(const Duration(minutes: 5));
      const holder = SessionHolder(vendor: 'claude', live: true);
      await pump(
        tester,
        DeviceHoverCard(
          device: phone,
          lease: DeviceLease(
            device: 'R5CX61HDS1H',
            platform: 'android',
            holder: holder,
            until: at2305,
            handover: LeaseHandoverView(
              to: HandoverTarget.owner,
              until: at2305,
            ),
          ),
        ),
      );
      expect(find.text('Handing it to you by 23:05'), findsOneWidget);

      await pump(
        tester,
        DeviceHoverCard(
          device: phone,
          lease: DeviceLease(
            device: 'R5CX61HDS1H',
            platform: 'android',
            holder: holder,
            until: at2305,
            handover: LeaseHandoverView(
              to: HandoverTarget.queue,
              until: at2305,
            ),
          ),
        ),
      );
      expect(find.text('Handing it to the next by 23:05'), findsOneWidget);
      expect(find.text('Handing it to you by 23:05'), findsNothing);
    });

    /// The lease stands until it runs out, and nobody is using the phone.
    testWidgets('a session that ended is marked', (tester) async {
      await pump(
        tester,
        DeviceHoverCard(
          device: phone,
          lease: lease(const SessionHolder(vendor: 'claude', live: false)),
        ),
      );

      expect(find.text('Held: Claude until 23:10'), findsOneWidget);
      expect(find.text('Session ended'), findsOneWidget);
    });

    testWidgets('the owner holds it himself', (tester) async {
      await pump(
        tester,
        DeviceHoverCard(device: phone, lease: lease(const OwnerHolder())),
      );

      expect(find.text('Held by you until 23:10'), findsOneWidget);
      expect(find.textContaining('Held:'), findsNothing);
    });

    /// A lease that ends after midnight said «until 1:10», an hour already
    /// past to anyone reading it before midnight.
    testWidgets('a lease that ends on another day says its day', (
      tester,
    ) async {
      final tomorrow = at2310.add(const Duration(days: 1));
      await pump(
        tester,
        DeviceHoverCard(
          device: phone,
          lease: DeviceLease(
            device: 'R5CX61HDS1H',
            platform: 'android',
            holder: const SessionHolder(vendor: 'claude', live: true),
            until: tomorrow,
          ),
        ),
      );

      final day = DateFormat.MMMd('en').format(tomorrow.toLocal());
      expect(find.text('Held: Claude until $day 23:10'), findsOneWidget);
    });

    /// A leased phone no list of the block has: the lease is all the panel
    /// knows of it. See `LeasedOnRow`.
    testWidgets('a leased phone no list has says what its lease says', (
      tester,
    ) async {
      await pump(
        tester,
        LeasedDeviceHoverCard(
          device: 'R5CX61HDS1H',
          lease: lease(const OwnerHolder()),
        ),
      );

      expect(find.text('R5CX61HDS1H'), findsOneWidget);
      expect(find.text('not attached'), findsOneWidget);
      expect(find.text('Held by you until 23:10'), findsOneWidget);

      // Released under the pointer: what it is, and nothing of a lease.
      await pump(tester, const LeasedDeviceHoverCard(device: 'R5CX61HDS1H'));
      expect(find.text('not attached'), findsOneWidget);
      expect(find.textContaining('Held'), findsNothing);
    });

    /// Who waits stands on one line by name until one of them will do with
    /// another device too (task 549).
    testWidgets('one that waits for any of several has a line for them', (
      tester,
    ) async {
      LeaseWaiterView waiter(String name, [List<String> among = const []]) =>
          LeaseWaiterView(
            holder: SessionHolder(vendor: 'claude', name: name, live: true),
            until: at2310,
            among: among,
          );
      final several = [
        waiter('first', ['Pixel', 'iPhone 17']),
        waiter('second'),
      ];
      DeviceLease held(List<LeaseWaiterView> waiting) => DeviceLease(
        device: 'R5CX61HDS1H',
        platform: 'android',
        holder: const OwnerHolder(),
        until: at2310,
        waiting: waiting,
      );
      await pump(
        tester,
        DeviceHoverCard(
          device: phone,
          lease: held([waiter('first'), waiter('second')]),
        ),
      );
      expect(find.textContaining('first, second'), findsOneWidget);
      expect(find.textContaining('any of these'), findsNothing);

      const will = 'any of these will do: Pixel, iPhone 17';
      await pump(tester, DeviceHoverCard(device: phone, lease: held(several)));
      expect(find.text('Waiting:'), findsOneWidget);
      expect(find.text(will), findsOneWidget);
      expect(find.textContaining('2. second'), findsOneWidget);

      // Nobody holds it: it is not there, and is waited for.
      for (final card in [
        DeviceHoverCard.stopped(stoppedAvd: 'Pixel', waiting: several),
        IosDeviceHoverCard.simulator(
          simulator: const IosSimulator(
            udid: 'B-2',
            name: 'iPhone 17',
            systemVersion: '26.5',
            booted: false,
          ),
          waiting: several,
        ),
        LeasedDeviceHoverCard(device: 'B-2', off: true, waiting: several),
      ]) {
        await pump(tester, card);
        expect(find.text(will), findsOneWidget, reason: '$card');
        expect(find.textContaining('Held'), findsNothing);
        expect(find.textContaining('stopped'), findsOneWidget);
      }
    });

    /// With the name the lease gives, the card is headed by it and says the
    /// identity under it.
    testWidgets('a leased phone with a name says both', (tester) async {
      await pump(
        tester,
        const LeasedDeviceHoverCard(
          device: 'FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA',
          title: 'HisBible bench',
        ),
      );

      expect(find.text('HisBible bench'), findsOneWidget);
      expect(find.text('FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA'), findsOneWidget);
    });

    testWidgets('a free phone says nothing of a lease', (tester) async {
      await pump(tester, const DeviceHoverCard(device: phone));

      expect(find.textContaining('Held'), findsNothing);
      expect(find.textContaining('until'), findsNothing);
    });

    testWidgets('an iPhone and a remembered phone say theirs', (tester) async {
      await pump(
        tester,
        IosDeviceHoverCard(
          device: const IosDevice(
            udid: '00008110-001600DE0E0B801E',
            link: IosDeviceLink.usb,
            name: 'iPhone (nashol)',
          ),
          lease: lease(const OwnerHolder()),
        ),
      );
      expect(find.text('Held by you until 23:10'), findsOneWidget);

      await pump(
        tester,
        DeviceHoverCard.remembered(
          remembered: RememberedAdbAddress(
            serial: 'R5CX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now,
          ),
          now: now,
          lease: lease(const OwnerHolder()),
        ),
      );
      expect(find.text('Held by you until 23:10'), findsOneWidget);
    });

    /// The owner's words, as the design gives them.
    testWidgets('the card speaks Russian', (tester) async {
      Future<void> inRussian(Widget card) => tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: localizationDelegates,
          home: Scaffold(body: SizedBox(width: 261, child: card)),
        ),
      );

      await inRussian(
        DeviceHoverCard(
          device: phone,
          lease: lease(
            const SessionHolder(vendor: 'codex', name: 'arch', live: false),
            waiting: [
              LeaseWaiterView(
                holder: const SessionHolder(
                  vendor: 'claude',
                  name: 'observer',
                  live: true,
                ),
                until: at2310,
              ),
            ],
          ),
        ),
      );
      expect(find.text('Занят: arch до 23:10'), findsOneWidget);
      expect(find.text('Сессия закончилась'), findsOneWidget);
      expect(find.text('Ждут: observer'), findsOneWidget);

      await inRussian(
        DeviceHoverCard(device: phone, lease: lease(const OwnerHolder())),
      );
      expect(find.text('Занят тобой до 23:10'), findsOneWidget);
    });
  });
}
