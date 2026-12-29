import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/adb_facts.dart';
import 'package:saqlume/core/model/device_lease.dart';
import 'package:saqlume/core/model/ios_facts.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/agents_block.dart';
import 'package:saqlume/panel/blocks/devices_block.dart';
import 'package:saqlume/panel/blocks/platform_mark.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart';

/// What the block offers in each state adb can be in.
///
/// Pixels are not asserted here: the tests have no real fonts, every glyph is a
/// square of the point size, and `find.text` finds a string the screen is
/// showing half of. What is asserted is which rows exist, which buttons stand
/// beside them, what each button does — and, in the last case, a budget of
/// characters measured outside the tests in the font the panel really uses. See
/// `docs/conventions.md`.
void main() {
  final now = DateTime.utc(2026, 9, 21, 17);

  Future<void> pump(
    WidgetTester tester,
    AdbFacts facts, {
    IosFacts ios = IosFacts.unknown,
    bool knows = true,
    Map<String, DeviceLease> leases = const {},
    Map<String, DeviceQueue> queues = const {},
    Set<String> pinned = const {},
    Map<String, String> problems = const {},
    AdbPress? Function(String key)? underWay,
    void Function(PhoneOnRow? phone, Rect row, RowCardActions? actions)?
    onHover,
    void Function(String serial)? onSwitchToWifi,
    void Function(String address)? onConnectAgain,
    void Function(String address)? onForget,
    void Function(String udid)? onForgetIosDevice,
    void Function(String udid)? onPrepareIosDevice,
    void Function(String udid)? onPairIosDevice,
    void Function(String address)? onDisconnect,
    VoidCallback? onStartServer,
    void Function(String key)? onDismissProblem,
    void Function(String device, String row)? onTakeLease,
    void Function(String device, String row)? onDropLease,
    void Function(String device, String row)? onSeizeLease,
    void Function(String device, String row, HandoverTarget to)?
    onHandOverLease,
    void Function(String avd, String row)? onShowEmulator,
    void Function(String udid, String row)? onShowSimulator,
    void Function(String device, {required bool pinned})? onSetDevicePin,
    bool cardStays = false,
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: localizationDelegates,
      home: Scaffold(
        body: _CardStandIn(
          onHover: onHover,
          cardStays: cardStays,
          block: (cardFor, onHover, onCardChanged, onCloseCard) => DevicesBlock(
            facts: facts,
            ios: ios,
            knows: knows,
            leases: leases,
            queues: queues,
            pinned: pinned,
            problems: problems,
            underWay: underWay,
            onHover: onHover,
            cardFor: cardFor,
            onCardChanged: onCardChanged,
            onCloseCard: onCloseCard,
            onSwitchToWifi: onSwitchToWifi,
            onConnectAgain: onConnectAgain,
            onForget: onForget,
            onForgetIosDevice: onForgetIosDevice,
            onPrepareIosDevice: onPrepareIosDevice,
            onPairIosDevice: onPairIosDevice,
            onDisconnect: onDisconnect,
            onStartServer: onStartServer,
            onDismissProblem: onDismissProblem,
            onTakeLease: onTakeLease,
            onDropLease: onDropLease,
            onSeizeLease: onSeizeLease,
            onHandOverLease: onHandOverLease,
            onShowEmulator: onShowEmulator,
            onShowSimulator: onShowSimulator,
            onSetDevicePin: onSetDevicePin,
          ),
        ),
      ),
    ),
  );

  /// The sign a row wears in the mark column, by the phone it is about.
  ///
  /// By key rather than by glyph: the same glyph can stand twice in one block
  /// and mean two things — `wifi` is the mark of a phone on the network and the
  /// button that puts another one there.
  AgentSign? signOn(WidgetTester tester, String phone) {
    final finder = find.byKey(Key('adb-sign-$phone'));
    return finder.evaluate().isEmpty
        ? null
        : tester.widget<AgentMark>(finder).sign;
  }

  /// The same, for a row that came from `usbmuxd` rather than from adb.
  AgentSign? iosSignOn(WidgetTester tester, String udid) {
    final finder = find.byKey(Key('ios-sign-$udid'));
    return finder.evaluate().isEmpty
        ? null
        : tester.widget<AgentMark>(finder).sign;
  }

  /// The pointer on a row of the block, which is what starts the hold — and
  /// what opens that row's card, with the row's buttons in it: by the owner's
  /// word of 2026-09-25 they stand only while the pointer is on the row, the
  /// way the buttons of sessions and processes do, and since 2026-10-19 in its
  /// card. Here the card is [_CardStandIn]'s, open at once.
  ///
  /// A row with a press under way turns for as long as the press lasts, and a
  /// block that never settles is pumped once instead.
  Future<TestGesture> pointAt(
    WidgetTester tester,
    Finder row, {
    bool turning = false,
  }) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(row));
    if (turning) {
      await tester.pump();
    } else {
      await tester.pumpAndSettle();
    }
    return mouse;
  }

  const udid = '00008110-001600DE0E0B801E';

  IosDevice iPhone({String? name = 'iPhone (nashol)', String at = udid}) =>
      IosDevice(
        udid: at,
        link: IosDeviceLink.usb,
        name: name,
        model: 'iPhone 13 mini',
        systemVersion: '26.6.2',
      );

  RememberedIosDevice rememberedIPhone({
    String name = 'iPhone (nashol)',
    String at = udid,
  }) => RememberedIosDevice(
    udid: at,
    name: name,
    model: 'iPhone 13 mini',
    systemVersion: '26.6.2',
  );

  AdbDevice phoneOnCable() => const AdbDevice(
    serial: 'RZCX61HDS1H',
    state: AdbDeviceState.device,
    link: AdbDeviceLink.usb,
    model: 'SM_A556E',
  );

  /// The same phone as [phoneOnCable], moved: the helper asked it for the
  /// serial on its back, so the block can see that the two rows are one phone.
  AdbDevice phoneOnWifi() => const AdbDevice(
    serial: '192.168.14.184:5555',
    state: AdbDeviceState.device,
    link: AdbDeviceLink.network,
    model: 'SM_A556E',
    address: '192.168.14.184:5555',
    phoneSerial: 'RZCX61HDS1H',
  );

  testWidgets('without a server the block offers to raise one', (tester) async {
    var pressed = 0;
    await pump(
      tester,
      AdbFacts.unknown,
      onStartServer: () => pressed += 1,
      onSwitchToWifi: (_) => fail('nothing to switch'),
    );

    expect(find.text('No adb server'), findsOneWidget);
    await tester.tap(find.byKey(const Key('adb-start-server')));
    expect(pressed, 1);
  });

  testWidgets('a phone on the cable is the one that can be moved', (
    tester,
  ) async {
    final asked = <String>[];
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: [phoneOnCable()],
        remembered: const [],
      ),
      onSwitchToWifi: asked.add,
      onDisconnect: (_) => fail('it is not on the network'),
    );

    expect(find.text('SM_A556E'), findsOneWidget);
    // How it is reached is the mark rather than a word beside the name, by the
    // owner's word of 2026-09-22.
    expect(signOn(tester, 'RZCX61HDS1H'), AgentSign.plug);
    await pointAt(tester, find.text('SM_A556E'));
    await tester.tap(find.byKey(const Key('adb-to-wifi-RZCX61HDS1H')));
    expect(asked, ['RZCX61HDS1H']);
  });

  testWidgets('a phone on the network is offered the way back', (tester) async {
    final asked = <String>[];
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: [phoneOnWifi()],
        remembered: const [],
      ),
      onDisconnect: asked.add,
      onSwitchToWifi: (_) => fail('it is already on the network'),
    );

    expect(find.text('SM_A556E'), findsOneWidget);
    expect(signOn(tester, '192.168.14.184:5555'), AgentSign.wifi);
    await pointAt(tester, find.text('SM_A556E'));
    expect(
      find.byKey(const Key('adb-to-wifi-192.168.14.184:5555')),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('adb-off-192.168.14.184:5555')));
    expect(asked, ['192.168.14.184:5555']);
  });

  /// The owner's realme on 2026-10-15, on «Wireless debugging» and on
  /// `adb tcpip` at once: two rows under one name, «два realme C53». The one
  /// the server names by its service wears the radio, and its press takes
  /// that name off the server.
  testWidgets('a phone on wireless debugging wears a sign of its own', (
    tester,
  ) async {
    const service = 'adb-0I73C30I23101BED-xtsyJc._adb-tls-connect._tcp';
    final asked = <String>[];
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [
          AdbDevice(
            serial: '192.168.15.52:5555',
            state: AdbDeviceState.device,
            link: AdbDeviceLink.network,
            model: 'RMX3760',
            address: '192.168.15.52:5555',
            phoneSerial: '0I73C30I23101BED',
            phoneName: 'realme C53',
          ),
          AdbDevice(
            serial: service,
            state: AdbDeviceState.device,
            link: AdbDeviceLink.network,
            model: 'RMX3760',
            address: service,
            phoneSerial: '0I73C30I23101BED',
            phoneName: 'realme C53',
            wirelessDebugging: true,
          ),
        ],
        remembered: const [],
      ),
      onDisconnect: asked.add,
    );

    expect(find.text('realme C53'), findsNWidgets(2));
    expect(signOn(tester, '192.168.15.52:5555'), AgentSign.wifi);
    expect(signOn(tester, service), AgentSign.radio);
    await pointAt(tester, find.byKey(const Key('adb-sign-$service')));
    await tester.tap(find.byKey(const Key('adb-off-$service')));
    expect(asked, [service]);
  });

  /// The panel says the name, how the phone was reached and offers the press —
  /// and nothing else, by the owner's word of 2026-09-22. The address needs 232
  /// points in a row that has 202, and a row with no height of its own answers
  /// that by wrapping, so it lived on two lines. It is on the row's card now:
  /// see `test/panel/device_card_test.dart`.
  testWidgets('a phone the server lost keeps a row and the press back', (
    tester,
  ) async {
    final asked = <String>[];
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [],
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(hours: 2)),
          ),
        ],
      ),
      onConnectAgain: asked.add,
    );

    expect(find.text('SM_A556E'), findsOneWidget);
    // A crossed-out Wi-Fi is «was on Wi-Fi»: the row is about a phone that is
    // not here, and the words are on its card.
    expect(signOn(tester, '192.168.14.184:5555'), AgentSign.wifiCrossed);
    // Neither the address nor its age is in the panel any more.
    expect(find.textContaining('192.168.14.184'), findsNothing);
    expect(find.text('2 hours ago'), findsNothing);
    await pointAt(tester, find.text('SM_A556E'));
    await tester.tap(find.byKey(const Key('adb-again-192.168.14.184:5555')));
    expect(asked, ['192.168.14.184:5555']);
  });

  /// What the row hands its card, by the name its buttons already go by. The
  /// card itself is the panel's, drawn over the whole list — a card inside a
  /// block could not stand beside the row it describes.
  testWidgets('a row under the pointer says which phone it is', (tester) async {
    final hovered = <PhoneOnRow?>[];
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: [phoneOnCable()],
        remembered: [
          RememberedAdbAddress(
            serial: 'OTHER',
            model: 'Pixel',
            address: '192.168.14.9:5555',
            rememberedAt: now.subtract(const Duration(minutes: 8)),
          ),
        ],
      ),
      onHover: (phone, _, _) => hovered.add(phone),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    await mouse.moveTo(tester.getCenter(find.text('SM_A556E')));
    await tester.pump();
    expect(hovered.map((phone) => phone?.key), ['RZCX61HDS1H']);
    // The phone itself and not its name alone: the card is drawn from this when
    // the row outlives the phone. See [PhoneOnRow].
    expect((hovered.single! as DeviceOnRow).device.link, AdbDeviceLink.usb);

    await mouse.moveTo(tester.getCenter(find.text('Pixel')));
    await tester.pump();
    // Leaving the row says so, because that is what closes the card.
    expect(hovered.map((phone) => phone?.key), [
      'RZCX61HDS1H',
      null,
      '192.168.14.9:5555',
    ]);
    expect(hovered.last, isA<AddressOnRow>());
  });

  /// The owner's question of 2026-09-22: «в устройствах два телефона с одним
  /// именем — это два разных телефона, как их различать?». They are one model,
  /// so the model is the one word that cannot answer; what differs is the serial
  /// printed on each, and the row shows the end of it. The whole of it, and the
  /// model, are on the card.
  testWidgets('two phones of one model are told apart by their serials', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [
          AdbDevice(
            serial: '192.168.15.157:5555',
            state: AdbDeviceState.device,
            link: AdbDeviceLink.network,
            model: 'SM_A556E',
            address: '192.168.15.157:5555',
            phoneSerial: 'RZCXC0LYZ8Y',
          ),
        ],
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(hours: 2)),
          ),
        ],
      ),
      onDisconnect: (_) {},
      onConnectAgain: (_) {},
    );

    expect(find.text('SM_A556E · RZCXC0LYZ8Y'), findsOneWidget);
    expect(find.text('SM_A556E · RZCX61HDS1H'), findsOneWidget);
  });

  /// The owner's words of 2026-10-14: «имя показывать и в ряду и в карточке /
  /// вендора только в карточку». The row says the name the phone goes by, not
  /// its maker; a row whose phone gave none keeps the model; and two phones
  /// that go by one name are told apart by their serials, as two of one model
  /// were.
  testWidgets('a row says the name its phone goes by, without its maker', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [
          AdbDevice(
            serial: '192.168.15.157:5555',
            state: AdbDeviceState.device,
            link: AdbDeviceLink.network,
            model: 'SM_A556E',
            address: '192.168.15.157:5555',
            phoneSerial: 'RZCXC0LYZ8Y',
            manufacturer: 'samsung',
            phoneName: 'Galaxy A55 5G',
          ),
        ],
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            manufacturer: 'samsung',
            phoneName: 'Galaxy A55 5G',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(hours: 2)),
          ),
          RememberedAdbAddress(
            serial: '6xu8r8mzvgvomzhu',
            model: '24117RN76O',
            address: '192.168.16.248:5555',
            rememberedAt: now.subtract(const Duration(days: 6)),
          ),
        ],
      ),
      onDisconnect: (_) {},
      onConnectAgain: (_) {},
    );

    expect(find.text('Galaxy A55 5G · RZCXC0LYZ8Y'), findsOneWidget);
    expect(find.text('Galaxy A55 5G · RZCX61HDS1H'), findsOneWidget);
    expect(find.text('24117RN76O'), findsOneWidget);
    expect(find.textContaining('Samsung'), findsNothing);
    expect(find.textContaining('samsung'), findsNothing);
  });

  /// And one phone with two rows keeps its name: a press on «Wi-Fi» gives it a
  /// row on the network while the cable still holds the first, and those two
  /// are told apart by the words they already carry. The serial the helper
  /// asked the phone for is what says they are one phone.
  testWidgets('a phone on both the cable and the network keeps its name', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: [phoneOnCable(), phoneOnWifi()],
        remembered: const [],
      ),
      onSwitchToWifi: (_) {},
      onDisconnect: (_) {},
    );

    expect(find.text('SM_A556E'), findsNWidgets(2));
    // Two rows, one phone: no serial is spent on them, and what tells them
    // apart is the mark each carries.
    expect(signOn(tester, 'RZCX61HDS1H'), AgentSign.plug);
    expect(signOn(tester, '192.168.14.184:5555'), AgentSign.wifi);
  });

  /// A helper too old to ask, or a phone that would not answer: the address is
  /// then the most the panel knows about which phone this is, and its tail is
  /// the part DHCP moves.
  testWidgets('a phone that never said its serial is told apart by address', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [
          AdbDevice(
            serial: '192.168.15.157:5555',
            state: AdbDeviceState.device,
            link: AdbDeviceLink.network,
            model: 'SM_A556E',
            address: '192.168.15.157:5555',
          ),
          AdbDevice(
            serial: '192.168.14.184:5555',
            state: AdbDeviceState.device,
            link: AdbDeviceLink.network,
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
          ),
        ],
        remembered: const [],
      ),
      onDisconnect: (_) {},
    );

    expect(find.text('SM_A556E · 192.168.15.157:5555'), findsOneWidget);
    expect(find.text('SM_A556E · 192.168.14.184:5555'), findsOneWidget);
  });

  /// The owner's word of 2026-09-24: «во время ожидания adb кнопки просто
  /// пропадают и не понятно, что происходит». The buttons still cannot be
  /// pressed — a press that can be made five times in twelve seconds will be —
  /// but something turns on the row, and the row says what it is doing. Since
  /// the buttons went into the card, they rest there.
  testWidgets('a press under way turns where its buttons were and says so', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: [phoneOnCable()],
        remembered: const [],
      ),
      underWay: (key) => key == 'RZCX61HDS1H' ? AdbPress.toWifi : null,
      onSwitchToWifi: (_) => fail('the button should be gone'),
    );

    // With the pointer away: the buttons wait for it, and the turning does
    // not — it is the answer to a press already made.
    expect(find.byKey(const Key('adb-busy-RZCX61HDS1H')), findsOneWidget);
    expect(find.text('SM_A556E'), findsOneWidget);
    double top(Finder finder) => tester.getTopLeft(finder).dy;
    expect(
      top(find.text('Moving to Wi-Fi')),
      greaterThan(top(find.text('SM_A556E'))),
      reason: 'the words stand under the row they are about',
    );

    await pointAt(tester, find.text('SM_A556E'), turning: true);
    expect(_onRow(const Key('adb-to-wifi-RZCX61HDS1H')), findsNothing);
    expect(_pressIn(tester, const Key('adb-to-wifi-RZCX61HDS1H')), isNull);
    expect(_onRow(const Key('adb-busy-RZCX61HDS1H')), findsOneWidget);
  });

  testWidgets('connecting again says it is waiting for the phone', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [],
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCXC0LYZ8Y',
            model: 'SM_A556E',
            address: '192.168.15.157:5555',
            rememberedAt: now.subtract(const Duration(hours: 8)),
          ),
        ],
      ),
      underWay: (key) =>
          key == '192.168.15.157:5555' ? AdbPress.connectAgain : null,
      onConnectAgain: (_) => fail('the button should be gone'),
      onForget: (_) => fail('the button should be gone'),
    );
    await pointAt(tester, find.text('SM_A556E'), turning: true);

    expect(
      _pressIn(tester, const Key('adb-again-192.168.15.157:5555')),
      isNull,
    );
    expect(
      _pressIn(tester, const Key('adb-forget-192.168.15.157:5555')),
      isNull,
    );
    expect(_onRow(const Key('adb-again-192.168.15.157:5555')), findsNothing);
    expect(_onRow(const Key('adb-forget-192.168.15.157:5555')), findsNothing);
    expect(_onRow(const Key('adb-busy-192.168.15.157:5555')), findsOneWidget);
    expect(find.text('Connecting — waiting for the phone'), findsOneWidget);
  });

  testWidgets('a state this build cannot name shows the word it was sent', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [
          AdbDevice(
            serial: 'RZCX61HDS1H',
            state: AdbDeviceState.other,
            stateText: 'weird-new-state',
            link: AdbDeviceLink.usb,
            model: 'SM_A556E',
          ),
        ],
        remembered: const [],
      ),
    );

    // The one row that still carries a word: no sign can be invented for a
    // state this build has never heard of, and the server's own word is all
    // there is to say.
    expect(find.text('SM_A556E · weird-new-state'), findsOneWidget);
    expect(signOn(tester, 'RZCX61HDS1H'), isNull);
  });

  testWidgets('a helper that cannot answer says so and offers nothing', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts.unknown,
      knows: false,
      onStartServer: () => fail('there is nothing to press'),
    );

    expect(find.text('This helper cannot say'), findsOneWidget);
    expect(find.byType(RowAction), findsNothing);
  });

  /// The defect the owner met on the first live press: he pressed, the phone
  /// moved, and nothing on screen said whether it had worked. The panel has no
  /// banner, so the block itself has to say it.
  testWidgets('a press that failed leaves its own sentence in the block', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: [phoneOnCable()],
        remembered: const [],
      ),
      problems: {
        'RZCX61HDS1H': 'macOS keeps this adb server off the local network.',
      },
    );

    expect(
      find.text('macOS keeps this adb server off the local network.'),
      findsOneWidget,
    );
    // And the rows it is about are still there to press again.
    expect(find.text('SM_A556E'), findsOneWidget);
  });

  /// What the owner met on 2026-09-24: two SM_A556E remembered, one press on
  /// «connect again», and at the top of the block «Сервер adb отказал. Его
  /// слова — …» — cut off, and about neither phone in particular. The answer
  /// stands under the row that was pressed, and it is read whole.
  testWidgets('a failed press says why under the phone it was about', (
    tester,
  ) async {
    const said =
        'Nothing on the network holds that address: the phone is away or on '
        'another network. The cable will give its new address.';
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [],
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(hours: 2)),
          ),
          RememberedAdbAddress(
            serial: 'RZCXC0LYZ8Y',
            model: 'SM_A556E',
            address: '192.168.15.157:5555',
            rememberedAt: now.subtract(const Duration(hours: 8)),
          ),
        ],
      ),
      problems: {'192.168.15.157:5555': said},
    );

    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
    expect(
      top('adb-remembered-192.168.14.184:5555'),
      lessThan(top('adb-remembered-192.168.15.157:5555')),
    );
    expect(
      top('adb-remembered-192.168.15.157:5555'),
      lessThan(top('adb-problem-192.168.15.157:5555')),
      reason: 'the answer stands under the row that was pressed',
    );
    // Every word of it, on as many lines as it takes: a sentence about what
    // went wrong is not a name, and its end is where the cure is.
    final paragraph = tester.renderObject<RenderParagraph>(find.text(said));
    expect(paragraph.didExceedMaxLines, isFalse);
  });

  /// A press on the server's row is about no phone at all, and neither is one
  /// on a row that has gone since: the answer stands where it always stood.
  testWidgets('a failure about no row on the list stands at the top', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: [phoneOnCable()],
        remembered: const [],
      ),
      problems: {'server': 'adb could not start a server.'},
    );

    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
    expect(top('adb-problem-server'), lessThan(top('adb-device-RZCX61HDS1H')));
  });

  /// By the owner's word of 2026-09-24: two phones looked for at once, and
  /// the second refusal took the place of the first. Each stands under its own
  /// phone now.
  testWidgets('two refusals stand each under its own phone', (tester) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [],
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(hours: 2)),
          ),
          RememberedAdbAddress(
            serial: 'RZCXC0LYZ8Y',
            model: 'SM_A556E',
            address: '192.168.15.157:5555',
            rememberedAt: now.subtract(const Duration(hours: 8)),
          ),
        ],
      ),
      problems: {
        '192.168.15.157:5555': 'second',
        '192.168.14.184:5555': 'first',
      },
    );

    double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
    final tops = [
      top('adb-remembered-192.168.14.184:5555'),
      top('adb-problem-192.168.14.184:5555'),
      top('adb-remembered-192.168.15.157:5555'),
      top('adb-problem-192.168.15.157:5555'),
    ];
    expect(
      tops,
      [...tops]..sort(),
      reason: 'each sentence right under the phone it is about',
    );
    expect(find.text('first'), findsOneWidget);
    expect(find.text('second'), findsOneWidget);
  });

  /// By the owner's word of 2026-09-24: red, but not bright. The words of a
  /// press on its way stay quiet, so the two lines under one phone read as a
  /// question and its answer rather than as two more lines about the phone.
  testWidgets(
    'a refusal is said in a quiet red, apart from a press on its way',
    (tester) async {
      const said = 'Nothing on the network holds that address';
      await pump(
        tester,
        AdbFacts(
          server: const AdbServerState(live: true, version: 41),
          devices: [phoneOnCable()],
          remembered: const [],
        ),
        problems: {'RZCX61HDS1H': said},
        underWay: (key) => key == 'RZCX61HDS1H' ? AdbPress.toWifi : null,
      );

      final theme = Theme.of(tester.element(find.text(said)));
      Color? colourOf(String text) =>
          tester.widget<Text>(find.text(text)).style?.color;
      final red = colourOf(said)!;
      expect(red, failed(theme, theme.textTheme.bodySmall)?.color);
      expect(
        colourOf('Moving to Wi-Fi'),
        quieted(theme, theme.textTheme.bodySmall)?.color,
      );
      // Redder than the quiet grey, and short of the theme's own red.
      final quiet = quieted(theme, theme.textTheme.bodySmall)!.color!;
      expect(red.r, greaterThan(quiet.r));
      expect(red, isNot(theme.colorScheme.error));
    },
  );

  /// By the owner's word of 2026-09-24: a sentence read is taken away by hand,
  /// from the row it stands on, level with its first line.
  testWidgets('a refusal carries a press that takes it away', (tester) async {
    const said =
        'Nothing on the network holds that address: the phone is away or on '
        'another network. The cable will give its new address';
    final dismissed = <String>[];
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: [phoneOnCable()],
        remembered: const [],
      ),
      problems: {'RZCX61HDS1H': said},
      onDismissProblem: dismissed.add,
    );

    final button = find.byKey(const Key('adb-problem-dismiss-RZCX61HDS1H'));
    expect(button, findsOneWidget);
    expect(
      tester.getTopLeft(button).dy,
      tester
          .getTopLeft(find.byKey(const ValueKey('adb-problem-RZCX61HDS1H')))
          .dy,
      reason: 'a sentence of several lines keeps its button by the first',
    );
    await tester.tap(button);
    expect(dismissed, ['RZCX61HDS1H']);
  });

  testWidgets('a refusal has no press when nobody can take it away', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: [phoneOnCable()],
        remembered: const [],
      ),
      problems: {'server': 'adb could not start a server'},
    );

    expect(find.byKey(const Key('adb-problem-dismiss-server')), findsNothing);
  });

  /// Said out loud by the owner the first time the server vanished with an
  /// address already known: hiding the row made Saqlume look as if it had
  /// forgotten. It has not — it is the server that is missing, and that is the
  /// row above with the button on it.
  testWidgets('without a server the remembered phone is still shown', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: false),
        devices: const [],
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(minutes: 8)),
          ),
        ],
      ),
      onStartServer: () {},
      onConnectAgain: (_) => fail('there is no server to connect through'),
    );

    expect(find.text('No adb server'), findsOneWidget);
    expect(find.text('SM_A556E'), findsOneWidget);
    await pointAt(tester, find.text('SM_A556E'));
    // The button is not there, not even in the card: a connect needs a
    // server, and the row above is the one to press first.
    expect(find.byKey(_card), findsOneWidget);
    expect(
      find.byKey(const Key('adb-again-192.168.14.184:5555')),
      findsNothing,
    );
    expect(find.byKey(const Key('adb-start-server')), findsOneWidget);
  });

  /// The case the block did not have on 2026-09-21, and the whole reason the
  /// address left the panel: a row has no height of its own, so a label too wide
  /// for it does not complain — it takes a second line, and nothing in the tests
  /// could tell.
  ///
  /// The numbers are measured on the screen, not here: the font these cases
  /// render in is not the panel's, and a budget counted in characters is
  /// exactly what cut a name that fitted. Measured off the window on
  /// 2026-09-22 at the width the owner keeps it, 261 points: the label of a row
  /// with a button has 197 points, «SM_A556E · RZCX61HDS1H» takes 164.5 of
  /// them, and «SM_A556E · 192.168.15.157:5555» takes about 199 and is elided
  /// by two. That last one is the fallback — a phone that would not say its
  /// serial — and the card under the pointer says it in full; the ordinary
  /// label is the name with the serial, which is why both presses go to the
  /// trouble of learning it.
  ///
  /// Neither of those is translated, so the budget here covers what is left in
  /// words: the block's own two sentences and the server's word for a state
  /// this build cannot name. Thirty characters is what they are held to — the
  /// width that kept «SM_A556E · был на 192.168.14.184:5555» (thirty-seven
  /// characters) out of the row.
  const budget = 30;

  for (final language in ['en', 'ru']) {
    test('every word the block still says fits one line in $language', () {
      final words = lookupAppLocalizations(Locale(language));
      final labels = <String, String>{
        'compactAdbServerDown': words.compactAdbServerDown,
        'compactNoDevices': words.compactNoDevices,
        'compactAdbUnavailable': words.compactAdbUnavailable,
      };

      for (final label in labels.entries) {
        expect(
          label.value.length,
          lessThanOrEqualTo(budget),
          reason:
              '${label.key} in $language is ${label.value.length} '
              'characters: «${label.value}»',
        );
      }
    });
  }

  testWidgets('a live server with nothing attached says that much', (
    tester,
  ) async {
    await pump(
      tester,
      const AdbFacts(
        server: AdbServerState(live: true, version: 41),
        devices: [],
        remembered: [],
      ),
    );

    expect(find.text('No devices'), findsOneWidget);
  });

  /// The rows under the pointer, by the owner's word of 2026-12-14 (task 151):
  /// «устройствам тоже не нужна» — the freezing he had asked for on
  /// 2026-09-22. A press on «Wi-Fi» brings a second row for the same phone
  /// within a couple of seconds, and pulling the cable out afterwards takes the
  /// first row away, with his pointer still on the row he pressed: the block
  /// shows both at once, and the card stays with its own row by the name it
  /// goes by, and goes with it.

  List<CompactRow> rowsOf(WidgetTester tester) => tester
      .widget<CompactBlock>(find.byType(CompactBlock))
      .rows
      .whereType<CompactRow>()
      .toList();

  CompactRow rowKeyed(WidgetTester tester, String key) =>
      rowsOf(tester).firstWhere((row) => row.key == ValueKey(key));

  AdbFacts factsWith({
    List<AdbDevice> devices = const [],
    List<RememberedAdbAddress> remembered = const [],
    bool live = true,
  }) => AdbFacts(
    server: AdbServerState(live: live, version: live ? 41 : null),
    devices: devices,
    remembered: remembered,
  );

  /// The colour of the line round the block the row stands in, and none
  /// while it is not drawn. Found through the row, because the line is drawn
  /// over the block, beside its rows, rather than round them.
  Color frameAround(WidgetTester tester, Finder row) {
    final line = find.descendant(
      of: find.ancestor(of: row, matching: find.byType(CompactBlock)).first,
      matching: find.byKey(const ValueKey('block-frame')),
    );
    if (line.evaluate().isEmpty) return Colors.transparent;
    final box = tester.widget<DecoratedBox>(
      find.descendant(of: line, matching: find.byType(DecoratedBox)).first,
    );
    return (box.decoration as BoxDecoration).border!.top.color;
  }

  /// An Android emulator is no phone on Wi-Fi, which is what its row said
  /// before 2026-11-05: it wears a sign of its own and goes by its AVD.
  AdbDevice emulator({
    String serial = 'emulator-5554',
    AdbDeviceState state = AdbDeviceState.device,
    String? avd = 'Medium_Phone_API_36.1',
    bool? window,
  }) => AdbDevice(
    serial: serial,
    state: state,
    link: AdbDeviceLink.other,
    model: 'sdk_gphone64_arm64',
    phoneName: 'sdk_gphone64_arm64',
    avdName: avd,
    avdWindow: window,
  );

  testWidgets('an emulator wears its own sign and goes by its AVD', (
    tester,
  ) async {
    await pump(tester, factsWith(devices: [emulator()]));

    expect(signOn(tester, 'emulator-5554'), AgentSign.emulator);
    expect(
      rowKeyed(tester, 'adb-device-emulator-5554').label,
      'Medium Phone API 36.1',
    );
  });

  testWidgets('an emulator that does not answer wears the warning', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(devices: [emulator(state: AdbDeviceState.offline, avd: null)]),
    );

    expect(signOn(tester, 'emulator-5554'), AgentSign.warning);
  });

  /// An emulator stopped under the pointer goes from the block at once, as
  /// it does with the pointer away: no lease or pin keeps its row.
  testWidgets('an emulator stopped under the pointer is gone at once', (
    tester,
  ) async {
    await pump(tester, factsWith(devices: [emulator()]));
    await pointAt(tester, find.text('Medium Phone API 36.1'));

    await pump(tester, factsWith());

    expect(
      find.byKey(const ValueKey('adb-device-emulator-5554')),
      findsNothing,
    );
    expect(find.text('No devices'), findsOneWidget);
  });

  /// `emulator -read-only` runs one AVD twice, and both answer with its name:
  /// the two rows are told apart by their ports.
  testWidgets('one AVD running twice is told apart by the ports', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(
        devices: [
          emulator(),
          emulator(serial: 'emulator-5556'),
        ],
      ),
    );

    expect(
      rowKeyed(tester, 'adb-device-emulator-5554').label,
      'Medium Phone API 36.1 · emulator-5554',
    );
    expect(
      rowKeyed(tester, 'adb-device-emulator-5556').label,
      'Medium Phone API 36.1 · emulator-5556',
    );
  });

  testWidgets('Take on an emulator asks for it by its AVD', (tester) async {
    final taken = <(String, String)>[];
    await pump(
      tester,
      factsWith(devices: [emulator()]),
      onTakeLease: (device, row) => taken.add((device, row)),
    );
    await pointAt(tester, find.text('Medium Phone API 36.1'));

    await tester.tap(_inCard(const Key('lease-take-Medium_Phone_API_36.1')));
    expect(taken, [('Medium_Phone_API_36.1', 'emulator-5554')]);
  });

  /// The helper leases an emulator by its AVD alone, and answers a take of
  /// one that did not say it with `no_such_device`: there is nothing to press.
  testWidgets('an emulator that did not say its AVD offers no take', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(devices: [emulator(avd: null)]),
      onTakeLease: (_, _) => fail('the helper leases no such emulator'),
    );
    await pointAt(
      tester,
      find.byKey(const ValueKey('adb-device-emulator-5554')),
    );

    expect(
      find.byWidgetPredicate(
        (widget) => switch (widget.key) {
          ValueKey<String>(:final value) => value.startsWith('lease-take-'),
          _ => false,
        },
      ),
      findsNothing,
    );
  });

  testWidgets('a phone unplugged under the pointer is gone at once, its card '
      'with it', (tester) async {
    await pump(
      tester,
      factsWith(devices: [phoneOnCable()]),
      onSwitchToWifi: (_) {},
    );
    final cable = find.text('SM_A556E');
    await pointAt(tester, cable);
    // Nothing under the pointer is held, so nothing says it is.
    expect(frameAround(tester, cable), Colors.transparent);
    expect(find.byType(Icicles), findsNothing);
    expect(_inCard(const Key('adb-to-wifi-RZCX61HDS1H')), findsOneWidget);

    // The cable comes out, which is the ordinary end of the whole ritual.
    await pump(tester, factsWith(), onSwitchToWifi: (_) {});
    expect(find.byKey(const ValueKey('adb-device-RZCX61HDS1H')), findsNothing);
    expect(find.text('No devices'), findsOneWidget);

    // The row left the tree without a word to the pointer: the block closes
    // its card after the frame, and no button of it is left to press.
    await tester.pump();
    expect(find.byKey(_card), findsNothing);
    expect(find.byKey(const Key('adb-to-wifi-RZCX61HDS1H')), findsNothing);
  });

  /// What the press itself does: the phone appears a second time, on the
  /// network, while the cable still holds the first row — among the phones on
  /// their link at once, above the remembered one.
  testWidgets('a phone that arrives under the pointer stands in its place', (
    tester,
  ) async {
    final pixel = RememberedAdbAddress(
      serial: 'OTHER',
      model: 'Pixel',
      address: '192.168.14.9:5555',
      rememberedAt: now.subtract(const Duration(minutes: 8)),
    );
    await pump(
      tester,
      factsWith(devices: [phoneOnCable()], remembered: [pixel]),
      onSwitchToWifi: (_) {},
      onConnectAgain: (_) {},
    );
    await pointAt(tester, find.text('SM_A556E'));

    await pump(
      tester,
      factsWith(devices: [phoneOnCable(), phoneOnWifi()], remembered: [pixel]),
      onSwitchToWifi: (_) {},
      onConnectAgain: (_) {},
    );

    // By key rather than by label: the two rows of the one phone are told
    // apart by their marks, and what this case is about is the order.
    expect(rowsOf(tester).map((row) => row.key), [
      const ValueKey('adb-device-RZCX61HDS1H'),
      const ValueKey('adb-device-192.168.14.184:5555'),
      const ValueKey('adb-remembered-192.168.14.9:5555'),
    ]);
  });

  /// What a row says under the pointer: a phone that was not answering and
  /// now is says so at once — a still word under a live heading is the lie
  /// this project has already had to unpick once.
  testWidgets('a row under the pointer says what the phone is doing now', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(
        devices: const [
          AdbDevice(
            serial: 'RZCX61HDS1H',
            state: AdbDeviceState.offline,
            link: AdbDeviceLink.usb,
            model: 'SM_A556E',
          ),
        ],
      ),
      onSwitchToWifi: (_) {},
    );
    await pointAt(tester, find.text('SM_A556E'));
    expect(signOn(tester, 'RZCX61HDS1H'), AgentSign.warning);

    await pump(
      tester,
      factsWith(devices: [phoneOnCable()]),
      onSwitchToWifi: (_) {},
    );

    expect(signOn(tester, 'RZCX61HDS1H'), AgentSign.plug);
    expect(
      rowKeyed(tester, 'adb-device-RZCX61HDS1H').dimmed,
      isFalse,
      reason: 'the phone is there; only the word about it changed',
    );
  });

  /// The doubled phone the owner reported on 2026-09-21: a device on the
  /// network is listed under the very address the helper would otherwise
  /// remember it by, and one that just dropped off is the remembered row
  /// alone.
  testWidgets('a phone the helper starts remembering does not double a row', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(devices: [phoneOnWifi()]),
      onDisconnect: (_) {},
    );
    await pointAt(tester, find.text('SM_A556E'));

    await pump(
      tester,
      factsWith(
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now,
          ),
        ],
      ),
      onConnectAgain: (_) {},
      onDisconnect: (_) {},
    );

    expect(rowsOf(tester).map((row) => row.label), ['SM_A556E']);
    expect(signOn(tester, '192.168.14.184:5555'), AgentSign.wifiCrossed);
  });

  /// The server dying is the other way this list empties itself, and the block
  /// has a row that says why, in place of the phones it listed.
  testWidgets('a server lost under the pointer says so at once', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(devices: [phoneOnCable()]),
      onSwitchToWifi: (_) {},
      onStartServer: () {},
    );
    await pointAt(tester, find.text('SM_A556E'));

    await pump(tester, factsWith(live: false), onStartServer: () {});

    expect(rowsOf(tester).map((row) => row.label), ['No adb server']);
    expect(find.byKey(const Key('adb-start-server')), findsOneWidget);
  });

  /// And a remembered row the helper stops remembering goes as it does with
  /// the pointer away, its card with it.
  testWidgets('a remembered row the helper forgot goes, its card with it', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(hours: 2)),
          ),
        ],
      ),
      onConnectAgain: (_) {},
    );
    await pointAt(tester, find.text('SM_A556E'));
    expect(
      find.byKey(const Key('adb-again-192.168.14.184:5555')),
      findsOneWidget,
    );

    await pump(tester, factsWith(), onConnectAgain: (_) {});
    await tester.pump();

    expect(find.text('SM_A556E'), findsNothing);
    expect(find.byKey(_card), findsNothing);
    expect(
      find.byKey(const Key('adb-again-192.168.14.184:5555')),
      findsNothing,
    );
  });

  /// The iOS half, by the owner's word of 2026-09-22: one block for everything
  /// plugged into this Mac, the Android rows first.
  ///
  /// An iPhone is the one device here that arrives already named, so the row is
  /// that name and the mark — and nothing on the right, because there is no
  /// press to make: Wi-Fi sync is turned on upon the phone itself.
  testWidgets('an iPhone stands in the same block under its own name', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(devices: [phoneOnCable()]),
      ios: IosFacts(devices: [iPhone()]),
      onSwitchToWifi: (_) {},
    );

    expect(rowsOf(tester).map((row) => row.label), [
      'SM_A556E',
      'iPhone (nashol)',
    ]);
    expect(iosSignOn(tester, udid), AgentSign.plug);
    expect(rowKeyed(tester, 'ios-device-$udid').trailing, isNull);
  });

  testWidgets('an iPhone on Wi-Fi sync wears the other mark', (tester) async {
    await pump(
      tester,
      factsWith(),
      ios: const IosFacts(
        devices: [IosDevice(udid: udid, link: IosDeviceLink.network)],
      ),
    );

    expect(iosSignOn(tester, udid), AgentSign.wifi);
  });

  /// A phone that will not say what it is called — locked, or attached to a Mac
  /// it has not been told to trust — goes by its UDID. A poor name and an
  /// honest one, and it is not said twice.
  testWidgets('a silent iPhone goes by its UDID', (tester) async {
    await pump(
      tester,
      factsWith(),
      ios: const IosFacts(
        devices: [IosDevice(udid: udid, link: IosDeviceLink.usb)],
      ),
    );

    expect(rowsOf(tester).map((row) => row.label), [udid]);
  });

  /// Two of one name are the same meeting the two `SM_A556E` were, and the
  /// block settles it the same way: what tells them apart joins the name, and
  /// only where they meet.
  testWidgets('two iPhones of one name are told apart by the UDID', (
    tester,
  ) async {
    const other = '00008110-000000000000000E';
    await pump(
      tester,
      factsWith(),
      ios: IosFacts(
        devices: [
          iPhone(),
          iPhone(at: other),
        ],
      ),
    );

    // By the UDID where the names agree, not in the order `usbmuxd` gave:
    // see 'what is on its link stands above what is not'.
    expect(rowsOf(tester).map((row) => row.label), [
      'iPhone (nashol) · $other',
      'iPhone (nashol) · $udid',
    ]);
  });

  /// The cable pulled while his hand is on the row: an iPhone the helper does
  /// not remember goes at once, the way an adb row does.
  testWidgets('an iPhone unplugged under the pointer is gone at once', (
    tester,
  ) async {
    await pump(tester, factsWith(), ios: IosFacts(devices: [iPhone()]));
    await pointAt(tester, find.text('iPhone (nashol)'));

    await pump(tester, factsWith());

    expect(rowsOf(tester), isEmpty);
    expect(find.text('iPhone (nashol)'), findsNothing);
  });

  /// By the owner's word of 2026-09-25: «может, нужно оставлять iPhone в
  /// списке — неактивным, как сейчас Android? и добавить кнопку "забыть"?».
  /// The row of a remembered Android phone again — the name dimmed, the
  /// crossed-out Wi-Fi, the bin — with nothing to connect to.
  testWidgets('an iPhone that is not attached stays, dimmed, with the bin', (
    tester,
  ) async {
    final forgotten = <String>[];
    await pump(
      tester,
      factsWith(),
      ios: IosFacts(devices: const [], remembered: [rememberedIPhone()]),
      onForgetIosDevice: forgotten.add,
    );

    expect(rowsOf(tester).map((row) => row.label), ['iPhone (nashol)']);
    expect(rowKeyed(tester, 'ios-remembered-$udid').dimmed, isTrue);
    expect(iosSignOn(tester, udid), AgentSign.wifiCrossed);
    await pointAt(tester, find.text('iPhone (nashol)'));
    await tester.tap(find.byKey(const Key('ios-forget-$udid')));
    expect(forgotten, [udid]);
  });

  /// Forgetting an attached phone would only take its name: it is listed
  /// all the same, by the UDID, until the next cable. Its card has no button
  /// at all: the UDID `flutter run -d` wants stands in its words, to select.
  testWidgets('an attached iPhone has no bin', (tester) async {
    await pump(
      tester,
      factsWith(),
      ios: IosFacts(devices: [iPhone()]),
      onForgetIosDevice: (_) => fail('there is nothing to forget'),
    );
    await pointAt(tester, find.text('iPhone (nashol)'));

    expect(find.byKey(const Key('ios-forget-$udid')), findsNothing);
    expect(
      tester
          .widgetList<RowAction>(
            find.descendant(
              of: find.byKey(_card),
              matching: find.byType(RowAction),
            ),
          )
          .map((button) => button.key),
      isEmpty,
    );
    expect(rowKeyed(tester, 'ios-device-$udid').trailing, isNull);
  });

  /// By the owner's word of 2026-10-13: «давай в устройствах устройства на
  /// связи поднимем вверх». What is on its link stands above what is not,
  /// Android first in each half and the iPhones by name, and an iPhone that
  /// comes back moves up with it.
  testWidgets('what is on its link stands above what is not', (tester) async {
    const other = '00008030-000A1B2C3D4E5F60';
    final pixel = RememberedAdbAddress(
      serial: 'OTHER',
      model: 'Pixel',
      address: '192.168.14.9:5555',
      rememberedAt: now,
    );
    await pump(
      tester,
      factsWith(devices: [phoneOnCable()], remembered: [pixel]),
      ios: IosFacts(
        devices: [iPhone(name: 'iPhone B', at: other)],
        remembered: [rememberedIPhone(name: 'iPhone A')],
      ),
    );
    expect(rowsOf(tester).map((row) => row.label), [
      'SM_A556E',
      'iPhone B',
      'Pixel',
      'iPhone A',
    ]);

    await pump(
      tester,
      factsWith(devices: [phoneOnCable()], remembered: [pixel]),
      ios: IosFacts(
        devices: [iPhone(name: 'iPhone A')],
        remembered: [rememberedIPhone(name: 'iPhone B', at: other)],
      ),
    );
    expect(rowsOf(tester).map((row) => row.label), [
      'SM_A556E',
      'iPhone A',
      'Pixel',
      'iPhone B',
    ]);
  });

  /// Under the pointer the row follows its phone from one list to the other:
  /// the two rows go by one name, so the phone is not gone, it is remembered,
  /// and the bin is there to be pressed.
  testWidgets('an iPhone that goes under the pointer turns remembered', (
    tester,
  ) async {
    await pump(tester, factsWith(), ios: IosFacts(devices: [iPhone()]));
    await pointAt(tester, find.text('iPhone (nashol)'));

    await pump(
      tester,
      factsWith(),
      ios: IosFacts(devices: const [], remembered: [rememberedIPhone()]),
      onForgetIosDevice: (_) {},
    );

    expect(rowsOf(tester).map((row) => row.label), ['iPhone (nashol)']);
    expect(iosSignOn(tester, udid), AgentSign.wifiCrossed);
    expect(find.byKey(const Key('ios-forget-$udid')), findsOneWidget);

    await pump(
      tester,
      factsWith(),
      ios: IosFacts(
        devices: const [
          IosDevice(
            udid: udid,
            link: IosDeviceLink.network,
            name: 'iPhone (nashol)',
          ),
        ],
      ),
    );

    expect(rowsOf(tester).map((row) => row.label), ['iPhone (nashol)']);
    expect(iosSignOn(tester, udid), AgentSign.wifi);
    expect(rowKeyed(tester, 'ios-device-$udid').dimmed, isFalse);
  });

  /// Forgotten under the pointer, the row goes, and its card with it.
  testWidgets('an iPhone forgotten under the pointer goes, its card with it', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(),
      ios: IosFacts(devices: const [], remembered: [rememberedIPhone()]),
      onForgetIosDevice: (_) {},
    );
    await pointAt(tester, find.text('iPhone (nashol)'));

    await pump(tester, factsWith(), onForgetIosDevice: (_) {});
    await tester.pump();

    expect(rowsOf(tester), isEmpty);
    expect(find.byKey(_card), findsNothing);
    expect(find.byKey(const Key('ios-forget-$udid')), findsNothing);
  });

  /// The press waits on the helper like any other, and its answer stands
  /// where the Android ones do: under the row it was made on.
  testWidgets('forgetting an iPhone turns and answers under its row', (
    tester,
  ) async {
    await pump(
      tester,
      factsWith(),
      ios: IosFacts(
        devices: const [],
        remembered: [
          rememberedIPhone(),
          rememberedIPhone(name: 'iPad', at: '00008030-000A1B2C3D4E5F60'),
        ],
      ),
      underWay: (key) => key == iosRowKey(udid) ? AdbPress.forget : null,
      problems: {iosRowKey(udid): 'The helper could not forget it'},
      onForgetIosDevice: (_) => fail('the button should be gone'),
    );
    await pointAt(tester, find.text('iPhone (nashol)'), turning: true);

    expect(_pressIn(tester, const Key('ios-forget-$udid')), isNull);
    expect(_onRow(const Key('ios-forget-$udid')), findsNothing);
    expect(_onRow(Key('adb-busy-${iosRowKey(udid)}')), findsOneWidget);
    expect(rowsOf(tester).map((row) => row.label), [
      'iPad',
      'iPhone (nashol)',
      'Forgetting',
      'The helper could not forget it',
    ]);
  });

  /// A helper too old for adb still shows what it knows about iOS, and says
  /// nothing about a server it was never asked about.
  testWidgets('an older helper shows the iOS rows without an adb server row', (
    tester,
  ) async {
    await pump(
      tester,
      AdbFacts.unknown,
      knows: false,
      ios: IosFacts(devices: [iPhone()]),
      onStartServer: () => fail('there is no server to raise'),
    );

    expect(rowsOf(tester).map((row) => row.label), ['iPhone (nashol)']);
    expect(find.text('No adb server'), findsNothing);
  });

  /// The press that takes a phone out of the block, by the owner's word of
  /// 2026-09-23: «если я хочу удалить устаревший телефон, что делать?».
  /// Nothing prunes the remembered addresses, so a phone he has finished with
  /// stood in the list with no way out of it.
  ///
  /// Beside the connect rather than instead of it.
  testWidgets('a remembered phone can be forgotten', (tester) async {
    final forgotten = <String>[];
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [],
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(hours: 2)),
          ),
        ],
      ),
      onConnectAgain: (_) => fail('the forget button is not the connect one'),
      onForget: forgotten.add,
    );
    await pointAt(tester, find.text('SM_A556E'));

    expect(
      find.byKey(const Key('adb-again-192.168.14.184:5555')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('adb-forget-192.168.14.184:5555')));
    expect(forgotten, ['192.168.14.184:5555']);
  });

  /// And it stands when the server has gone, unlike the connect beside it:
  /// forgetting is a row in the database, not a conversation with adb — and a
  /// vanished server is exactly when the block is nothing but remembered rows.
  testWidgets('a phone can be forgotten with no adb server', (tester) async {
    final forgotten = <String>[];
    await pump(
      tester,
      AdbFacts(
        server: const AdbServerState(live: false),
        devices: const [],
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(minutes: 8)),
          ),
        ],
      ),
      onStartServer: () {},
      onConnectAgain: (_) => fail('there is no server to connect through'),
      onForget: forgotten.add,
    );
    await pointAt(tester, find.text('SM_A556E'));

    expect(
      find.byKey(const Key('adb-again-192.168.14.184:5555')),
      findsNothing,
    );
    await tester.tap(find.byKey(const Key('adb-forget-192.168.14.184:5555')));
    expect(forgotten, ['192.168.14.184:5555']);
  });

  /// A phone the server can see is not forgotten: what the press takes away is
  /// a memory, and this one is not a memory but a phone within reach.
  testWidgets('a live phone has no forget button', (tester) async {
    await pump(
      tester,
      const AdbFacts(
        server: AdbServerState(live: true, version: 41),
        devices: [
          AdbDevice(
            serial: '192.168.14.184:5555',
            state: AdbDeviceState.device,
            link: AdbDeviceLink.network,
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
          ),
        ],
        remembered: [],
      ),
      onDisconnect: (_) {},
      onForget: (_) => fail('a live phone is not a memory'),
    );
    await pointAt(tester, find.text('SM_A556E'));

    expect(
      find.byKey(const Key('adb-off-192.168.14.184:5555')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('adb-forget-192.168.14.184:5555')),
      findsNothing,
    );
  });

  /// By the owner's word of 2026-09-25: «как у агентов и процессов —
  /// показывать кнопки только при наведении на устройство». Each row's card
  /// holds its own buttons and nobody else's, and they go with the card.
  /// Never on the row since 2026-10-19.
  testWidgets('a card holds the buttons only while it is open', (tester) async {
    await pump(
      tester,
      factsWith(
        devices: [phoneOnCable()],
        remembered: [
          RememberedAdbAddress(
            serial: 'OTHER',
            model: 'Pixel',
            address: '192.168.14.9:5555',
            rememberedAt: now.subtract(const Duration(minutes: 8)),
          ),
        ],
      ),
      ios: IosFacts(devices: const [], remembered: [rememberedIPhone()]),
      onSwitchToWifi: (_) {},
      onConnectAgain: (_) {},
      onForget: (_) {},
      onForgetIosDevice: (_) {},
    );
    const toWifi = Key('adb-to-wifi-RZCX61HDS1H');
    const again = Key('adb-again-192.168.14.9:5555');
    const forget = Key('adb-forget-192.168.14.9:5555');
    const forgetIPhone = Key('ios-forget-$udid');
    const every = [toWifi, again, forget, forgetIPhone];
    List<Key> shown() => [
      for (final key in every)
        if (_inCard(key).evaluate().isNotEmpty) key,
    ];
    List<Key> onRows() => [
      for (final key in every)
        if (_onRow(key).evaluate().isNotEmpty) key,
    ];

    expect(find.byKey(_card), findsNothing);
    expect(shown(), isEmpty);

    final mouse = await pointAt(tester, find.text('SM_A556E'));
    expect(shown(), [toWifi]);
    expect(onRows(), isEmpty);

    await mouse.moveTo(tester.getCenter(find.text('Pixel')));
    await tester.pumpAndSettle();
    expect(shown(), [again, forget]);
    expect(onRows(), isEmpty);

    await mouse.moveTo(tester.getCenter(find.text('iPhone (nashol)')));
    await tester.pumpAndSettle();
    expect(shown(), [forgetIPhone]);
    expect(onRows(), isEmpty);

    await mouse.moveTo(const Offset(700, 500));
    await tester.pumpAndSettle();
    expect(find.byKey(_card), findsNothing);
    for (final key in every) {
      expect(find.byKey(key), findsNothing);
    }
  });

  /// The card is about its row by the name the row goes by, wherever the
  /// newest answer puts the row: a phone plugged in above it moves the row
  /// down under the card, and the card stays its own and lights it. Its row
  /// gone, the card goes.
  group('a card under the moving rows', () {
    final pixel = RememberedAdbAddress(
      serial: 'OTHER',
      model: 'Pixel',
      address: '192.168.14.9:5555',
      rememberedAt: now.subtract(const Duration(minutes: 8)),
    );
    const again = Key('adb-again-192.168.14.9:5555');
    const toWifi = Key('adb-to-wifi-RZCX61HDS1H');

    /// The pointer on the Pixel's row opens its card, and goes on to it.
    Future<void> onPixelsCard(
      WidgetTester tester,
      void Function(String address) onConnectAgain,
    ) async {
      await pump(
        tester,
        factsWith(remembered: [pixel]),
        onConnectAgain: onConnectAgain,
        onSwitchToWifi: (_) {},
        cardStays: true,
      );
      final mouse = await pointAt(tester, find.text('Pixel'));
      expect(_inCard(again), findsOneWidget);
      await mouse.moveTo(tester.getCenter(find.byKey(_card)));
      await tester.pumpAndSettle();
    }

    /// A phone plugged in, above the Pixel.
    Future<void> plugIn(
      WidgetTester tester,
      void Function(String address) onConnectAgain, {
      bool withPixel = true,
    }) => pump(
      tester,
      factsWith(devices: [phoneOnCable()], remembered: [if (withPixel) pixel]),
      onConnectAgain: onConnectAgain,
      onSwitchToWifi: (_) {},
      cardStays: true,
    );

    testWidgets('follows its row and closes once the row is gone', (
      tester,
    ) async {
      await onPixelsCard(tester, (_) {});
      final before = tester.getRect(find.text('Pixel'));

      await plugIn(tester, (_) {});
      expect(
        tester.getRect(find.text('Pixel')).top,
        greaterThan(before.top),
        reason: 'the phone on its cable stands above it at once',
      );
      expect(_inCard(again), findsOneWidget);
      expect(_inCard(toWifi), findsNothing);
      expect(rowKeyed(tester, 'adb-remembered-192.168.14.9:5555').lit, isTrue);
      expect(rowKeyed(tester, 'adb-device-RZCX61HDS1H').lit, isFalse);

      // The helper stops remembering it: the card goes with the row.
      await plugIn(tester, (_) {}, withPixel: false);
      await tester.pump();
      expect(find.text('Pixel'), findsNothing);
      expect(find.byKey(_card), findsNothing);
    });

    testWidgets('a button in it presses its own phone after the rows moved', (
      tester,
    ) async {
      final asked = <String>[];
      await onPixelsCard(tester, asked.add);
      await plugIn(tester, asked.add);
      expect(rowsOf(tester).map((row) => row.key), [
        const ValueKey('adb-device-RZCX61HDS1H'),
        const ValueKey('adb-remembered-192.168.14.9:5555'),
      ]);
      await tester.tap(_inCard(again));
      expect(asked, ['192.168.14.9:5555']);
    });
  });

  /// By the owner's word of 2026-09-25: «кнопку "забыть" делаем последней и
  /// жёлтой», and in the same hour «сделай "забыть" красной». Last among the
  /// buttons of a remembered phone — in its card since 2026-10-19 — after the
  /// connect, in the red of the stop beside a
  /// session or a process, and the same red on the iPhone's row, where it
  /// stands alone.
  testWidgets('the bin stands last and in red', (tester) async {
    await pump(
      tester,
      factsWith(
        remembered: [
          RememberedAdbAddress(
            serial: 'RZCX61HDS1H',
            model: 'SM_A556E',
            address: '192.168.14.184:5555',
            rememberedAt: now.subtract(const Duration(hours: 2)),
          ),
        ],
      ),
      ios: IosFacts(devices: const [], remembered: [rememberedIPhone()]),
      onConnectAgain: (_) {},
      onForget: (_) {},
      onForgetIosDevice: (_) {},
    );
    const again = Key('adb-again-192.168.14.184:5555');
    const forget = Key('adb-forget-192.168.14.184:5555');
    const forgetIPhone = Key('ios-forget-$udid');
    Color? colourOf(Key button) => tester
        .widget<AgentMark>(
          find.descendant(
            of: find.byKey(button),
            matching: find.byType(AgentMark),
          ),
        )
        .color;

    final mouse = await pointAt(tester, find.text('SM_A556E'));
    final theme = Theme.of(tester.element(find.byKey(forget)));
    _expectAfter(tester, _inCard(again), _inCard(forget));
    expect(colourOf(forget), theme.colorScheme.error);
    expect(theme.colorScheme.error, isNot(theme.colorScheme.onSurfaceVariant));
    expect(colourOf(again), theme.colorScheme.onSurfaceVariant);

    await mouse.moveTo(tester.getCenter(find.text('iPhone (nashol)')));
    await tester.pumpAndSettle();
    expect(colourOf(forgetIPhone), theme.colorScheme.error);
  });

  /// The owner's word of 2026-11-06: «кнопку копирования имени для flutter
  /// можно убрать. сейчас можно выделить и самому скопировать». No card of a
  /// phone offers a copy: the name `flutter run -d` knows it by stands in the
  /// card's words — the serial on the cable, the UDID of an iPhone, see
  /// `device_card_test.dart` — and the words can be selected.
  testWidgets('no phone offers a copy', (tester) async {
    const away = '00008030-000A1B2C3D4E5F60';
    await pump(
      tester,
      factsWith(devices: [phoneOnCable()]),
      ios: IosFacts(
        devices: [iPhone()],
        remembered: [rememberedIPhone(name: 'iPad', at: away)],
      ),
      onSwitchToWifi: (_) {},
      onForgetIosDevice: (_) {},
    );

    final mouse = await pointAt(tester, find.text('SM_A556E'));
    for (final label in ['SM_A556E', 'iPhone (nashol)', 'iPad']) {
      await mouse.moveTo(tester.getCenter(find.text(label)));
      await tester.pumpAndSettle();
      expect(find.byKey(_card), findsOneWidget, reason: label);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is AgentMark && widget.sign == AgentSign.copy,
        ),
        findsNothing,
        reason: label,
      );
    }
  });

  /// «давай добавим тултипы ко всем кнопкам в рядах», the owner's word of
  /// 2026-10-19: the Wi-Fi sign says where the phone goes. In the card the tooltip's words stand beside
  /// the sign, by his word of the same day — «давай со словом».
  testWidgets('the buttons of a phone say what they do', (tester) async {
    await pump(
      tester,
      factsWith(devices: [phoneOnCable()]),
      onSwitchToWifi: (_) {},
    );
    String? wordOf(Key button) => tester
        .widget<Tooltip>(
          find.descendant(of: _inCard(button), matching: find.byType(Tooltip)),
        )
        .message;
    await pointAt(tester, find.text('SM_A556E'));

    expect(wordOf(const Key('adb-to-wifi-RZCX61HDS1H')), 'Move to Wi-Fi');
  });

  /// The buttons of a phone left its row for its card, beside the side:
  /// `docs/records/2026-10-19-a-card-beside-the-row-design.md`, §4 and §5.
  group('the buttons of a phone in its card', () {
    const away = '00008030-000A1B2C3D4E5F60';

    /// Whether the row wears the ground of a row under the pointer.
    bool lit(WidgetTester tester, String label) {
      final row = find.descendant(
        of: find.byType(CompactBlock),
        matching: find.text(label),
      );
      final ground = Theme.of(tester.element(row)).hoverColor;
      return find
          .ancestor(
            of: row,
            matching: find.byWidgetPredicate(
              (widget) => widget is ColoredBox && widget.color == ground,
            ),
          )
          .evaluate()
          .isNotEmpty;
    }

    testWidgets("a phone's buttons are in its card, not on its row", (
      tester,
    ) async {
      await pump(
        tester,
        factsWith(
          devices: [phoneOnCable()],
          remembered: [
            RememberedAdbAddress(
              serial: 'OTHER',
              model: 'Pixel',
              address: '192.168.14.9:5555',
              rememberedAt: now.subtract(const Duration(minutes: 8)),
            ),
          ],
        ),
        ios: IosFacts(
          devices: [iPhone()],
          remembered: [rememberedIPhone(name: 'iPad', at: away)],
        ),
        onSwitchToWifi: (_) {},
        onConnectAgain: (_) {},
        onForget: (_) {},
        onForgetIosDevice: (_) {},
      );
      // All four kinds of row, each with the buttons it had under the pointer.
      final rows = {
        'SM_A556E': [const Key('adb-to-wifi-RZCX61HDS1H')],
        'Pixel': [
          const Key('adb-again-192.168.14.9:5555'),
          const Key('adb-forget-192.168.14.9:5555'),
        ],
        'iPhone (nashol)': <Key>[],
        'iPad': [const Key('ios-forget-$away')],
      };
      final every = [for (final keys in rows.values) ...keys];
      List<String?> said() => [
        for (final text in tester.widgetList<Text>(
          find.descendant(
            of: find.byType(CompactBlock),
            matching: find.byType(Text),
          ),
        ))
          text.data,
      ];
      final quiet = said();

      final mouse = await pointAt(tester, find.text('SM_A556E'));
      for (final MapEntry(key: label, value: keys) in rows.entries) {
        await mouse.moveTo(tester.getCenter(find.text(label)));
        await tester.pumpAndSettle();
        for (final key in keys) {
          expect(_inCard(key), findsOneWidget, reason: '$key of $label');
        }
        for (final key in every) {
          expect(_onRow(key), findsNothing, reason: '$key on $label');
        }
        // The row under the pointer says what it says without it, and looks
        // hovered: the card is about it.
        expect(said(), quiet, reason: label);
        expect(lit(tester, label), isTrue, reason: label);
        for (final other in rows.keys) {
          if (other != label) expect(lit(tester, other), isFalse);
        }
      }
      // Each button says its word in its tooltip.
      await mouse.moveTo(tester.getCenter(find.text('SM_A556E')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(_card),
          matching: find.byTooltip('Move to Wi-Fi'),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      "while a press is under way the row turns and the card's buttons rest",
      (tester) async {
        AdbPress? pressed;
        final asked = <String>[];
        Future<void> draw() => pump(
          tester,
          factsWith(devices: [phoneOnCable()]),
          underWay: (key) => key == 'RZCX61HDS1H' ? pressed : null,
          onSwitchToWifi: (serial) {
            asked.add(serial);
            pressed = AdbPress.toWifi;
          },
        );
        await draw();
        const toWifi = Key('adb-to-wifi-RZCX61HDS1H');
        const busy = Key('adb-busy-RZCX61HDS1H');

        await pointAt(tester, find.text('SM_A556E'));
        expect(_pressIn(tester, toWifi), isNotNull);
        await tester.tap(_inCard(toWifi));
        await tester.pump();

        // The turning is the row's: it says so with the pointer away too.
        expect(_onRow(busy), findsOneWidget);
        expect(_inCard(busy), findsNothing);
        // The card keeps its buttons, at rest, so a second press does not go
        // after the first.
        expect(_inCard(toWifi), findsOneWidget);
        expect(_pressIn(tester, toWifi), isNull);
        // And it looks it, though each sign brings its own colour.
        expect(_signStrength(tester, toWifi), lessThan(0.5));
        await tester.tap(_inCard(toWifi), warnIfMissed: false);
        await tester.pump();
        expect(asked, ['RZCX61HDS1H']);

        // The answer is in: the turning goes and the buttons wake.
        pressed = null;
        await draw();
        await tester.pump();
        expect(_onRow(busy), findsNothing);
        expect(_pressIn(tester, toWifi), isNotNull);
        expect(_signStrength(tester, toWifi), 1.0);
      },
    );

    testWidgets('the server and problem rows keep their buttons on the row', (
      tester,
    ) async {
      var started = 0;
      final dismissed = <String>[];
      await pump(
        tester,
        factsWith(
          live: false,
          remembered: [
            RememberedAdbAddress(
              serial: 'RZCX61HDS1H',
              model: 'SM_A556E',
              address: '192.168.14.184:5555',
              rememberedAt: now.subtract(const Duration(hours: 2)),
            ),
          ],
        ),
        problems: const {'192.168.14.184:5555': 'Nothing answers there.'},
        onStartServer: () => started += 1,
        onForget: (_) {},
        onDismissProblem: dismissed.add,
      );
      const start = Key('adb-start-server');
      const dismiss = Key('adb-problem-dismiss-192.168.14.184:5555');

      // With the pointer away, as they always stood.
      expect(_onRow(start), findsOneWidget);
      expect(_onRow(dismiss), findsOneWidget);

      // And with the card of the phone open beside them.
      await pointAt(tester, find.text('SM_A556E'));
      expect(_inCard(const Key('adb-forget-192.168.14.184:5555')), findsOne);
      expect(_onRow(start), findsOneWidget);
      expect(_onRow(dismiss), findsOneWidget);
      expect(_inCard(start), findsNothing);
      expect(_inCard(dismiss), findsNothing);

      await tester.tap(_onRow(start));
      await tester.tap(_onRow(dismiss));
      expect(started, 1);
      expect(dismissed, ['192.168.14.184:5555']);
    });
  });

  /// What Xcode says, by the owner's word of 2026-09-26: the row is about
  /// whether the phone can be debugged, not only whether it is on the network.
  group('what Xcode says', () {
    IosDevice said(
      XcodeView? xcode, {
      IosDeviceLink link = IosDeviceLink.network,
    }) => IosDevice(
      udid: udid,
      link: link,
      name: 'iPhone (nashol)',
      xcode: xcode,
    );

    const ready = XcodeView(
      developerModeEnabled: true,
      paired: true,
      reach: IosDeviceLink.network,
    );
    const unconfirmed = XcodeView(
      developerModeEnabled: false,
      paired: true,
      reach: IosDeviceLink.network,
    );

    testWidgets('a ready phone wears its link, as one without Xcode does', (
      tester,
    ) async {
      await pump(tester, factsWith(), ios: IosFacts(devices: [said(ready)]));
      expect(iosSignOn(tester, udid), AgentSign.wifi);

      await pump(tester, factsWith(), ios: IosFacts(devices: [said(null)]));
      expect(iosSignOn(tester, udid), AgentSign.wifi);
    });

    /// In Flutter's order and in the Android row's words.
    testWidgets('a phone Flutter would refuse wears why', (tester) async {
      await pump(
        tester,
        factsWith(),
        ios: IosFacts(devices: [said(unconfirmed)]),
      );
      expect(iosSignOn(tester, udid), AgentSign.warning);

      await pump(
        tester,
        factsWith(),
        ios: IosFacts(
          devices: [
            said(
              const XcodeView(
                developerModeEnabled: false,
                paired: false,
                reach: IosDeviceLink.network,
              ),
            ),
          ],
        ),
      );
      expect(iosSignOn(tester, udid), AgentSign.padlock);
    });

    /// By the owner's word of 2026-10-13, «и давай добавим цвет значкам»: the
    /// agents' colours, in the meanings they have there.
    testWidgets('a sign wears the colour of what it says', (tester) async {
      Color? colourOn(String key) =>
          tester.widget<AgentMark>(find.byKey(Key(key))).color;
      const unpaired = XcodeView(
        developerModeEnabled: false,
        paired: false,
        reach: IosDeviceLink.network,
      );

      await pump(tester, factsWith(), ios: IosFacts(devices: [said(ready)]));
      final theme = Theme.of(tester.element(find.text('iPhone (nashol)')));
      expect(colourOn('ios-sign-$udid'), markMoving(theme.brightness));

      await pump(tester, factsWith(), ios: IosFacts(devices: [said(unpaired)]));
      expect(colourOn('ios-sign-$udid'), markCalling(theme.brightness));

      await pump(
        tester,
        factsWith(),
        ios: IosFacts(devices: [said(unconfirmed)]),
      );
      expect(colourOn('ios-sign-$udid'), theme.colorScheme.error);

      // A link crossed out is the past, in the colours of a session he
      // stopped watching: the sign a step under the dimmed name, its line at
      // the name's own, by the owner's word of 2026-10-14.
      await pump(
        tester,
        factsWith(
          remembered: [
            RememberedAdbAddress(
              serial: 'RZCX61HDS1H',
              model: 'SM_A556E',
              address: '192.168.14.184:5555',
              rememberedAt: now,
            ),
          ],
        ),
      );
      expect(
        colourOn('adb-sign-192.168.14.184:5555'),
        quietedFurther(theme, theme.textTheme.bodySmall)?.color,
      );
      expect(
        tester
            .widget<AgentMark>(
              find.byKey(const Key('adb-sign-192.168.14.184:5555')),
            )
            .accent,
        quieted(theme, theme.textTheme.bodySmall)?.color,
      );
    });

    /// 2026-10-07: lit by CoreDevice while `flutter devices` listed nothing.
    testWidgets('a phone flutter devices does not list wears the error', (
      tester,
    ) async {
      await pump(
        tester,
        factsWith(),
        ios: IosFacts(
          devices: [
            said(
              const XcodeView(
                developerModeEnabled: true,
                paired: true,
                reach: IosDeviceLink.network,
                listed: false,
              ),
            ),
          ],
        ),
      );
      expect(iosSignOn(tester, udid), AgentSign.warning);
    });

    /// Not reachable by Xcode is not a refusal the row can see for certain:
    /// `usbmuxd` lists it, so the row keeps its link and the card says the rest.
    testWidgets('a phone Xcode cannot reach keeps its link', (tester) async {
      await pump(
        tester,
        factsWith(),
        ios: IosFacts(
          devices: [
            said(
              const XcodeView(developerModeEnabled: true, paired: true),
              link: IosDeviceLink.usb,
            ),
          ],
        ),
      );

      expect(iosSignOn(tester, udid), AgentSign.plug);
    });

    testWidgets('prepare is offered on a phone it can help', (tester) async {
      final prepared = <String>[];
      await pump(
        tester,
        factsWith(),
        ios: IosFacts(devices: [said(unconfirmed)]),
        onPrepareIosDevice: prepared.add,
      );
      await pointAt(tester, find.text('iPhone (nashol)'));

      final prepare = find.byKey(const Key('ios-prepare-$udid'));
      expect(prepare, findsOneWidget);
      await tester.tap(prepare);
      expect(prepared, [udid]);
    });

    for (final (why, xcode) in [
      ('without Xcode', null),
      ('on a ready phone', ready),
      (
        'on a phone Xcode cannot reach',
        const XcodeView(developerModeEnabled: false, paired: true),
      ),
      (
        'on an unpaired phone',
        const XcodeView(
          developerModeEnabled: false,
          paired: false,
          reach: IosDeviceLink.network,
        ),
      ),
    ]) {
      testWidgets('prepare is not offered $why', (tester) async {
        await pump(
          tester,
          factsWith(),
          ios: IosFacts(devices: [said(xcode)]),
          onPrepareIosDevice: (_) => fail('nothing to prepare'),
        );
        await pointAt(tester, find.text('iPhone (nashol)'));

        expect(find.byKey(const Key('ios-prepare-$udid')), findsNothing);
        expect(find.byKey(_card), findsOneWidget);
      });
    }

    const unpaired = XcodeView(
      developerModeEnabled: false,
      paired: false,
      reach: IosDeviceLink.usb,
    );

    /// By the owner's word of 2026-10-05 — «а как спарить? из приложения не
    /// можем это сделать?». Where prepare stands on the phone it can help,
    /// and never beside it: a phone is unpaired or unconfirmed, not both.
    testWidgets('pair is offered on an unpaired phone', (tester) async {
      final paired = <String>[];
      await pump(
        tester,
        factsWith(),
        ios: IosFacts(devices: [said(unpaired, link: IosDeviceLink.usb)]),
        onPairIosDevice: paired.add,
        onPrepareIosDevice: (_) => fail('nothing to prepare'),
      );
      await pointAt(tester, find.text('iPhone (nashol)'));

      final pair = find.byKey(const Key('ios-pair-$udid'));
      expect(pair, findsOneWidget);
      expect(find.byKey(const Key('ios-prepare-$udid')), findsNothing);
      await tester.tap(pair);
      expect(paired, [udid]);
    });

    for (final (why, xcode) in [
      ('without Xcode', null),
      ('on a ready phone', ready),
      ('on a paired phone to prepare', unconfirmed),
      (
        'on an unpaired phone Xcode cannot reach',
        const XcodeView(developerModeEnabled: false, paired: false),
      ),
    ]) {
      testWidgets('pair is not offered $why', (tester) async {
        await pump(
          tester,
          factsWith(),
          ios: IosFacts(devices: [said(xcode)]),
          onPairIosDevice: (_) => fail('nothing to pair'),
        );
        await pointAt(tester, find.text('iPhone (nashol)'));

        expect(find.byKey(const Key('ios-pair-$udid')), findsNothing);
        expect(find.byKey(_card), findsOneWidget);
      });
    }

    testWidgets('pairing turns and says where to look', (tester) async {
      await pump(
        tester,
        factsWith(),
        ios: IosFacts(devices: [said(unpaired, link: IosDeviceLink.usb)]),
        underWay: (key) => key == iosRowKey(udid) ? AdbPress.pair : null,
        onPairIosDevice: (_) => fail('the button should be gone'),
      );
      await pointAt(tester, find.text('iPhone (nashol)'), turning: true);

      expect(_pressIn(tester, const Key('ios-pair-$udid')), isNull);
      expect(_onRow(const Key('ios-pair-$udid')), findsNothing);
      expect(_onRow(Key('adb-busy-${iosRowKey(udid)}')), findsOneWidget);
      expect(rowsOf(tester).map((row) => row.label), [
        'iPhone (nashol)',
        'Pairing — the phone may ask whether to trust this Mac',
      ]);
    });

    testWidgets('preparing turns and says so under its row', (tester) async {
      await pump(
        tester,
        factsWith(),
        ios: IosFacts(devices: [said(unconfirmed)]),
        underWay: (key) => key == iosRowKey(udid) ? AdbPress.prepare : null,
        onPrepareIosDevice: (_) => fail('the button should be gone'),
      );
      await pointAt(tester, find.text('iPhone (nashol)'), turning: true);

      expect(_pressIn(tester, const Key('ios-prepare-$udid')), isNull);
      expect(_onRow(const Key('ios-prepare-$udid')), findsNothing);
      expect(_onRow(Key('adb-busy-${iosRowKey(udid)}')), findsOneWidget);
      expect(rowsOf(tester).map((row) => row.label), [
        'iPhone (nashol)',
        'Preparing for debugging',
      ]);
    });
  });

  /// The phones agent sessions or the owner hold, by the owner-facing half of
  /// `docs/records/2026-11-04-device-lease-design.md`, «Панель»: a lock and the
  /// time on the row, and in the card the press that frees or takes it.
  group('leases', () {
    /// 23:10 today on the clock of whoever runs the case, as the row prints
    /// it: a lease that ends on another day is printed with the day.
    final today = DateTime.now();
    final at2310 = DateTime(today.year, today.month, today.day, 23, 10).toUtc();

    DeviceLease heldBy(
      LeaseHolderView holder, {
      String device = 'RZCX61HDS1H',
      String platform = 'android',
    }) => DeviceLease(
      device: device,
      platform: platform,
      holder: holder,
      until: at2310,
    );

    const session = SessionHolder(
      vendor: 'codex',
      name: 'TT-2356 team_logger',
      live: true,
    );

    AgentMark? leaseSign(WidgetTester tester, String rowKey) {
      final finder = find.byKey(Key('lease-sign-$rowKey'));
      return finder.evaluate().isEmpty
          ? null
          : tester.widget<AgentMark>(finder);
    }

    RememberedAdbAddress rememberedPhone() => RememberedAdbAddress(
      serial: 'RZCX61HDS1H',
      model: 'SM_A556E',
      address: '192.168.14.184:5555',
      rememberedAt: now.subtract(const Duration(hours: 2)),
    );

    testWidgets('a held phone shows a lock and the time', (tester) async {
      await pump(
        tester,
        factsWith(
          devices: [
            phoneOnCable(),
            const AdbDevice(
              serial: 'FREE',
              state: AdbDeviceState.device,
              link: AdbDeviceLink.usb,
              model: 'Pixel',
            ),
          ],
        ),
        leases: {'RZCX61HDS1H': heldBy(session)},
      );

      expect(leaseSign(tester, 'RZCX61HDS1H')!.sign, AgentSign.padlockSolid);
      expect(find.text('until 23:10'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('adb-device-RZCX61HDS1H')),
          matching: find.text('until 23:10'),
        ),
        findsOneWidget,
      );
      // How it is reached still stands in the mark column.
      expect(signOn(tester, 'RZCX61HDS1H'), AgentSign.plug);
      expect(leaseSign(tester, 'FREE'), isNull);
    });

    /// The helper keeps a lease under the phone's own serial; the row on the
    /// network goes by the address, and is the same phone all the same.
    testWidgets('the cable and the Wi-Fi of one phone show one lease', (
      tester,
    ) async {
      await pump(
        tester,
        factsWith(devices: [phoneOnCable(), phoneOnWifi()]),
        leases: {'RZCX61HDS1H': heldBy(session)},
      );

      expect(leaseSign(tester, 'RZCX61HDS1H'), isNotNull);
      expect(leaseSign(tester, '192.168.14.184:5555'), isNotNull);
      expect(find.text('until 23:10'), findsNWidgets(2));
    });

    /// The helper keeps an emulator's lease under its AVD; the row goes by
    /// the port, and finds the lease all the same.
    testWidgets('an emulator shows the lease kept under its AVD', (
      tester,
    ) async {
      await pump(
        tester,
        factsWith(devices: [emulator()]),
        leases: {'Medium_Phone_API_36.1': heldBy(session)},
      );

      expect(leaseSign(tester, 'emulator-5554'), isNotNull);
      expect(find.text('until 23:10'), findsOneWidget);
    });

    /// A lease that ends on another day says which: «until 1:10» after
    /// midnight read as an hour already past.
    testWidgets('a lease that ends on another day shows its day', (
      tester,
    ) async {
      final tomorrow = at2310.add(const Duration(days: 1));
      await pump(
        tester,
        factsWith(devices: [phoneOnCable()]),
        leases: {
          'RZCX61HDS1H': DeviceLease(
            device: 'RZCX61HDS1H',
            platform: 'android',
            holder: session,
            until: tomorrow,
          ),
        },
      );

      final day = DateFormat.MMMd('en').format(tomorrow.toLocal());
      expect(find.text('until $day 23:10'), findsOneWidget);
    });

    /// A phone off its cable with no address remembered, or an iPhone the
    /// helper was told to forget, left every list and took its lock with it:
    /// the lease stood and could not be seen or released — the review of the
    /// lease's panel on 2026-11-05. Its row stands while the lease does.
    group('a leased phone no list has', () {
      const ios = '00008120-000A1B2C3D4E5F60';

      testWidgets('keeps a row of its lease', (tester) async {
        await pump(
          tester,
          factsWith(),
          leases: {'RZCX61HDS1H': heldBy(session)},
        );

        final row = rowKeyed(tester, 'adb-leased-RZCX61HDS1H');
        expect(row.label, 'RZCX61HDS1H');
        expect(row.dimmed, isTrue);
        expect(
          signOn(tester, leasedRowKey('RZCX61HDS1H')),
          AgentSign.plugCrossed,
        );
        expect(leaseSign(tester, leasedRowKey('RZCX61HDS1H')), isNotNull);
        expect(find.text('until 23:10'), findsOneWidget);
        expect(find.text('No devices'), findsNothing);
      });

      /// Nobody holds it, and sessions wait for it or another (task 549):
      /// the row says it is not there, and there is nothing to press.
      testWidgets('keeps a row while it is waited for', (tester) async {
        DeviceQueue queue(String device, {required bool off}) => DeviceQueue(
          device: device,
          title: 'the $device',
          platform: 'ios',
          off: off,
          waiting: [LeaseWaiterView(holder: session, until: at2310)],
        );
        await pump(
          tester,
          const AdbFacts(
            server: AdbServerState(live: true, version: 41),
            devices: [],
            remembered: [],
            avds: ['Pixel_4', 'Pixel_9'],
          ),
          queues: {
            for (final (device, off) in [
              (ios, false),
              ('SEVENTEEN', true),
              ('Pixel_4', true),
            ])
              device: queue(device, off: off),
          },
          onTakeLease: (_, _) {},
          cardStays: true,
        );
        expect(rowKeyed(tester, 'adb-leased-$ios').label, 'the $ios');
        expect(signOn(tester, leasedRowKey(ios)), AgentSign.plugCrossed);
        expect(signOn(tester, leasedRowKey('SEVENTEEN')), AgentSign.emulator);
        expect(leaseSign(tester, leasedRowKey(ios)), isNull);
        // The closed emulator has a row of its own; the other one none.
        expect(find.text('Pixel 4'), findsOneWidget);
        expect(find.text('Pixel 9'), findsNothing);
        expect(find.byKey(const ValueKey('adb-leased-Pixel_4')), findsNothing);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(
          tester.getCenter(find.byKey(const ValueKey('adb-leased-$ios'))),
        );
        await tester.pump();
        expect(find.byKey(const Key('lease-take-$ios')), findsNothing);
      });

      /// On 2026-11-18 a stalled helper left the window with the lease of the
      /// simulator «HisBible bench» and no list of simulators, and the row
      /// said only its UDID. The lease carries the name the helper last
      /// listed the phone by.
      testWidgets('is named by the name its lease gives', (tester) async {
        const simulator = 'FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA';
        await pump(
          tester,
          factsWith(),
          leases: {
            simulator: DeviceLease(
              device: simulator,
              title: 'HisBible bench',
              platform: 'ios',
              holder: session,
              until: at2310,
            ),
          },
        );

        expect(
          rowKeyed(tester, 'adb-leased-$simulator').label,
          'HisBible bench',
        );
      });

      /// Two leased phones of one name are told apart by their identities,
      /// by the rule of the whole block.
      testWidgets('of one name with another is told apart by its identity', (
        tester,
      ) async {
        DeviceLease named(String device) => DeviceLease(
          device: device,
          title: 'iPhone 17',
          platform: 'ios',
          holder: session,
          until: at2310,
        );
        await pump(
          tester,
          factsWith(),
          leases: {'A-1': named('A-1'), 'B-2': named('B-2')},
        );

        expect(rowKeyed(tester, 'adb-leased-A-1').label, 'iPhone 17 · A-1');
        expect(rowKeyed(tester, 'adb-leased-B-2').label, 'iPhone 17 · B-2');
      });

      testWidgets('has none where a list has the phone', (tester) async {
        await pump(
          tester,
          factsWith(remembered: [rememberedPhone()]),
          ios: IosFacts(devices: const [], remembered: [rememberedIPhone()]),
          leases: {
            'RZCX61HDS1H': heldBy(session),
            udid: heldBy(session, device: udid, platform: 'ios'),
          },
        );

        expect(
          rowsOf(tester).where((row) => '${row.key}'.contains('adb-leased-')),
          isEmpty,
        );
        expect(find.text('until 23:10'), findsNWidgets(2));
      });

      testWidgets('offers only Release in its card', (tester) async {
        final dropped = <(String, String)>[];
        final taken = <(String, String)>[];
        await pump(
          tester,
          factsWith(),
          leases: {'RZCX61HDS1H': heldBy(session)},
          onDropLease: (device, row) => dropped.add((device, row)),
          onTakeLease: (device, row) => taken.add((device, row)),
        );
        await pointAt(tester, find.text('RZCX61HDS1H'));

        await tester.tap(_inCard(const Key('lease-drop-RZCX61HDS1H')));
        expect(dropped, [('RZCX61HDS1H', leasedRowKey('RZCX61HDS1H'))]);
        expect(_inCard(const Key('lease-take-RZCX61HDS1H')), findsNothing);
      });

      testWidgets('wears the sign of its platform', (tester) async {
        await pump(
          tester,
          factsWith(devices: [phoneOnCable()]),
          leases: {ios: heldBy(session, device: ios, platform: 'ios')},
        );

        expect(
          tester
              .widget<PlatformMark>(
                find.byKey(Key('platform-${leasedRowKey(ios)}')),
              )
              .platform,
          DevicePlatform.apple,
        );
      });

      /// The cable comes out under the pointer: the phone's row goes, and the
      /// row of its lease stands at once — the one lease, once.
      testWidgets('stands at once when its phone goes under the pointer', (
        tester,
      ) async {
        await pump(
          tester,
          factsWith(devices: [phoneOnCable()]),
          leases: {'RZCX61HDS1H': heldBy(session)},
        );
        await pointAt(tester, find.text('SM_A556E'));

        await pump(
          tester,
          factsWith(),
          leases: {'RZCX61HDS1H': heldBy(session)},
        );
        expect(
          find.byKey(const ValueKey('adb-device-RZCX61HDS1H')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('adb-leased-RZCX61HDS1H')),
          findsOneWidget,
        );
        expect(find.text('until 23:10'), findsOneWidget);
      });

      /// Released under the pointer: the row goes at once.
      testWidgets('goes under the pointer once released', (tester) async {
        await pump(
          tester,
          factsWith(),
          leases: {'RZCX61HDS1H': heldBy(session)},
        );
        await pointAt(tester, find.text('RZCX61HDS1H'));

        await pump(tester, factsWith());
        expect(find.text('RZCX61HDS1H'), findsNothing);
      });
    });

    /// A closed emulator left adb's list and took its lock with it: the
    /// lease stood and could not be seen or released. Its row stays while it
    /// is leased, and only then — see
    /// `docs/records/2026-11-05-emulator-window-design.md`.
    group('a stopped emulator', () {
      const medium = 'Medium_Phone_API_36.1';
      final stopped = AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [],
        remembered: const [],
        avds: const [medium, 'Pixel_4'],
      );

      testWidgets('keeps its row while it is leased', (tester) async {
        await pump(
          tester,
          stopped,
          leases: {medium: heldBy(const OwnerHolder(), device: medium)},
        );

        final row = rowKeyed(tester, 'adb-stopped-$medium');
        expect(row.label, 'Medium Phone API 36.1');
        expect(row.dimmed, isTrue);
        expect(signOn(tester, avdRowKey(medium)), AgentSign.emulator);
        expect(leaseSign(tester, avdRowKey(medium)), isNotNull);
        expect(find.text('Pixel 4'), findsNothing);
      });

      testWidgets('offers Start and Release in its card', (tester) async {
        final shown = <(String, String)>[];
        final dropped = <(String, String)>[];
        await pump(
          tester,
          stopped,
          leases: {medium: heldBy(const OwnerHolder(), device: medium)},
          onShowEmulator: (avd, row) => shown.add((avd, row)),
          onDropLease: (device, row) => dropped.add((device, row)),
        );
        await pointAt(tester, find.text('Medium Phone API 36.1'));

        expect(_inCard(const Key('emulator-show-$medium')), findsNothing);
        await tester.tap(_inCard(const Key('emulator-start-$medium')));
        expect(shown, [(medium, avdRowKey(medium))]);
        await tester.tap(_inCard(const Key('lease-drop-$medium')));
        expect(dropped, [(medium, avdRowKey(medium))]);
      });

      /// The owner's word of 2026-11-06: an emulator he keeps at hand stays
      /// in the list once closed, when he pins it — and only then.
      testWidgets('keeps its row while it is pinned, the pin at its edge', (
        tester,
      ) async {
        await pump(tester, stopped, pinned: const {medium});

        final row = rowKeyed(tester, 'adb-stopped-$medium');
        expect(row.dimmed, isTrue);
        expect(find.byKey(Key('pin-${avdRowKey(medium)}')), findsOneWidget);
        expect(leaseSign(tester, avdRowKey(medium)), isNull);
        expect(find.text('Pixel 4'), findsNothing);
      });

      testWidgets('offers no Take', (tester) async {
        await pump(
          tester,
          stopped,
          pinned: const {medium},
          onShowEmulator: (_, _) {},
          onTakeLease: (_, _) => fail('the helper leases no such emulator'),
        );
        await pointAt(tester, find.text('Medium Phone API 36.1'));

        expect(_inCard(const Key('emulator-start-$medium')), findsOneWidget);
        expect(_inCard(const Key('lease-take-$medium')), findsNothing);
      });

      testWidgets('a pinned one that is leased shows its lock', (tester) async {
        await pump(
          tester,
          stopped,
          pinned: const {medium},
          leases: {medium: heldBy(const OwnerHolder(), device: medium)},
        );

        expect(leaseSign(tester, avdRowKey(medium)), isNotNull);
        expect(find.byKey(Key('pin-${avdRowKey(medium)}')), findsNothing);
      });

      testWidgets('lets go of its pin from its card', (tester) async {
        final pins = <(String, bool)>[];
        await pump(
          tester,
          stopped,
          pinned: const {medium},
          onShowEmulator: (_, _) {},
          onSetDevicePin: (device, {required pinned}) =>
              pins.add((device, pinned)),
        );
        await pointAt(tester, find.text('Medium Phone API 36.1'));

        expect(_inCard(const Key('emulator-start-$medium')), findsOneWidget);
        expect(_inCard(const Key('device-pin-$medium')), findsNothing);
        await tester.tap(_inCard(const Key('device-unpin-$medium')));
        expect(pins, [(medium, false)]);
      });

      testWidgets('says it is starting under its row', (tester) async {
        await pump(
          tester,
          stopped,
          leases: {medium: heldBy(const OwnerHolder(), device: medium)},
          underWay: (key) =>
              key == avdRowKey(medium) ? AdbPress.startEmulator : null,
        );

        expect(
          find.text('Starting the emulator — it takes up to a minute'),
          findsOneWidget,
        );
      });
    });

    /// An iOS simulator is leased like a phone since 2026-11-06, under its
    /// UDID: a booted one stands beside the iPhones, a stopped one only while
    /// it is leased or pinned — the owner's «Запущенные и арендованные». See
    /// `docs/records/2026-11-06-simulator-lease-design.md`.
    group('a simulator', () {
      const bench = 'FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA';
      const seventeen = 'SEVENTEEN';
      final simulators = IosFacts(
        devices: [iPhone()],
        simulators: const [
          IosSimulator(
            udid: bench,
            name: 'HisBible bench',
            systemVersion: '26.5',
            booted: true,
          ),
          IosSimulator(
            udid: seventeen,
            name: 'iPhone 17',
            systemVersion: '26.5',
            booted: false,
          ),
        ],
      );
      final none = AdbFacts(
        server: const AdbServerState(live: true, version: 41),
        devices: const [],
        remembered: const [],
      );

      testWidgets('a booted one stands under the iPhones', (tester) async {
        await pump(tester, none, ios: simulators);

        final keys = [for (final row in rowsOf(tester)) row.key];
        expect(keys, [
          const ValueKey('ios-device-$udid'),
          const ValueKey('ios-simulator-$bench'),
        ]);
        final row = rowKeyed(tester, 'ios-simulator-$bench');
        expect(row.label, 'HisBible bench');
        expect(row.dimmed, isFalse);
        expect(iosSignOn(tester, simulatorRowKey(bench)), AgentSign.emulator);
        expect(find.text('iPhone 17'), findsNothing);
      });

      testWidgets('a stopped one keeps its row while it is leased', (
        tester,
      ) async {
        await pump(
          tester,
          none,
          ios: simulators,
          leases: {
            seventeen: heldBy(session, device: seventeen, platform: 'ios'),
          },
        );

        final row = rowKeyed(tester, 'ios-simulator-$seventeen');
        expect(row.label, 'iPhone 17');
        expect(row.dimmed, isTrue);
        expect(leaseSign(tester, simulatorRowKey(seventeen)), isNotNull);
        expect(
          iosSignOn(tester, simulatorRowKey(seventeen)),
          AgentSign.emulator,
        );
      });

      testWidgets('a stopped one keeps its row while it is pinned', (
        tester,
      ) async {
        await pump(tester, none, ios: simulators, pinned: const {seventeen});

        expect(rowKeyed(tester, 'ios-simulator-$seventeen').dimmed, isTrue);
        expect(
          find.byKey(Key('pin-${simulatorRowKey(seventeen)}')),
          findsOneWidget,
        );
      });

      testWidgets('a press on a booted one shows it', (tester) async {
        final shown = <(String, String)>[];
        await pump(
          tester,
          none,
          ios: simulators,
          onShowSimulator: (udid, row) => shown.add((udid, row)),
        );

        await tester.tap(find.byKey(const ValueKey('ios-simulator-$bench')));
        expect(shown, [(bench, simulatorRowKey(bench))]);
      });

      testWidgets('a booted one offers its pin and the lease', (tester) async {
        final taken = <(String, String)>[];
        final pins = <(String, bool)>[];
        await pump(
          tester,
          none,
          ios: simulators,
          onShowSimulator: (_, _) {},
          onTakeLease: (device, row) => taken.add((device, row)),
          onSetDevicePin: (device, {required pinned}) =>
              pins.add((device, pinned)),
        );
        await pointAt(tester, find.text('HisBible bench'));

        expect(_inCard(const Key('simulator-start-$bench')), findsNothing);
        await tester.tap(_inCard(const Key('device-pin-$bench')));
        expect(pins, [(bench, true)]);
        await tester.tap(_inCard(const Key('lease-take-$bench')));
        expect(taken, [(bench, simulatorRowKey(bench))]);
      });

      testWidgets('a stopped one offers Start, its pin and Release', (
        tester,
      ) async {
        final shown = <(String, String)>[];
        final dropped = <(String, String)>[];
        final pins = <(String, bool)>[];
        await pump(
          tester,
          none,
          ios: simulators,
          pinned: const {seventeen},
          leases: {
            seventeen: heldBy(
              const OwnerHolder(),
              device: seventeen,
              platform: 'ios',
            ),
          },
          onShowSimulator: (udid, row) => shown.add((udid, row)),
          onDropLease: (device, row) => dropped.add((device, row)),
          onSetDevicePin: (device, {required pinned}) =>
              pins.add((device, pinned)),
        );
        await pointAt(tester, find.text('iPhone 17'));

        await tester.tap(_inCard(const Key('simulator-start-$seventeen')));
        expect(shown, [(seventeen, simulatorRowKey(seventeen))]);
        await tester.tap(_inCard(const Key('device-unpin-$seventeen')));
        expect(pins, [(seventeen, false)]);
        await tester.tap(_inCard(const Key('lease-drop-$seventeen')));
        expect(dropped, [(seventeen, simulatorRowKey(seventeen))]);
      });

      /// The helper leases nothing that does not run: a take would only be
      /// refused.
      for (final (how, pinned, waited) in const [
        ('pinned', {seventeen}, false),
        ('waited for', <String>{}, true),
      ]) {
        testWidgets('a stopped one $how offers no Take', (tester) async {
          await pump(
            tester,
            none,
            ios: simulators,
            pinned: pinned,
            queues: {
              if (waited)
                seventeen: DeviceQueue(
                  device: seventeen,
                  title: 'iPhone 17',
                  platform: 'ios',
                  off: true,
                  waiting: [
                    LeaseWaiterView(
                      holder: const SessionHolder(vendor: 'claude', live: true),
                      until: DateTime.utc(2026, 12, 28, 20),
                    ),
                  ],
                ),
            },
            onShowSimulator: (_, _) {},
            onTakeLease: (_, _) => fail('the helper leases no such simulator'),
          );
          await pointAt(tester, find.text('iPhone 17'));

          expect(
            _inCard(const Key('simulator-start-$seventeen')),
            findsOneWidget,
          );
          expect(_inCard(const Key('lease-take-$seventeen')), findsNothing);
        });
      }

      testWidgets('says it is starting under its row', (tester) async {
        await pump(
          tester,
          none,
          ios: simulators,
          pinned: const {seventeen},
          underWay: (key) => key == simulatorRowKey(seventeen)
              ? AdbPress.startSimulator
              : null,
        );

        expect(find.text('Starting the simulator'), findsOneWidget);
      });

      /// Booted, and its window open, well before the helper lists it so:
      /// on 2026-11-06 the owner pressed the row meanwhile and nothing came,
      /// «в это время нажатие на ряд не показывало симулятор».
      testWidgets('a press on one starting shows it', (tester) async {
        final shown = <(String, String)>[];
        await pump(
          tester,
          none,
          ios: simulators,
          pinned: const {seventeen},
          underWay: (key) => key == simulatorRowKey(seventeen)
              ? AdbPress.startSimulator
              : null,
          onShowSimulator: (udid, row) => shown.add((udid, row)),
        );

        await tester.tap(
          find.byKey(const ValueKey('ios-simulator-$seventeen')),
        );
        expect(shown, [(seventeen, simulatorRowKey(seventeen))]);
      });
    });

    /// The pin is offered on a running emulator too: he pins what he has
    /// open, before he closes it.
    testWidgets('a running emulator can be pinned from its card', (
      tester,
    ) async {
      final pins = <(String, bool)>[];
      await pump(
        tester,
        factsWith(devices: [emulator(window: true)]),
        onSetDevicePin: (device, {required pinned}) =>
            pins.add((device, pinned)),
      );
      await pointAt(tester, find.text('Medium Phone API 36.1'));

      expect(
        _inCard(const Key('device-unpin-Medium_Phone_API_36.1')),
        findsNothing,
      );
      await tester.tap(_inCard(const Key('device-pin-Medium_Phone_API_36.1')));
      expect(pins, [('Medium_Phone_API_36.1', true)]);
      expect(
        find.byKey(const Key('pin-emulator-5554')),
        findsNothing,
        reason: 'a running row says nothing of its pin at its edge',
      );
    });

    /// The owner's word of 2026-11-06: «показывай эмулятор просто по нажатию
    /// на ряд, а кнопку убери». A press on the row of a running emulator
    /// brings its window forward; one started with `-no-window` has none to
    /// bring, and its row takes no press.
    testWidgets('a press on a running emulator shows its window', (
      tester,
    ) async {
      final shown = <(String, String)>[];
      await pump(
        tester,
        factsWith(devices: [emulator(window: true)]),
        onShowEmulator: (avd, row) => shown.add((avd, row)),
      );

      await tester.tap(find.byKey(const ValueKey('adb-device-emulator-5554')));
      expect(shown, [('Medium_Phone_API_36.1', 'emulator-5554')]);

      await pointAt(tester, find.text('Medium Phone API 36.1'));
      expect(
        _inCard(const Key('emulator-show-Medium_Phone_API_36.1')),
        findsNothing,
        reason: 'the row is the button now',
      );
      expect(
        _inCard(const Key('emulator-start-Medium_Phone_API_36.1')),
        findsNothing,
      );
    });

    testWidgets('a headless emulator\'s row takes no press', (tester) async {
      final shown = <(String, String)>[];
      await pump(
        tester,
        factsWith(devices: [emulator(window: false)]),
        onShowEmulator: (avd, row) => shown.add((avd, row)),
      );

      final row = rowKeyed(tester, 'adb-device-emulator-5554');
      expect(row.onTap, isNull);
    });

    /// And the address the helper remembers for it, which keeps the serial
    /// the cable saw; and an iPhone, by its UDID.
    testWidgets('a remembered phone and an iPhone show theirs', (tester) async {
      await pump(
        tester,
        factsWith(remembered: [rememberedPhone()]),
        ios: IosFacts(devices: [iPhone()], remembered: const []),
        leases: {
          'RZCX61HDS1H': heldBy(session),
          udid: heldBy(const OwnerHolder(), device: udid, platform: 'ios'),
        },
      );

      expect(leaseSign(tester, '192.168.14.184:5555'), isNotNull);
      expect(leaseSign(tester, iosRowKey(udid)), isNotNull);
    });

    testWidgets("the owner's lock reads apart from an agent's", (tester) async {
      await pump(
        tester,
        factsWith(devices: [phoneOnCable()]),
        ios: IosFacts(devices: [iPhone()], remembered: const []),
        leases: {
          'RZCX61HDS1H': heldBy(session),
          udid: heldBy(const OwnerHolder(), device: udid, platform: 'ios'),
        },
      );
      final theme = Theme.of(tester.element(find.byType(DevicesBlock)));

      final agents = leaseSign(tester, 'RZCX61HDS1H')!.color;
      final owners = leaseSign(tester, iosRowKey(udid))!.color;
      // An agent's lock wears the colour of a session's name.
      expect(agents, sessionColour(theme));
      expect(owners, headingByTheOwner(theme.brightness));
      expect(agents, isNot(owners));
    });

    /// By the phone's identity, which is what the helper keeps the lease
    /// under — not the address the row on the network goes by. That address
    /// is the name the press waits under, as the row's other presses do.
    testWidgets('Release calls dropDeviceLease with the key', (tester) async {
      final dropped = <(String, String)>[];
      await pump(
        tester,
        factsWith(devices: [phoneOnWifi()]),
        leases: {'RZCX61HDS1H': heldBy(session)},
        onTakeLease: (_, _) => fail('the phone is held'),
        onDropLease: (device, row) => dropped.add((device, row)),
        onDisconnect: (_) {},
      );
      await pointAt(tester, find.text('SM_A556E'));

      expect(_inCard(const Key('lease-take-RZCX61HDS1H')), findsNothing);
      await tester.tap(_inCard(const Key('lease-drop-RZCX61HDS1H')));
      expect(dropped, [('RZCX61HDS1H', '192.168.14.184:5555')]);
    });

    /// A live session's phone is taken back three ways: now, or after the
    /// session finished, for the owner or for the next in line. See
    /// `docs/records/2026-11-06-lease-handover-design.md`.
    testWidgets("a live session's phone offers three ways to take it back", (
      tester,
    ) async {
      final seized = <(String, String)>[];
      final handed = <(String, String, HandoverTarget)>[];
      await pump(
        tester,
        factsWith(devices: [phoneOnWifi()]),
        leases: {'RZCX61HDS1H': heldBy(session)},
        onTakeLease: (_, _) => fail('the phone is held'),
        onDropLease: (_, _) => fail('a live session is not dropped at once'),
        onSeizeLease: (device, row) => seized.add((device, row)),
        onHandOverLease: (device, row, to) => handed.add((device, row, to)),
        onDisconnect: (_) {},
      );
      await pointAt(tester, find.text('SM_A556E'));

      expect(_inCard(const Key('lease-drop-RZCX61HDS1H')), findsNothing);
      expect(
        tester
            .widget<AgentMark>(
              find.descendant(
                of: _inCard(const Key('lease-hand-over-RZCX61HDS1H')),
                matching: find.byType(AgentMark),
              ),
            )
            .sign,
        AgentSign.hourglass,
      );
      await tester.tap(_inCard(const Key('lease-seize-RZCX61HDS1H')));
      await tester.tap(_inCard(const Key('lease-hand-over-RZCX61HDS1H')));
      await tester.tap(_inCard(const Key('lease-release-after-RZCX61HDS1H')));
      const row = '192.168.14.184:5555';
      expect(seized, [('RZCX61HDS1H', row)]);
      expect(handed, [
        ('RZCX61HDS1H', row, HandoverTarget.owner),
        ('RZCX61HDS1H', row, HandoverTarget.queue),
      ]);
    });

    /// While the session finishes, the owner may still change his mind and
    /// take the phone now; nothing else is left to press.
    testWidgets('a hand-over under way leaves only take now', (tester) async {
      await pump(
        tester,
        factsWith(devices: [phoneOnWifi()]),
        leases: {
          'RZCX61HDS1H': DeviceLease(
            device: 'RZCX61HDS1H',
            platform: 'android',
            holder: session,
            until: at2310,
            handover: LeaseHandoverView(
              to: HandoverTarget.queue,
              until: at2310,
            ),
          ),
        },
        onDropLease: (_, _) {},
        onSeizeLease: (_, _) {},
        onHandOverLease: (_, _, _) {},
        onDisconnect: (_) {},
      );
      await pointAt(tester, find.text('SM_A556E'));

      expect(_inCard(const Key('lease-seize-RZCX61HDS1H')), findsOneWidget);
      expect(_inCard(const Key('lease-hand-over-RZCX61HDS1H')), findsNothing);
      expect(
        _inCard(const Key('lease-release-after-RZCX61HDS1H')),
        findsNothing,
      );
      expect(_inCard(const Key('lease-drop-RZCX61HDS1H')), findsNothing);
    });

    /// Nobody is left to finish: an ended session's lease is released at
    /// once, as the owner's own is.
    testWidgets("an ended session's phone is released at once", (tester) async {
      await pump(
        tester,
        factsWith(devices: [phoneOnWifi()]),
        leases: {
          'RZCX61HDS1H': heldBy(
            const SessionHolder(vendor: 'codex', live: false),
          ),
        },
        onDropLease: (_, _) {},
        onSeizeLease: (_, _) => fail('nobody to take it from'),
        onHandOverLease: (_, _, _) => fail('nobody to finish'),
        onDisconnect: (_) {},
      );
      await pointAt(tester, find.text('SM_A556E'));

      expect(_inCard(const Key('lease-drop-RZCX61HDS1H')), findsOneWidget);
      expect(_inCard(const Key('lease-seize-RZCX61HDS1H')), findsNothing);
      expect(_inCard(const Key('lease-hand-over-RZCX61HDS1H')), findsNothing);
    });

    testWidgets('Take on a free phone, Release on his own', (tester) async {
      final taken = <(String, String)>[];
      final dropped = <(String, String)>[];
      await pump(
        tester,
        factsWith(devices: [phoneOnCable()]),
        ios: IosFacts(devices: [iPhone()], remembered: const []),
        leases: {'RZCX61HDS1H': heldBy(const OwnerHolder())},
        onTakeLease: (device, row) => taken.add((device, row)),
        onDropLease: (device, row) => dropped.add((device, row)),
      );

      final mouse = await pointAt(tester, find.text('iPhone (nashol)'));
      expect(_inCard(const Key('lease-drop-$udid')), findsNothing);
      await tester.tap(_inCard(const Key('lease-take-$udid')));
      expect(taken, [(udid, iosRowKey(udid))]);

      // A second press on his own lock gives the phone back.
      await mouse.moveTo(tester.getCenter(find.text('SM_A556E')));
      await tester.pumpAndSettle();
      expect(_inCard(const Key('lease-take-RZCX61HDS1H')), findsNothing);
      await tester.tap(_inCard(const Key('lease-drop-RZCX61HDS1H')));
      expect(dropped, [('RZCX61HDS1H', 'RZCX61HDS1H')]);
      expect(taken, [(udid, iosRowKey(udid))]);
    });

    /// By the coordinator's ruling of 2026-11-05: after every press of the
    /// row's own kind and before the bin, which stays last; last on a card with
    /// no bin.
    testWidgets('the lease press stands after the row\'s own, before the bin', (
      tester,
    ) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      Future<void> cardOf(String name) async {
        await mouse.moveTo(tester.getCenter(find.text(name)));
        await tester.pumpAndSettle();
      }

      await pump(
        tester,
        factsWith(
          devices: [phoneOnCable()],
          remembered: [
            RememberedAdbAddress(
              serial: 'PIXEL8',
              model: 'Pixel 8',
              address: '192.168.15.157:5555',
              rememberedAt: now,
            ),
          ],
        ),
        ios: IosFacts(
          devices: [iPhone()],
          remembered: [rememberedIPhone(name: 'iPad', at: 'IPAD-UDID')],
        ),
        onTakeLease: (_, _) {},
        onDropLease: (_, _) {},
        onSwitchToWifi: (_) {},
        onConnectAgain: (_) {},
        onForget: (_) {},
        onForgetIosDevice: (_) {},
      );

      // The phone on the cable: the move to Wi-Fi, the lease.
      await cardOf('SM_A556E');
      _expectAfter(
        tester,
        _inCard(const Key('adb-to-wifi-RZCX61HDS1H')),
        _inCard(const Key('lease-take-RZCX61HDS1H')),
      );

      // A remembered address: the look again, the lease, the bin.
      await cardOf('Pixel 8');
      _expectAfter(
        tester,
        _inCard(const Key('adb-again-192.168.15.157:5555')),
        _inCard(const Key('lease-take-PIXEL8')),
      );
      _expectAfter(
        tester,
        _inCard(const Key('lease-take-PIXEL8')),
        _inCard(const Key('adb-forget-192.168.15.157:5555')),
      );

      // The attached iPhone: the lease alone.
      await cardOf('iPhone (nashol)');
      expect(_inCard(const Key('lease-take-$udid')), findsOneWidget);

      // The remembered one: the lease, the bin.
      await cardOf('iPad');
      _expectAfter(
        tester,
        _inCard(const Key('lease-take-IPAD-UDID')),
        _inCard(const Key('ios-forget-IPAD-UDID')),
      );
    });

    /// Like the row's other buttons: a press under way on the row rests them.
    /// The row turns beside its lock, and both stand.
    testWidgets('the lease press rests while the row has one under way', (
      tester,
    ) async {
      await pump(
        tester,
        factsWith(devices: [phoneOnCable()]),
        leases: {'RZCX61HDS1H': heldBy(session)},
        underWay: (key) => key == 'RZCX61HDS1H' ? AdbPress.toWifi : null,
        onDropLease: (_, _) => fail('a press is under way'),
        onSwitchToWifi: (_) {},
      );
      await pointAt(tester, find.text('SM_A556E'), turning: true);

      expect(_pressIn(tester, const Key('lease-drop-RZCX61HDS1H')), isNull);
      expect(leaseSign(tester, 'RZCX61HDS1H'), isNotNull);
      expect(find.byKey(const Key('adb-busy-RZCX61HDS1H')), findsOneWidget);
    });

    /// And its own, under the row, in words: what it is doing until the lease
    /// it made shows.
    testWidgets('a lease press under way says so under the row', (
      tester,
    ) async {
      for (final (press, said) in [
        (AdbPress.takeLease, 'Taking the phone'),
        (AdbPress.releaseLease, 'Releasing the phone'),
      ]) {
        await pump(
          tester,
          factsWith(devices: [phoneOnWifi()]),
          underWay: (key) => key == '192.168.14.184:5555' ? press : null,
        );

        expect(
          rowKeyed(tester, 'adb-under-way-192.168.14.184:5555').label,
          said,
        );
      }
    });

    testWidgets('without the presses the card has no lease button', (
      tester,
    ) async {
      await pump(
        tester,
        factsWith(devices: [phoneOnCable()]),
        leases: {'RZCX61HDS1H': heldBy(session)},
        onSwitchToWifi: (_) {},
      );
      await pointAt(tester, find.text('SM_A556E'));

      expect(_inCard(const Key('lease-drop-RZCX61HDS1H')), findsNothing);
      expect(_inCard(const Key('adb-to-wifi-RZCX61HDS1H')), findsOneWidget);
    });

    /// With the adb server down the block is nothing but remembered rows, and
    /// a lease is the helper's own database, not adb's: both presses stand.
    testWidgets('with no server a remembered phone keeps its lease press', (
      tester,
    ) async {
      final dropped = <(String, String)>[];
      final taken = <(String, String)>[];
      await pump(
        tester,
        factsWith(live: false, remembered: [rememberedPhone()]),
        leases: {'RZCX61HDS1H': heldBy(session)},
        onTakeLease: (device, row) => taken.add((device, row)),
        onDropLease: (device, row) => dropped.add((device, row)),
        onConnectAgain: (_) {},
        onForget: (_) {},
      );
      await pointAt(tester, find.text('SM_A556E'));

      expect(_inCard(const Key('adb-again-192.168.14.184:5555')), findsNothing);
      await tester.tap(_inCard(const Key('lease-drop-RZCX61HDS1H')));
      expect(dropped, [('RZCX61HDS1H', '192.168.14.184:5555')]);

      await pump(
        tester,
        factsWith(live: false, remembered: [rememberedPhone()]),
        onTakeLease: (device, row) => taken.add((device, row)),
        onDropLease: (device, row) => dropped.add((device, row)),
        onConnectAgain: (_) {},
        onForget: (_) {},
      );
      await tester.pumpAndSettle();
      await tester.tap(_inCard(const Key('lease-take-RZCX61HDS1H')));
      expect(taken, [('RZCX61HDS1H', '192.168.14.184:5555')]);
    });

    /// The longest ordinary label beside the lock, at the width the owner
    /// keeps the window. The squares of the test font are wider than the
    /// panel's letters, so they are scaled to make that label as wide as it
    /// was measured on the screen on 2026-09-22 — 164.5 points; see the
    /// budget case above. The name gives way, and the lock and its time stay
    /// whole.
    testWidgets('a long name beside a lock gives way to it', (tester) async {
      const label = 'SM_A556E · RZCX61HDS1H';
      // The size the row's words are drawn at: checked once drawn.
      const size = 12.0;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          home: MediaQuery(
            data: MediaQueryData(
              textScaler: TextScaler.linear(164.5 / (label.length * size)),
            ),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 261,
                  child: DevicesBlock(
                    facts: factsWith(
                      devices: [
                        phoneOnCable(),
                        const AdbDevice(
                          serial: 'RZCXC0LYZ8Y',
                          state: AdbDeviceState.device,
                          link: AdbDeviceLink.usb,
                          model: 'SM_A556E',
                        ),
                      ],
                    ),
                    leases: {'RZCX61HDS1H': heldBy(session)},
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(
        Theme.of(tester.element(find.byType(DevicesBlock)))
            .textTheme
            .bodySmall!
            .fontSize,
        size,
      );
      RenderParagraph paragraph(Finder text) =>
          tester.renderObject<RenderParagraph>(text);

      final time = paragraph(find.text('until 23:10'));
      expect(time.didExceedMaxLines, isFalse, reason: 'the time is whole');
      expect(
        time.size.width,
        moreOrLessEquals(time.getMaxIntrinsicWidth(double.infinity)),
      );
      expect(
        tester.getSize(find.byKey(const Key('lease-sign-RZCX61HDS1H'))),
        const Size(12, 12),
      );

      final name = paragraph(find.text(label));
      expect(
        name.size.width,
        lessThan(name.getMaxIntrinsicWidth(double.infinity)),
        reason: 'the name takes the ellipsis',
      );
      expect(name.didExceedMaxLines, isTrue);
    });
  });

  /// Which platform a row is of, in the column after its mark — only while the
  /// block holds rows of both: the owner's word of 2026-11-06, «значок
  /// показываем, только если оба типа в панели. значок идёт вторым рядом со
  /// значком состояния».
  group('the platform sign', () {
    DevicePlatform? platformOn(WidgetTester tester, String key) {
      final finder = find.byKey(Key('platform-$key'));
      return finder.evaluate().isEmpty
          ? null
          : tester.widget<PlatformMark>(finder).platform;
    }

    testWidgets('marks both kinds of row once both are listed', (tester) async {
      await pump(
        tester,
        factsWith(devices: [phoneOnCable()]),
        ios: IosFacts(devices: [iPhone()]),
      );

      expect(platformOn(tester, 'RZCX61HDS1H'), DevicePlatform.android);
      expect(platformOn(tester, iosRowKey(udid)), DevicePlatform.apple);
      // The owner's pick off the sheet of 2026-11-06, «Г»; then «сделай
      // значок iPhone золотистым» and «сделай значок Android позеленее».
      Color colourOf(String key) =>
          tester.widget<PlatformMark>(find.byKey(Key('platform-$key'))).color;
      final ground = Theme.of(
        tester.element(find.byKey(const Key('platform-RZCX61HDS1H'))),
      ).brightness;
      expect(
        colourOf('RZCX61HDS1H'),
        sectionHueColour(SectionHue.green, ground),
      );
      expect(
        colourOf(iosRowKey(udid)),
        ground == Brightness.dark
            ? const Color(0xFFD4AF37)
            : const Color(0xFF8A6D1C),
      );
    });

    testWidgets('says nothing while only Android is listed', (tester) async {
      await pump(tester, factsWith(devices: [phoneOnCable()]));

      expect(platformOn(tester, 'RZCX61HDS1H'), isNull);
      expect(rowKeyed(tester, 'adb-device-RZCX61HDS1H').secondMark, isNull);
    });

    testWidgets('says nothing while only iPhones are listed', (tester) async {
      await pump(tester, factsWith(), ios: IosFacts(devices: [iPhone()]));

      expect(platformOn(tester, iosRowKey(udid)), isNull);
      expect(rowKeyed(tester, 'ios-device-$udid').secondMark, isNull);
    });

    /// A dimmed row is still in the panel, and counts — its sign at the quiet
    /// its name is drawn at.
    testWidgets('counts a remembered iPhone, and draws its sign quiet', (
      tester,
    ) async {
      await pump(
        tester,
        factsWith(devices: [phoneOnCable()]),
        ios: IosFacts(devices: const [], remembered: [rememberedIPhone()]),
      );

      expect(platformOn(tester, 'RZCX61HDS1H'), DevicePlatform.android);
      expect(platformOn(tester, iosRowKey(udid)), DevicePlatform.apple);
      final context = tester.element(find.byType(DevicesBlock));
      final theme = Theme.of(context);
      expect(
        tester
            .widget<PlatformMark>(
              find.byKey(Key('platform-${iosRowKey(udid)}')),
            )
            .color,
        quieted(theme, theme.textTheme.bodySmall)?.color,
      );
    });

    /// An emulator is Android and a simulator is Apple, running or not.
    testWidgets('an emulator is Android and a simulator Apple', (tester) async {
      const medium = 'Medium_Phone_API_36.1';
      const bench = 'FA115A0C-AB98-4D86-83C3-B6FE79DFBFBA';
      await pump(
        tester,
        AdbFacts(
          server: const AdbServerState(live: true, version: 41),
          devices: const [],
          remembered: const [],
          avds: const [medium],
        ),
        ios: const IosFacts(
          devices: [],
          simulators: [
            IosSimulator(
              udid: bench,
              name: 'HisBible bench',
              systemVersion: '26.5',
              booted: true,
            ),
          ],
        ),
        pinned: {medium},
      );

      expect(platformOn(tester, avdRowKey(medium)), DevicePlatform.android);
      expect(platformOn(tester, simulatorRowKey(bench)), DevicePlatform.apple);
    });
  });
}

/// The card the stand-in for the panel draws: see [_CardStandIn].
const _card = Key('card');

/// A button of a row in the card, by its key.
Finder _inCard(Key button) =>
    find.descendant(of: find.byKey(_card), matching: find.byKey(button));

/// A button of a row on the row itself, by its key.
Finder _onRow(Key button) => find.descendant(
  of: find.byType(CompactBlock),
  matching: find.byKey(button),
);

/// What a press on that button of the card does: nothing while it rests.
VoidCallback? _pressIn(WidgetTester tester, Key button) => tester
    .widget<InkWell>(
      find.descendant(of: _inCard(button), matching: find.byType(InkWell)),
    )
    .onTap;

/// How strongly the sign of that button of the card is drawn: the product of
/// the opacities between the button and its sign. A resting button reads as
/// resting whatever colour its sign brings, the red of the bin included.
double _signStrength(WidgetTester tester, Key button) => tester
    .widgetList<Opacity>(
      find.ancestor(
        of: find.descendant(
          of: _inCard(button),
          matching: find.byType(AgentMark),
        ),
        matching: find.descendant(
          of: _inCard(button),
          matching: find.byType(Opacity),
        ),
      ),
    )
    .fold(1.0, (strength, opacity) => strength * opacity.opacity);

/// That [then] comes after [first] as the card is read: on the same line to
/// its right, or on a line below. Buttons too wide to share a line in the
/// test font wrap onto the next.
void _expectAfter(WidgetTester tester, Finder first, Finder then) {
  final a = tester.getRect(first);
  final b = tester.getRect(then);
  expect(
    b.top >= a.bottom || (b.top == a.top && b.left > a.left),
    isTrue,
    reason: '$b should come after $a',
  );
}

/// The panel, as far as this block's buttons go: the card of the row the
/// pointer is on, beside the block, with the buttons that row hands over. Open
/// while the pointer is on the row, and drawn again when the block says its
/// buttons changed.
///
/// How the panel's own card waits, stands and is walked to is the panel's,
/// and its cases are in `compact_panel_test.dart` and
/// `card_beside_panel_test.dart`. Here the card opens at once and shuts as
/// the pointer leaves the row, and the presses in it are taps, which leave the
/// mouse where it was.
class _CardStandIn extends StatefulWidget {
  const _CardStandIn({
    required this.block,
    this.onHover,
    this.cardStays = false,
  });

  final DevicesBlock Function(
    String? cardFor,
    void Function(PhoneOnRow? phone, Rect row, RowCardActions? actions) onHover,
    VoidCallback onCardChanged,
    VoidCallback onCloseCard,
  )
  block;

  /// Whether the card stays as the pointer leaves its row, as the panel's
  /// does while the pointer walks to it: the cases whose pointer is on the
  /// card. It closes then when the block says its row went.
  final bool cardStays;

  /// What the case itself wants to hear of the pointer, as the block says it.
  final void Function(PhoneOnRow? phone, Rect row, RowCardActions? actions)?
  onHover;

  @override
  State<_CardStandIn> createState() => _CardStandInState();
}

class _CardStandInState extends State<_CardStandIn> {
  PhoneOnRow? _phone;
  RowCardActions? _actions;

  void _hover(PhoneOnRow? phone, Rect row, RowCardActions? actions) {
    widget.onHover?.call(phone, row, actions);
    if (phone == null && widget.cardStays) return;
    setState(() {
      _phone = phone;
      _actions = phone == null ? null : actions;
    });
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _close() => setState(() {
    _phone = null;
    _actions = null;
  });

  @override
  Widget build(BuildContext context) {
    final actions = _actions;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 280,
          child: widget.block(_phone?.key, _hover, _changed, _close),
        ),
        if (_phone != null)
          SizedBox(
            key: _card,
            width: 320,
            child: actions == null
                ? null
                // Read when the card is laid out, as the panel reads it: the
                // block is built in the same frame, before it.
                : LayoutBuilder(
                    builder: (context, _) =>
                        CardActions(children: actions.build(context)),
                  ),
          ),
      ],
    );
  }
}
