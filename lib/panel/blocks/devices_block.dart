import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/formatting.dart';
import '../../core/model/adb_facts.dart';
import '../../core/model/device_lease.dart';
import '../../core/model/ios_facts.dart';
import '../../l10n/app_localizations.dart';
import '../compact_block.dart';
import 'agent_marks.dart';
import 'agents_block.dart';
import 'platform_mark.dart';

/// What a row of the devices block is about: a phone the adb server lists, or
/// an address the helper keeps for one it cannot see.
///
/// The subject travels with the pointer rather than its name alone, because the
/// rows are held still while the pointer is on them: a phone that leaves adb's
/// list keeps its row, and then there is no fresh copy of it anywhere to look a
/// name up in. Whoever draws the card looks the phone up again all the same —
/// the copy handed over is the fallback, not the answer.
///
/// Two kinds rather than one nullable pair, so that the side drawing a card
/// cannot forget which of them it has.
sealed class PhoneOnRow {
  const PhoneOnRow();

  /// The name its buttons go by, and the name the block tells its rows apart
  /// by: a serial on the cable, an address on the network.
  String get key;

  /// What the phone is, rather than where it answers. For a remembered address
  /// that is the serial the switch to Wi-Fi saw on the cable — and for one
  /// remembered without a cable, the address, which is all there ever was.
  ///
  /// The name its lease goes by too: the helper keeps a lease under the
  /// phone's own identity, so the row on the cable and the row on the network
  /// of one phone show the one lease it has.
  String get identity;
}

/// A phone the server listed when this row was drawn.
final class DeviceOnRow extends PhoneOnRow {
  const DeviceOnRow(this.device);

  final AdbDevice device;

  @override
  String get key => device.serial;

  @override
  String get identity => device.identity;
}

/// An address that worked once, for a phone the server cannot see.
final class AddressOnRow extends PhoneOnRow {
  const AddressOnRow(this.remembered);

  final RememberedAdbAddress remembered;

  @override
  String get key => remembered.address;

  @override
  String get identity => remembered.serial;
}

/// An iOS device `usbmuxd` has attached right now.
///
/// Its key is prefixed, unlike the two above — see [iosRowKey].
final class IosDeviceOnRow extends PhoneOnRow {
  const IosDeviceOnRow(this.device);

  final IosDevice device;

  @override
  String get key => iosRowKey(device.udid);

  @override
  String get identity => device.udid;
}

/// An iPhone the helper remembers and `usbmuxd` does not list right now.
///
/// The same name as the row of the attached phone, because it is the same row:
/// by the owner's word of 2026-09-25, an iPhone stays in the block when it
/// goes, the way a remembered Android phone does, and only its look changes.
/// On Wi-Fi sync it goes and comes back by the minute, and a row that went
/// with it made the block jump each time.
final class RememberedIosOnRow extends PhoneOnRow {
  const RememberedIosOnRow(this.remembered);

  final RememberedIosDevice remembered;

  @override
  String get key => iosRowKey(remembered.udid);

  @override
  String get identity => remembered.udid;
}

/// An AVD of this Mac no emulator runs, held under a lease — its row stands
/// while the lease does, by the owner's word of 2026-11-05: a closed emulator
/// used to take its lock with it, and the lease could be neither seen nor
/// released. See `docs/records/2026-11-05-emulator-window-design.md`.
///
/// Its key is prefixed, like an iPhone's — see [avdRowKey].
final class StoppedEmulatorOnRow extends PhoneOnRow {
  const StoppedEmulatorOnRow(this.avd);

  final String avd;

  @override
  String get key => avdRowKey(avd);

  @override
  String get identity => avd;
}

/// An iOS simulator of this Mac, booted or not: a booted one always has its
/// row, a stopped one while it is leased or pinned — the owner's «Запущенные
/// и арендованные» of 2026-11-06. One kind for both states, because it is the
/// same row: started or shut down under the pointer, it stays where it is.
/// See `docs/records/2026-11-06-simulator-lease-design.md`.
///
/// Its key is prefixed apart from an iPhone's — see [simulatorRowKey]. Its
/// identity is its UDID, which its lease and its pin go by.
final class SimulatorOnRow extends PhoneOnRow {
  const SimulatorOnRow(this.simulator);

  final IosSimulator simulator;

  @override
  String get key => simulatorRowKey(simulator.udid);

  @override
  String get identity => simulator.udid;
}

/// A leased phone no list of the block has: an Android phone off its cable
/// with no address remembered, an iPhone the helper was told to forget, an AVD
/// or a simulator gone from this Mac. The helper keeps the lease all the same,
/// and until this row the lease could be neither seen nor released from the
/// panel — the review of the lease's panel on 2026-11-05. Its row stands while
/// the lease does.
///
/// Named by the name the helper gives the phone in the lease, and by the
/// identity the lease goes by when it gives none. The block's own lists can
/// be missing while the lease is not: on 2026-11-18 a stalled helper left the
/// window with the lease of the simulator «HisBible bench» and no list of
/// simulators, and the row said only `FA115A0C-AB98-4D86…`. Its key is
/// prefixed — see [leasedRowKey].
final class LeasedOnRow extends PhoneOnRow {
  const LeasedOnRow(this.lease);

  final DeviceLease lease;

  @override
  String get key => leasedRowKey(lease.device);

  @override
  String get identity => lease.device;
}

/// What is plugged into this Mac, and the one press that moves a phone onto
/// Wi-Fi.
///
/// Two daemons feed it since 2026-09-22 — the adb server for Android, and
/// `usbmuxd` for iOS — and one block draws both, by the owner's word. What they
/// have in common is the question the block answers: which devices are within
/// reach of this machine right now. Where they differ is that adb has buttons
/// for the connection and iOS has none — past copying its name, the one press
/// an iPhone's row offers is forgetting it, and only once it is not attached.
///
/// A row is a name, how the phone is reached, and its buttons — by the owner's
/// word of 2026-09-22, and nothing else fits anyway: a row has no height of its
/// own, so a label too wide for it wraps rather than ends, and
/// «SM_A556E · был на 192.168.14.184:5555» needs 232 points where 202 are
/// going. With the age under it that made three lines for one phone. What the
/// row cannot say, its card says when the pointer rests on it — the same
/// bargain the rows of agents and processes have made since 2026-09-12.
///
/// «No server» is a row rather than an error: the server on this machine
/// vanished three times in the afternoon this block was designed, each time
/// taking a running `logcat` with it. So the block says so and offers to raise
/// one — only ever by a press, because a server raised by itself takes port
/// 5037, and one raised where macOS keeps it off the local network holds that
/// port while being unable to reach the phone.
///
/// And it holds its rows still while the pointer is on it, by the owner's word
/// of 2026-09-22, the way the blocks of sessions and processes do. This is the
/// block whose buttons change the list they stand in: a press on «Wi-Fi» brings
/// a second row for the same phone within seconds, and unplugging the cable
/// afterwards takes the first one away — both while his hand is still here. See
/// [_DevicesBlockState._held].
class DevicesBlock extends StatefulWidget {
  const DevicesBlock({
    super.key,
    required this.facts,
    this.ios = IosFacts.unknown,
    this.knows = true,
    this.leases = const {},
    this.pinned = const {},
    this.problems = const {},
    this.underWay,
    this.onHover,
    this.onSwitchToWifi,
    this.onConnectAgain,
    this.onForget,
    this.onForgetIosDevice,
    this.onPrepareIosDevice,
    this.onPairIosDevice,
    this.onDisconnect,
    this.onStartServer,
    this.onDismissProblem,
    this.onTakeLease,
    this.onDropLease,
    this.onSeizeLease,
    this.onHandOverLease,
    this.onShowEmulator,
    this.onShowSimulator,
    this.onSetDevicePin,
    this.cardFor,
    this.onCardChanged,
  });

  final AdbFacts facts;

  /// The row whose card the panel has open, by the name the row goes by (see
  /// [PhoneOnRow.key]), and nothing while no card of this block is open. The
  /// pointer can be on the card rather than on the row, and the row is still
  /// the one it is about: it looks hovered, and the list stays held.
  final String? cardFor;

  /// Whether the panel's card is open on one of this block's rows.
  bool get cardOpen => cardFor != null;

  /// Tells the panel that the buttons this block handed the open card read
  /// differently now — a press set off from it, a pin put in — so the
  /// card is drawn again. Never called during a build.
  final VoidCallback? onCardChanged;

  /// What is plugged in on the iOS side, which stands in the same block by the
  /// owner's word of 2026-09-22: a second block would spend a heading on a list
  /// that is usually one row, in a panel he had just asked to shorten, and the
  /// names already say which is which — «SM_A556E · RZCX61HDS1H» is not an
  /// iPhone.
  ///
  /// Below the adb rows of its half — the phones on their link, then the ones
  /// remembered — rather than mixed in with them, because the two lists come
  /// from two daemons a second and a half apart and a row that sorted itself
  /// between them would move under his pointer.
  final IosFacts ios;

  /// Whether the helper knows the route at all. False only between an app
  /// update and the helper catching up.
  final bool knows;

  /// The phones agent sessions or the owner hold, by the phone's own name —
  /// see [PhoneOnRow.identity]. A held phone wears a lock and the time its
  /// lease ends on its row, and its card says who holds it.
  ///
  /// See `docs/records/2026-11-04-device-lease-design.md`, «Панель».
  final Map<String, DeviceLease> leases;

  /// The emulators the owner pinned, by AVD name, and the simulators, by
  /// UDID: a closed one keeps its row, as a leased one does, by his word of
  /// 2026-11-06. See `docs/records/2026-11-06-emulator-pin-design.md`.
  final Set<String> pinned;

  /// What the last press on each row could not do, by the key of the row it
  /// was made on: the panel has no banner, and a press that answered nothing is
  /// how this went wrong the first time it was tried for real.
  ///
  /// Each sentence stands under its own row, and at the top of the block when
  /// no row on the list goes by its key — a press on the server, since a
  /// sentence about a row goes with the row. One per row, so that two phones
  /// looked for at once keep an answer each.
  final Map<String, String> problems;

  /// Which press on that row is still waiting for its answer, if any.
  final AdbPress? Function(String key)? underWay;

  /// Which phone the pointer is on, as the row last saw it. The card is drawn
  /// by the panel in the window's overlay beside the side, so the block only
  /// says what is under the pointer — see `lib/panel/compact_panel.dart`.
  /// [RowCardActions] are the row's buttons for that card, when the row hands
  /// them over.
  final void Function(PhoneOnRow? phone, Rect row, RowCardActions? actions)?
  onHover;

  final void Function(String serial)? onSwitchToWifi;
  final void Function(String address)? onConnectAgain;

  /// Takes a remembered address out of the block for good.
  ///
  /// By the owner's word of 2026-09-23. Nothing else ever prunes those rows —
  /// an address is worth keeping exactly when nothing else knows it — so a
  /// phone he has finished with stood in the list for as long as saqlume was
  /// installed, and the only way out was the database.
  final void Function(String address)? onForget;

  /// Takes a remembered iPhone out of the block for good, by its UDID.
  ///
  /// By the owner's word of 2026-09-25, the same bargain [onForget] makes:
  /// nothing else prunes what the helper keeps of a phone. Forgetting one that
  /// is still about lasts until it next attaches — it comes back by its UDID
  /// and gets its name back from the next cable.
  final void Function(String udid)? onForgetIosDevice;

  /// Does to an iPhone what Xcode does before a build, by the owner's word of
  /// 2026-09-26. Offered only where [XcodeView.canPrepare] says there is
  /// something to do and a way to do it.
  final void Function(String udid)? onPrepareIosDevice;

  /// Pairs an iPhone with Xcode, by the owner's word of 2026-10-05. Offered
  /// only where [XcodeView.canPair] says the phone is unpaired and Xcode
  /// reaches it — never beside «prepare», which wants a paired phone.
  final void Function(String udid)? onPairIosDevice;
  final void Function(String address)? onDisconnect;
  final VoidCallback? onStartServer;

  /// Takes one of [problems] away, by the cross on its own row: a sentence
  /// read is done with, and waiting for the next press to clear it kept it in
  /// front of him until he pressed something he may have had no reason to.
  final void Function(String key)? onDismissProblem;

  /// Takes a free phone for the owner, by its identity: the button in the
  /// card of a phone nobody holds. Agents are then told it is held. [row] is
  /// the name the press waits under in [underWay], and its refusal in
  /// [problems]: the one the row's other presses go by.
  final void Function(String device, String row)? onTakeLease;

  /// Ends the lease on a held phone, by its identity, whoever holds it: the
  /// button in the card of a held phone — the owner's own lease included, so
  /// that a second press on his lock gives the phone back. [row] as for
  /// [onTakeLease].
  final void Function(String device, String row)? onDropLease;

  /// Takes a phone a live session holds for the owner now, past the queue:
  /// «Take now» in its card (`rowActionSeizeLease`). With [onHandOverLease] it stands in place of
  /// [onDropLease] on such a phone. [row] as for [onTakeLease]. See
  /// `docs/records/2026-11-06-lease-handover-design.md`.
  final void Function(String device, String row)? onSeizeLease;

  /// Asks the live session holding a phone to finish, after which the phone
  /// goes [to] the owner (`rowActionHandOverLease`) or the next in line
  /// (`rowActionHandOverToQueue`). [row] as for [onTakeLease].
  final void Function(String device, String row, HandoverTarget to)?
  onHandOverLease;

  /// Brings the window of the emulator running that AVD forward, or starts
  /// it when none runs: the eye in the card of a running emulator, the
  /// triangle in the card of a stopped one. [row] as for [onTakeLease].
  final void Function(String avd, String row)? onShowEmulator;

  /// Brings a booted simulator forward in Simulator, or boots a stopped one
  /// and opens it there: a press on the row of a booted one, the triangle in
  /// the card of a stopped one. [row] as for [onTakeLease].
  final void Function(String udid, String row)? onShowSimulator;

  /// Pins an emulator to the block by its AVD's name, or a simulator by its
  /// UDID, or lets it go: the pin in the card of either, running or closed.
  final void Function(String device, {required bool pinned})? onSetDevicePin;

  @override
  State<DevicesBlock> createState() => _DevicesBlockState();
}

class _DevicesBlockState extends State<DevicesBlock> {
  /// The phones as they stood when the pointer came over the block — and
  /// nothing while the pointer is away.
  ///
  /// Every other list in the panel moves because the machine moves. This one
  /// moves because the owner pressed something in it: `adb tcpip` gives the
  /// phone a second row on the network while the cable still holds the first,
  /// the helper stops remembering an address the moment it becomes a live
  /// device, and pulling the cable out takes a row away. All of that lands two
  /// to five seconds after the press, with his pointer still on the row he
  /// pressed — and until this holding, the next row slid under his hand.
  ///
  /// What is not held is what each row says: a phone still takes its link and
  /// its state from the newest answer, because a still word under a live
  /// heading is a lie and this project has already had to unpick one. Nor is
  /// the block's own message held, nor the server's row: both are the answer to
  /// what he just pressed, and an answer that waits for the pointer to leave is
  /// no answer.
  ///
  /// Held, too, while the panel's card of one of its rows is open with the
  /// pointer on the card: the card's buttons are this list's, and the pointer
  /// on them is still his hand on the row. Let go when the card closes with
  /// the pointer elsewhere — see [didUpdateWidget].
  List<PhoneOnRow>? _held;

  /// Whether the pointer is over the block itself, rather than on the card of
  /// one of its rows or anywhere else.
  bool _pointerInside = false;

  /// The rows to draw, in order, and whether adb still lists each one.
  ///
  /// What is on its link first, by the owner's word of 2026-10-13: «давай в
  /// устройствах устройства на связи поднимем вверх». The phones the two
  /// daemons list, Android before the iPhones, and under them the ones only
  /// remembered, in the same order.
  ///
  /// A held phone is matched to the newest answer by the name its row goes by.
  /// One that is no longer there keeps its place and says so, rather than
  /// disappearing out from under the pointer; one that arrives waits at the end
  /// until the pointer leaves and the block sorts itself again.
  ///
  /// Last, the leases of phones none of the lists above has: see
  /// [LeasedOnRow].
  List<({PhoneOnRow phone, bool alive})> _phones() {
    final facts = widget.facts;
    final (:attached, :remembered, :booted, :shut) = _iosPhones();
    final stopped = [
      for (final avd in facts.stoppedAvds)
        if (widget.leases.containsKey(avd) || widget.pinned.contains(avd))
          StoppedEmulatorOnRow(avd),
    ];
    final sorted = <PhoneOnRow>[
      for (final device in facts.devices) DeviceOnRow(device),
      ...attached,
      ...booted,
      for (final address in facts.remembered) AddressOnRow(address),
      ...stopped,
      ...shut,
      ...remembered,
    ];
    final listed = {for (final phone in sorted) phone.identity};
    final leased = [
      for (final lease in widget.leases.values)
        if (!listed.contains(lease.device)) LeasedOnRow(lease),
    ]..sort((a, b) => a.identity.compareTo(b.identity));
    sorted.addAll(leased);
    final held = _held;
    if (held == null) {
      return [for (final phone in sorted) (phone: phone, alive: true)];
    }
    final devices = {for (final device in facts.devices) device.serial: device};
    final addresses = {
      for (final address in facts.remembered) address.address: address,
    };
    // Both iOS lists by the one name an iPhone's row goes by, attached or not:
    // a held row follows its phone from one to the other.
    final iPhones = {
      for (final phone in [...attached, ...remembered]) phone.key: phone,
    };
    // Booted or stopped, by the one name a simulator's row goes by.
    final simulators = {
      for (final phone in [...booted, ...shut]) phone.key: phone,
    };
    // One set for both kinds, because a phone answers to one name at a time: a
    // device on the network is listed under the very address the helper would
    // otherwise remember it by. Without this, a held row for a phone that just
    // dropped off the network would stand beside a fresh remembered row for the
    // same phone — the doubled device the owner reported on 2026-09-21.
    final drawn = <String>{};
    final rows = <({PhoneOnRow phone, bool alive})>[];
    for (final phone in held) {
      drawn.add(phone.key);
      rows.add(switch (phone) {
        DeviceOnRow(:final device) => switch (devices[device.serial]) {
          final live? => (phone: DeviceOnRow(live), alive: true),
          null => (phone: phone, alive: false),
        },
        AddressOnRow(:final remembered) =>
          switch (addresses[remembered.address]) {
            final live? => (phone: AddressOnRow(live), alive: true),
            null => (phone: phone, alive: false),
          },
        IosDeviceOnRow() ||
        RememberedIosOnRow() => switch (iPhones[phone.key]) {
          final live? => (phone: live, alive: true),
          null => (phone: phone, alive: false),
        },
        // Started, or its lease ended, under the pointer: the row stays where
        // it was, and the emulator's own row waits at the end.
        StoppedEmulatorOnRow() => (
          phone: phone,
          alive: stopped.any((row) => row.key == phone.key),
        ),
        SimulatorOnRow() => switch (simulators[phone.key]) {
          final live? => (phone: live, alive: true),
          null => (phone: phone, alive: false),
        },
        // Released, or its phone back on a list, under the pointer: the row
        // stays dimmed where it was, and the phone's own row waits at the end.
        LeasedOnRow() => switch (leased
            .where((row) => row.key == phone.key)
            .firstOrNull) {
          final live? => (phone: live, alive: true),
          null => (phone: phone, alive: false),
        },
      });
    }
    // A phone whose held row went from its list keeps that row, and its
    // lease is on it: a row of the lease's own beside it would show the one
    // lease twice.
    final heldPhones = {for (final phone in held) phone.identity};
    return [
      ...rows,
      for (final phone in sorted)
        if (!(phone is LeasedOnRow && heldPhones.contains(phone.identity)) &&
            drawn.add(phone.key))
          (phone: phone, alive: true),
    ];
  }

  /// The iPhones `usbmuxd` lists and the ones the helper only remembers, each
  /// by name and then by UDID.
  ///
  /// Until the owner's word of 2026-10-13 the two stood mixed, by name alone:
  /// an iPhone on Wi-Fi sync goes and comes back by the minute — 111 times
  /// between 14:27 and 15:17 on 2026-09-25 — and two of them sorted by that
  /// would trade places every time one did. That is the price of the phones on
  /// their link standing first: in such a wave the row moves between the two
  /// halves. Under the pointer it holds its place all the same.
  ///
  /// And the simulators, by the same rule: the booted ones, and the stopped
  /// ones a lease or a pin keeps — see [SimulatorOnRow].
  ({
    List<PhoneOnRow> attached,
    List<PhoneOnRow> remembered,
    List<PhoneOnRow> booted,
    List<PhoneOnRow> shut,
  })
  _iosPhones() {
    int byName(String title, String udid, String otherTitle, String otherUdid) {
      final byTitle = title.compareTo(otherTitle);
      return byTitle != 0 ? byTitle : udid.compareTo(otherUdid);
    }

    final ios = widget.ios;
    final attached = [...ios.devices]
      ..sort((a, b) => byName(a.title, a.udid, b.title, b.udid));
    final remembered = [...ios.remembered]
      ..sort((a, b) => byName(a.title, a.udid, b.title, b.udid));
    final simulators = [...ios.simulators]
      ..sort((a, b) => byName(a.name, a.udid, b.name, b.udid));
    bool kept(IosSimulator simulator) =>
        widget.leases.containsKey(simulator.udid) ||
        widget.pinned.contains(simulator.udid);
    return (
      attached: [for (final device in attached) IosDeviceOnRow(device)],
      remembered: [for (final phone in remembered) RememberedIosOnRow(phone)],
      booted: [
        for (final simulator in simulators)
          if (simulator.booted) SimulatorOnRow(simulator),
      ],
      shut: [
        for (final simulator in simulators)
          if (!simulator.booted && kept(simulator)) SimulatorOnRow(simulator),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    // Let go once neither the pointer nor the card of a row keeps it. A card
    // that closed with the pointer elsewhere lets it go here too, as the
    // pointer leaving would have.
    if (!_pointerInside && !widget.cardOpen) _held = null;
    final phones = _phones();
    return MouseRegion(
      // With `setState`, the way the processes block does it: the holding has a
      // mark — the frame and the icicles — and a mark that waited for the next
      // answer would appear seconds after the thing it marks.
      //
      // A list already held stays as it is: the pointer coming back from the
      // card of one of its rows finds it where it left it.
      onEnter: (_) {
        _pointerInside = true;
        setState(() => _held ??= [for (final row in phones) row.phone]);
      },
      onExit: (_) {
        // Leaving can be the block going away, and a state that is gone has
        // nothing to catch up.
        if (!mounted) return;
        _pointerInside = false;
        // On the way to the card of one of its rows, or on it: the list stays
        // until the card closes.
        if (widget.cardOpen) return;
        // Let go in [build].
        setState(() {});
      },
      child: CompactBlock(
        title: words.blockDevices,
        empty: widget.knows
            ? words.compactNoDevices
            : words.compactAdbUnavailable,
        framed: _held != null,
        rows: _rows(words, phones),
      ),
    );
  }

  /// What each row calls its phone: the name it goes by, or its model when it
  /// gave none (see [AdbDevice.name]), and the serial printed on the phone
  /// behind it when another row shows that same name.
  ///
  /// Two `SM_A556E` stood in the block on 2026-09-22, one live and one
  /// remembered, and nothing on either row said which phone it was. The whole
  /// serial rather than its end: with the words about the link gone into the
  /// mark column (see [_mark]) the label has the row to itself, and
  /// «SM_A556E · RZCX61HDS1H» takes 164.5 points of the 197 a row with a button
  /// gives — measured off the window rather than reckoned, at the width the
  /// owner keeps the panel. «Galaxy A55 5G · RZCXC0LYZ8Y», the same two phones
  /// once both have said their name, takes about 187 by the same font — still
  /// one line beside one button. Since 2026-10-19 the buttons are in the card,
  /// and the one thing a row still carries is the turning of a press under
  /// way, as wide as one. A phone that never answered for its serial shows
  /// the address instead, which is at least where it answers today; that one
  /// runs about two points over and is elided, and the card says it in full.
  /// Both presses that write an address down ask the phone who it is, so the
  /// short form is the ordinary one.
  ///
  /// Two rows of one phone are not a meeting: right after a press on «Wi-Fi»
  /// the cable still holds the first row while the network brings the second,
  /// and those two are told apart by their marks. So the phones are counted by
  /// what they are rather than by how many rows they have — which is also why
  /// the helper asks a phone on the network for its serial. Without that answer
  /// those two rows are two identities here, and the block says the most it
  /// knows.
  ///
  /// An emulator is counted by its port instead: `emulator -read-only` runs
  /// one AVD twice, both answer with its name, and the AVD, which is the
  /// identity its lease goes by, would leave two rows saying the same.
  Map<String, String> _names(List<PhoneOnRow> phones) {
    final met = <String, Set<String>>{};
    for (final phone in phones) {
      met.putIfAbsent(_nameOf(phone), () => <String>{}).add(_who(phone));
    }
    return {
      for (final phone in phones)
        phone.key: met[_nameOf(phone)]!.length > 1
            ? _named(_nameOf(phone), _who(phone))
            : _nameOf(phone),
    };
  }

  /// What [_names] tells [phone] from its namesakes by: its identity, or a
  /// running emulator's port.
  static String _who(PhoneOnRow phone) => switch (phone) {
    DeviceOnRow(:final device) when device.isEmulator => device.serial,
    _ => phone.identity,
  };

  /// A phone the server prints no model for is already called by its serial,
  /// and saying it twice says nothing the second time.
  static String _named(String name, String identity) =>
      identity == name ? name : '$name · $identity';

  String _nameOf(PhoneOnRow phone) => switch (phone) {
    DeviceOnRow(:final device) => device.name,
    AddressOnRow(:final remembered) => remembered.name,
    // An iPhone is the one device here with a name of its own, given by the
    // owner rather than assembled from a model. Where an Android phone needs a
    // serial asked of it to be told from its twin, this one arrives already
    // told apart — unless he has two called the same, and then the UDID joins
    // it by the same rule as everything else in this block.
    IosDeviceOnRow(:final device) => device.title,
    RememberedIosOnRow(:final remembered) => remembered.title,
    // As the row of the running emulator says it: see [AdbDevice.name].
    StoppedEmulatorOnRow(:final avd) => avd.replaceAll('_', ' '),
    // Its own name, as Xcode lists it; two of one name on two iOS versions
    // are told apart by the UDID, by the rule above.
    SimulatorOnRow(:final simulator) => simulator.name,
    LeasedOnRow(:final lease) => lease.title ?? lease.device,
  };

  List<CompactRow> _rows(
    AppLocalizations words,
    List<({PhoneOnRow phone, bool alive})> phones,
  ) {
    final names = _names([for (final row in phones) row.phone]);
    final onList = {for (final row in phones) row.phone.key};
    // Every row the block draws counts, the dimmed ones among them, as the
    // hidden sessions count for the programs' signs: see [PlatformMark].
    final platforms = {for (final row in phones) _platformOf(row.phone)};
    final both = platforms.length == DevicePlatform.values.length;
    return [
      for (final key in widget.problems.keys)
        if (!onList.contains(key)) ?_problemRow(key),
      // Only when this helper can say anything about adb at all. One too old to
      // know the route has no server to report, and «no adb server» from it
      // would be an answer to a question nobody asked — while the iOS rows
      // beside it, from a route it may know, stand as usual.
      if (widget.knows && !widget.facts.server.live) ...[
        _serverRow(words),
        ?_underWayRow(words, 'server'),
      ],
      // With no server the list is the addresses it remembers, and they stand
      // here all the same — without their buttons, because a connect needs a
      // server. Hiding them made Saqlume look as if it had forgotten the address
      // it is holding: said out loud by the owner on 2026-09-21, the first time
      // the server vanished under him with an address already known.
      for (final row in phones) ...[
        _row(
          words,
          row.phone,
          alive: row.alive,
          name: names[row.phone.key]!,
          platform: both,
        ),
        ?_underWayRow(words, row.phone.key),
        ?_problemRow(row.phone.key),
      ],
    ];
  }

  /// What the last press on that row could not do, under it, with the cross
  /// that takes it away once read.
  CompactRow? _problemRow(String key) => switch (widget.problems[key]) {
    final said? => CompactRow(
      key: ValueKey('adb-problem-$key'),
      label: said,
      failure: true,
      wraps: true,
      trailing: switch (widget.onDismissProblem) {
        final dismiss? => RowAction.sign(
          key: Key('adb-problem-dismiss-$key'),
          sign: _button(context, AgentSign.cross),
          tooltip: AppLocalizations.of(context)!.rowActionDismiss,
          onPressed: () => dismiss(key),
        ),
        null => null,
      },
    ),
    null => null,
  };

  /// What the press on that row is doing, under it, while its answer is on
  /// the way — where its refusal will stand if one comes.
  CompactRow? _underWayRow(AppLocalizations words, String key) =>
      switch (widget.underWay?.call(key)) {
        final press? => CompactRow(
          key: ValueKey('adb-under-way-$key'),
          label: switch (press) {
            AdbPress.toWifi => words.adbPressToWifi,
            AdbPress.connectAgain => words.adbPressConnectAgain,
            AdbPress.forget => words.adbPressForget,
            AdbPress.disconnect => words.adbPressDisconnect,
            AdbPress.startServer => words.adbPressStartServer,
            AdbPress.prepare => words.adbPressPrepare,
            AdbPress.pair => words.adbPressPair,
            AdbPress.takeLease => words.adbPressTakeLease,
            AdbPress.releaseLease => words.adbPressReleaseLease,
            AdbPress.handOverLease => words.adbPressHandOverLease,
            AdbPress.showEmulator => words.adbPressShowEmulator,
            AdbPress.startEmulator => words.adbPressStartEmulator,
            AdbPress.showSimulator => words.adbPressShowEmulator,
            AdbPress.startSimulator => words.adbPressStartSimulator,
          },
          dimmed: true,
          wraps: true,
        ),
        null => null,
      };

  /// Turning on the row, where its buttons stood before they went into its
  /// card, in the quiet colour of the words under it: the same small print,
  /// moving.
  Widget _turning(String key) => Builder(
    builder: (context) {
      final theme = Theme.of(context);
      return SizedBox(
        key: Key('adb-busy-$key'),
        width: rowActionHeight,
        height: rowActionHeight,
        child: Center(
          child: SizedBox(
            width: 11,
            height: 11,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: quieted(theme, theme.textTheme.bodySmall)?.color,
            ),
          ),
        ),
      );
    },
  );

  CompactRow _serverRow(AppLocalizations words) => CompactRow(
    key: const ValueKey('adb-server-row'),
    label: words.compactAdbServerDown,
    dimmed: true,
    trailing: _busy('server')
        ? _turning('server')
        : widget.onStartServer == null
        ? null
        : RowAction.sign(
            key: const Key('adb-start-server'),
            sign: _button(context, AgentSign.play),
            tooltip: words.rowActionStartAdbServer,
            onPressed: widget.onStartServer!,
          ),
  );

  /// One phone, live or last seen.
  ///
  /// A row adb no longer lists carries no button: a press has to reach the
  /// phone it is about, and this one is only still on the screen because the
  /// pointer is holding its place.
  ///
  /// A live row's buttons are in its card, beside the side, since 2026-10-19:
  /// `docs/records/2026-10-19-a-card-beside-the-row-design.md`. What stays
  /// on the row is the turning of a press still on its way: that is the
  /// answer to something he did, and an answer that waits for the pointer to
  /// come back is no answer.
  CompactRow _row(
    AppLocalizations words,
    PhoneOnRow phone, {
    required bool alive,
    required String name,
    required bool platform,
  }) {
    final sign = _sign(phone, alive: alive);
    final second = platform ? _platformMark(phone, alive: alive) : null;
    final turning = alive ? _turningIfPressed(phone) : null;
    final lease = _leaseOnRow(words, phone) ?? _pinOnRow(phone);
    final trailing = switch ((lease, turning)) {
      (final lease?, final turning?) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: lease),
          turning,
        ],
      ),
      (final lease?, null) => lease,
      (null, final turning) => turning,
    };
    final lit = widget.cardFor == phone.key;
    return switch (phone) {
      DeviceOnRow(:final device) => CompactRow(
        key: ValueKey('adb-device-${device.serial}'),
        // The word only for a state this build has no sign for: then the
        // server's own word is all there is, and it is better read than
        // dropped. Everything else is the mark, which costs the row nothing.
        label: sign == null
            ? words.panelDeviceLine(name, deviceDetailLabel(words, device))
            : name,
        mark: _mark(
          sign,
          key: 'adb-sign-${device.serial}',
          quiet: !alive && device.isEmulator,
        ),
        secondMark: second,
        dimmed: !alive,
        trailing: trailing,
        lit: lit,
        onTap: alive ? _showOnPress(device) : null,
        onHover: _hover(phone),
      ),
      // The name, dimmed. Where it was reached is the card's business: an
      // address in this row took a second line of its own.
      //
      // Nothing here goes stale, which is why a row the helper has stopped
      // remembering keeps its mark: a crossed-out Wi-Fi was already in the
      // past tense. What it loses is the buttons in its card.
      AddressOnRow(:final remembered) => CompactRow(
        key: ValueKey('adb-remembered-${remembered.address}'),
        label: name,
        mark: _mark(sign, key: 'adb-sign-${remembered.address}'),
        secondMark: second,
        dimmed: true,
        trailing: trailing,
        lit: lit,
        onHover: _hover(phone),
      ),
      // The name and the mark. There is no press on the connection to make:
      // Wi-Fi sync is turned on upon the phone itself, and iOS has no
      // counterpart to `adb tcpip`.
      IosDeviceOnRow(:final device) => CompactRow(
        key: ValueKey('ios-device-${device.udid}'),
        label: name,
        mark: _mark(sign, key: 'ios-sign-${device.udid}'),
        secondMark: second,
        dimmed: !alive,
        trailing: trailing,
        lit: lit,
        onHover: _hover(phone),
      ),
      // The Android remembered row again: the name, dimmed. Nothing about
      // when it was last seen — the helper looks only while this block is on
      // screen, and the hours the panel was shut would read as hours the phone
      // was away.
      RememberedIosOnRow(:final remembered) => CompactRow(
        key: ValueKey('ios-remembered-${remembered.udid}'),
        label: name,
        mark: _mark(sign, key: 'ios-sign-${remembered.udid}'),
        secondMark: second,
        dimmed: true,
        trailing: trailing,
        lit: lit,
        onHover: _hover(phone),
      ),
      // The name and the emulator's sign, both dimmed: it is not running,
      // and the lock beside them is why the row is here at all.
      StoppedEmulatorOnRow(:final avd) => CompactRow(
        key: ValueKey('adb-stopped-$avd'),
        label: name,
        mark: _mark(sign, key: 'adb-sign-${phone.key}', quiet: true),
        secondMark: second,
        dimmed: true,
        trailing: trailing,
        lit: lit,
        onHover: _hover(phone),
      ),
      // A booted one as a running emulator, and the press on it shows it; a
      // stopped one as a stopped emulator. One starting from a press is shown
      // by a press as well: see [_showSimulatorOnPress].
      SimulatorOnRow(:final simulator) => CompactRow(
        key: ValueKey('ios-simulator-${simulator.udid}'),
        label: name,
        mark: _mark(
          sign,
          key: 'ios-sign-${phone.key}',
          quiet: !simulator.booted,
        ),
        secondMark: second,
        dimmed: !alive || !simulator.booted,
        trailing: trailing,
        lit: lit,
        onTap:
            alive &&
                (simulator.booted ||
                    widget.underWay?.call(phone.key) == AdbPress.startSimulator)
            ? _showSimulatorOnPress(phone)
            : null,
        onHover: _hover(phone),
      ),
      // The phone's name, or its identity, dimmed, with its link crossed
      // out: no list has it, and the lock beside it is why the row is here
      // at all.
      LeasedOnRow(:final lease) => CompactRow(
        key: ValueKey('adb-leased-${lease.device}'),
        label: name,
        mark: _mark(sign, key: 'adb-sign-${phone.key}'),
        secondMark: second,
        dimmed: true,
        trailing: trailing,
        lit: lit,
        onHover: _hover(phone),
      ),
    };
  }

  /// Which platform [phone] is of.
  static DevicePlatform _platformOf(PhoneOnRow phone) => switch (phone) {
    DeviceOnRow() ||
    AddressOnRow() ||
    StoppedEmulatorOnRow() => DevicePlatform.android,
    IosDeviceOnRow() ||
    RememberedIosOnRow() ||
    SimulatorOnRow() => DevicePlatform.apple,
    // As the helper wrote it when the lease was taken.
    LeasedOnRow(:final lease) =>
      lease.platform == 'ios' ? DevicePlatform.apple : DevicePlatform.android,
  };

  /// The sign of [phone]'s platform in the row's second column: on a bright
  /// row Android's head green and the apple gold — [platformColour] — and
  /// both at the quiet the name is drawn at on a dimmed one. The owner's pick
  /// of 2026-11-06 off a sheet of six, «Г», after «предложи другие цвета
  /// значкам», with a teal head; then a gold apple, and the head «позеленее»:
  /// the sections' green. Not Android's own mint, which it wore first: in the
  /// column beside it the sage of a phone on its link is the same hue, and a
  /// mint head read as a second state. The sections' green is a step yellower
  /// and much brighter than the sage. The gold stands near
  /// the yellow of a seen wait on the dark ground; it is his pick all the
  /// same.
  Widget _platformMark(PhoneOnRow phone, {required bool alive}) {
    final theme = Theme.of(context);
    final platform = _platformOf(phone);
    final dimmed = switch (phone) {
      DeviceOnRow() || IosDeviceOnRow() => !alive,
      SimulatorOnRow(:final simulator) => !alive || !simulator.booted,
      AddressOnRow() ||
      RememberedIosOnRow() ||
      StoppedEmulatorOnRow() ||
      LeasedOnRow() => true,
    };
    return PlatformMark(
      platform,
      key: Key('platform-${phone.key}'),
      color: dimmed
          ? quieted(theme, theme.textTheme.bodySmall)!.color!
          : platformColour(platform, theme.brightness),
    );
  }

  /// The pin at the edge of a closed emulator's row that no lease keeps: it
  /// says why the row is there. A lease says that louder, so its lock stands
  /// instead; a running emulator is there anyway, and says nothing of it.
  Widget? _pinOnRow(PhoneOnRow phone) {
    final closed = switch (phone) {
      StoppedEmulatorOnRow() => true,
      SimulatorOnRow(:final simulator) => !simulator.booted,
      _ => false,
    };
    if (!closed || !widget.pinned.contains(phone.identity)) return null;
    final theme = Theme.of(context);
    return AgentMark(
      AgentSign.pinned,
      key: Key('pin-${phone.key}'),
      color: quieted(theme, theme.textTheme.bodySmall)?.color,
      size: 12,
    );
  }

  /// The lock of a held phone and the time its lease ends, at the row's right
  /// edge: «до 23:10», and «до 7 нояб. 01:10» for one that ends on another
  /// day. On every row the phone has — the cable's and the
  /// network's alike, by its identity — and on a row held after the phone
  /// went, because the lease outlives the cable.
  ///
  /// Not in the mark column: that one says how the phone is reached, and a
  /// held phone is still reached by its cable or its Wi-Fi. The colour says
  /// whose the lease is — see [leaseColour].
  Widget? _leaseOnRow(AppLocalizations words, PhoneOnRow phone) {
    final lease = widget.leases[phone.identity];
    if (lease == null) return null;
    final theme = Theme.of(context);
    return Row(
      key: Key('lease-${phone.key}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        AgentMark(
          AgentSign.padlockSolid,
          key: Key('lease-sign-${phone.key}'),
          color: leaseColour(theme, lease.holder),
          size: 12,
        ),
        const SizedBox(width: 3),
        // Given way to rather than overflowing: the row hands its edge a
        // share of its width, and the name before it is what matters more.
        Flexible(
          child: Text(
            words.leaseUntil(
              formatClockTimeAhead(words, lease.until, now: clock.now()),
            ),
            style: quieted(theme, theme.textTheme.bodySmall),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  /// How the phone is reached, or what is wrong with it, as one sign.
  ///
  /// By the owner's word of 2026-09-22 — «можем заменить "по Wi-Fi" и т.п.
  /// значками слева?». Those words took the width of a name beside the name,
  /// and that is what cut the name when two phones of one model had to be told
  /// apart. The mark column is drawn on every row whether it holds anything or
  /// not, so a sign there costs the row nothing at all, and the words are still
  /// said in full on the card under the pointer.
  ///
  /// A phone the server no longer lists wears its link crossed out rather than
  /// the link it had: it is not on the cable any more, and saying that it is
  /// would be the one lie the holding must not tell.
  ///
  /// Nothing for a state this build cannot name — a sign invented for an
  /// unknown word would say something the panel does not know. See the label.
  static AgentSign? _sign(PhoneOnRow phone, {required bool alive}) =>
      switch (phone) {
        AddressOnRow() => AgentSign.wifiCrossed,
        // Whichever way it was last attached, by the owner's word of
        // 2026-09-25: by itself an iPhone comes back only over Wi-Fi — a cable
        // needs a hand — and this is the sign the remembered Android row wears.
        RememberedIosOnRow() => AgentSign.wifiCrossed,
        StoppedEmulatorOnRow() => AgentSign.emulator,
        // A simulator wears the emulator's sign, booted or not: the column
        // says what the row is, and the quiet colour that it is not running.
        SimulatorOnRow() => AgentSign.emulator,
        // No list has it, so it is reached by nothing: the cable crossed
        // out, the sign of a phone pulled off it, which is the usual way a
        // leased phone leaves every list.
        LeasedOnRow() => AgentSign.plugCrossed,
        // An emulator stopped keeps its own sign: it was never on Wi-Fi,
        // and the dimmed row, the sign at the name's quiet and the card's
        // «gone» say it has stopped.
        DeviceOnRow(:final device) when !alive =>
          device.isEmulator
              ? AgentSign.emulator
              : device.link == AdbDeviceLink.usb
              ? AgentSign.plugCrossed
              : AgentSign.wifiCrossed,
        // The same vocabulary for an iPhone: the column answers «how is this
        // reached», and the answer does not depend on whose phone it is. There
        // is no state to speak of here — `usbmuxd` lists what is attached, and
        // a device that is not attached is not listed — so the only sign an iOS
        // row can wear besides its link is the crossed-out one it gets when the
        // pointer holds its place after it has gone.
        IosDeviceOnRow(:final device) when !alive =>
          device.link == IosDeviceLink.usb
              ? AgentSign.plugCrossed
              : AgentSign.wifiCrossed,
        // What Xcode says comes first when it says Flutter would refuse, in
        // Flutter's order and in the Android row's words: a lock for a phone
        // that does not trust this Mac, the warning for one that does not
        // answer as it should. By the owner's word of 2026-09-26 the row
        // is about debugging; the card says the sentence.
        IosDeviceOnRow(:final device)
            when device.xcode?.readiness == XcodeReadiness.unpaired =>
          AgentSign.padlock,
        IosDeviceOnRow(:final device)
            when device.xcode?.readiness == XcodeReadiness.developerMode =>
          AgentSign.warning,
        // And one Xcode calls ready while `flutter devices` does not list
        // it: the same sign, because the build is refused all the same.
        IosDeviceOnRow(:final device)
            when device.xcode?.readiness == XcodeReadiness.unlisted =>
          AgentSign.warning,
        IosDeviceOnRow(:final device) => switch (device.link) {
          IosDeviceLink.usb => AgentSign.plug,
          IosDeviceLink.network => AgentSign.wifi,
          _ => null,
        },
        // A phone on «Wireless debugging» wears a radio rather than Wi-Fi: the
        // same phone on `adb tcpip` can stand beside it under the same name,
        // and the two rows read as one phone twice.
        DeviceOnRow(:final device) => switch (device.state) {
          AdbDeviceState.device =>
            device.isEmulator
                ? AgentSign.emulator
                : device.link == AdbDeviceLink.usb
                ? AgentSign.plug
                : device.wirelessDebugging
                ? AgentSign.radio
                : AgentSign.wifi,
          AdbDeviceState.offline => AgentSign.warning,
          AdbDeviceState.unauthorized => AgentSign.padlock,
          _ => null,
        },
      };

  /// The sign in a colour of the agents' column, by the owner's word of
  /// 2026-10-13: «и давай добавим цвет значкам. у нас же значки везде
  /// цветные».
  ///
  /// Shown three ways of laying them out, he took the first — «А». A phone on
  /// its link is in order, as a working agent is, and wears the cup's green;
  /// one that does not trust this Mac waits for his hand on the phone, and
  /// wears the call's orange; one that does not answer as it should is
  /// refused by Flutter, and wears the theme's red. A link crossed out stays
  /// at the quiet a dimmed row draws its name at: there the sign and the name
  /// read as one thing, and the row is already saying that it is the past.
  /// Keyed by the phone the row is about, because the same sign can stand
  /// twice in one block and mean two things: [AgentSign.wifi] is the mark of a
  /// phone that is on the network and the button that puts another one there.
  ///
  /// [quiet] for a row about something not running, whose sign would
  /// otherwise say it is in order: a stopped emulator's.
  Widget? _mark(AgentSign? sign, {required String key, bool quiet = false}) {
    if (sign == null) return null;
    final theme = Theme.of(context);
    if (quiet) {
      return AgentMark(
        sign,
        key: Key(key),
        color: quieted(theme, theme.textTheme.bodySmall)?.color,
      );
    }
    // A link crossed out in the colours of the session he stopped watching:
    // the sign a step quieter than the name, the line at the name's own, by
    // the owner's word of 2026-10-14 — «у перечёркнутых значков в
    // устройствах сделай цвета как у неотслеживаемой. в том числе такого же
    // цвета черту».
    final crossed =
        sign == AgentSign.plugCrossed || sign == AgentSign.wifiCrossed;
    return AgentMark(
      sign,
      key: Key(key),
      color: switch (sign) {
        AgentSign.plug ||
        AgentSign.wifi ||
        AgentSign.radio ||
        AgentSign.emulator => markMoving(theme.brightness),
        AgentSign.padlock => markCalling(theme.brightness),
        AgentSign.warning => theme.colorScheme.error,
        AgentSign.plugCrossed || AgentSign.wifiCrossed => quietedFurther(
          theme,
          theme.textTheme.bodySmall,
        )?.color,
        _ => quieted(theme, theme.textTheme.bodySmall)?.color,
      },
      accent: crossed ? quieted(theme, theme.textTheme.bodySmall)?.color : null,
    );
  }

  /// A sign on a row's button, in the colour a button of the panel is drawn
  /// in — read where the button stands, on the row or in the card.
  static Widget _button(BuildContext context, AgentSign sign) =>
      AgentMark(sign, color: Theme.of(context).colorScheme.onSurfaceVariant);

  /// What the pointer on a row does: hands the panel the phone for its card,
  /// and the row's buttons for the card to show.
  void Function(bool, Rect) _hover(PhoneOnRow phone) => (inside, row) {
    widget.onHover?.call(
      inside ? phone : null,
      row,
      inside ? _handedOver(phone.key) : null,
    );
  };

  /// The buttons the row of [rowKey] hands its card.
  ///
  /// By the name the row goes by rather than by the phone as it is now: the
  /// card is open for a while, adb answers meanwhile, and a press in it is for
  /// this row and no other.
  RowCardActions _handedOver(String rowKey) =>
      RowCardActions((context) => _cardActions(context, rowKey));

  /// The buttons of the row [rowKey] as the block has it now — the phone's
  /// newest state, a press under way, a pin just put in — rather than as it
  /// was when the pointer came onto it. Nothing for a row that is gone from
  /// the block; for one adb or `usbmuxd` no longer lists, only the release of
  /// its lease — see [_leaseAction].
  List<Widget> _cardActions(BuildContext context, String rowKey) {
    for (final row in _phones()) {
      if (row.phone.key != rowKey) continue;
      final lease = _leaseAction(context, row.phone, alive: row.alive);
      if (!row.alive) return lease;
      return switch (row.phone) {
        DeviceOnRow(:final device) => [
          ..._deviceActions(context, device),
          ...lease,
        ],
        AddressOnRow(:final remembered) => _rememberedActions(
          context,
          remembered,
          lease: lease,
        ),
        IosDeviceOnRow(:final device) => [
          ..._iosActions(context, device),
          ...lease,
        ],
        RememberedIosOnRow(:final remembered) => _rememberedIosActions(
          context,
          remembered,
          lease: lease,
        ),
        StoppedEmulatorOnRow(:final avd) => [
          ?_startAction(context, avd, row.phone.key),
          ?_pinAction(context, avd),
          ...lease,
        ],
        SimulatorOnRow(:final simulator) => [
          if (!simulator.booted)
            ?_startSimulatorAction(context, simulator.udid, row.phone.key),
          ?_pinAction(context, simulator.udid),
          ...lease,
        ],
        // The lease is all there is of it.
        LeasedOnRow() => lease,
      };
    }
    return const [];
  }

  /// The press on the phone's lease: «Отпустить» on a held phone, whoever
  /// holds it, and «Занять» on a free one. A live session's phone, where the
  /// panel wires them, has the three ways to take it back instead
  /// ([_takeBackActions]).
  ///
  /// After the presses of the row's own kind, which keep their order and the
  /// place the hand finds them in —
  /// and before the bin, which stays last where a card has one. Pressed by
  /// the phone's identity, the name its lease goes by; it waits under the
  /// row's press like the row's other buttons.
  ///
  /// A row no list has any more — held under the pointer, its phone gone —
  /// keeps the release: the helper ends a lease by the phone's key whether or
  /// not it still sees the phone. Not the take: the helper takes only a phone
  /// it knows of, and nothing on this row says it still does. Nor on an
  /// emulator that did not say its AVD: the helper leases an emulator by its
  /// AVD alone, and answers any other name for it with `no_such_device`.
  List<Widget> _leaseAction(
    BuildContext context,
    PhoneOnRow phone, {
    required bool alive,
  }) {
    final words = AppLocalizations.of(context)!;
    final device = phone.identity;
    final pressKey = _pressKey(phone);
    if (widget.leases[device] case final lease?) {
      if (_takeBackActions(context, lease, pressKey) case final back?) {
        return back;
      }
      final drop = widget.onDropLease;
      if (drop == null) return const [];
      return [
        RowAction.sign(
          key: Key('lease-drop-$device'),
          sign: _button(context, AgentSign.padlockCrossed),
          tooltip: words.rowActionReleaseLease,
          onPressed: _press(pressKey, () => drop(device, pressKey)),
        ),
      ];
    }
    final take = widget.onTakeLease;
    if (take == null || !alive) return const [];
    if (phone case DeviceOnRow(:final device)
        when device.isEmulator && device.avdName == null) {
      return const [];
    }
    return [
      RowAction.sign(
        key: Key('lease-take-$device'),
        sign: _button(context, AgentSign.padlockSolid),
        tooltip: words.rowActionTakeLease,
        onPressed: _press(pressKey, () => take(device, pressKey)),
      ),
    ];
  }

  /// The three ways to take back a phone a live session holds
  /// (`rowActionSeizeLease`, `rowActionHandOverLease`,
  /// `rowActionHandOverToQueue`), and the first alone while a hand-over runs: the owner
  /// may still change his mind and take it now. Nothing — the plain release
  /// stands — for the owner's own lease, a session that ended (nobody is
  /// left to finish) and a panel that wired none of them.
  List<Widget>? _takeBackActions(
    BuildContext context,
    DeviceLease lease,
    String pressKey,
  ) {
    final seize = widget.onSeizeLease;
    final handOver = widget.onHandOverLease;
    if (seize == null || handOver == null) return null;
    if (lease.holder case SessionHolder(live: true)) {
    } else {
      return null;
    }
    final words = AppLocalizations.of(context)!;
    final device = lease.device;
    Widget button(String key, AgentSign sign, String tip, VoidCallback act) =>
        RowAction.sign(
          key: Key('$key-$device'),
          sign: _button(context, sign),
          tooltip: tip,
          onPressed: _press(pressKey, act),
        );
    final now = button(
      'lease-seize',
      AgentSign.padlockSolid,
      words.rowActionSeizeLease,
      () => seize(device, pressKey),
    );
    if (lease.handover != null) return [now];
    return [
      now,
      button(
        'lease-hand-over',
        AgentSign.hourglass,
        words.rowActionHandOverLease,
        () => handOver(device, pressKey, HandoverTarget.owner),
      ),
      button(
        'lease-release-after',
        AgentSign.padlockCrossed,
        words.rowActionHandOverToQueue,
        () => handOver(device, pressKey, HandoverTarget.queue),
      ),
    ];
  }

  /// The name a press on that row waits under: see [DevicesBlock.underWay].
  /// A phone on the network is pressed by its address, which is what the
  /// helper is asked about.
  static String _pressKey(PhoneOnRow phone) => switch (phone) {
    DeviceOnRow(:final device) =>
      device.link == AdbDeviceLink.usb
          ? device.serial
          : (device.address ?? device.serial),
    AddressOnRow(:final remembered) => remembered.address,
    IosDeviceOnRow() ||
    RememberedIosOnRow() ||
    StoppedEmulatorOnRow() ||
    SimulatorOnRow() ||
    LeasedOnRow() => phone.key,
  };

  /// The turning, for a row whose press is still on its way.
  Widget? _turningIfPressed(PhoneOnRow phone) {
    final key = _pressKey(phone);
    return _busy(key) ? _turning(key) : null;
  }

  /// What a button of the row pressed under [pressKey] does: [act], and the
  /// card told its buttons changed. Nothing while a press made on that row is
  /// still on its way — the button rests in the card, so that a second press
  /// does not go after the first.
  VoidCallback? _press(String pressKey, VoidCallback act) {
    if (_busy(pressKey)) return null;
    return () {
      act();
      _cardChanged();
    };
  }

  /// The card's buttons read differently now. Only ever from a press or a
  /// timer, never from a build: the panel draws the card again.
  void _cardChanged() => widget.onCardChanged?.call();

  /// What a live phone offers: the pin of an emulator, and the press on its
  /// connection — to Wi-Fi on the cable, off the network on it.
  ///
  /// No copy of the name `flutter run -d` knows it by: the card shows that
  /// name, and its words can be selected and copied — the owner's word of
  /// 2026-11-06, «кнопку копирования имени для flutter можно убрать. сейчас
  /// можно выделить и самому скопировать».
  List<Widget> _deviceActions(BuildContext context, AdbDevice device) {
    final onCable = device.link == AdbDeviceLink.usb;
    final pressKey = _pressKey(DeviceOnRow(device));
    final address = device.address;
    final words = AppLocalizations.of(context)!;
    final toWifi = widget.onSwitchToWifi;
    final disconnect = widget.onDisconnect;
    final avd = device.avdName;
    return [
      if (device.isEmulator && avd != null) ?_pinAction(context, avd),
      if (onCable && toWifi != null)
        RowAction.sign(
          key: Key('adb-to-wifi-${device.serial}'),
          sign: _button(context, AgentSign.wifi),
          tooltip: words.rowActionToWifi,
          onPressed: _press(pressKey, () => toWifi(device.serial)),
        )
      else if (!onCable && address != null && disconnect != null)
        RowAction.sign(
          key: Key('adb-off-$address'),
          sign: _button(context, AgentSign.wifiCrossed),
          tooltip: words.rowActionOffWifi,
          onPressed: _press(pressKey, () => disconnect(address)),
        ),
    ];
  }

  /// The triangle in the card of a stopped emulator, which starts it with its
  /// window. See [DevicesBlock.onShowEmulator].
  Widget? _startAction(BuildContext context, String avd, String pressKey) {
    final show = widget.onShowEmulator;
    if (show == null) return null;
    return RowAction.sign(
      key: Key('emulator-start-$avd'),
      sign: _button(context, AgentSign.play),
      tooltip: AppLocalizations.of(context)!.rowActionStartEmulator,
      onPressed: _press(pressKey, () => show(avd, pressKey)),
    );
  }

  /// What a press on the row of a running emulator does: brings its window
  /// forward, by the owner's word of 2026-11-06 — «показывай эмулятор просто
  /// по нажатию на ряд, а кнопку убери». Nothing for a phone, for an
  /// emulator started with `-no-window`, which has no window to show, and
  /// while a press made on the row is still on its way.
  VoidCallback? _showOnPress(AdbDevice device) {
    final show = widget.onShowEmulator;
    final avd = device.avdName;
    if (show == null ||
        !device.isEmulator ||
        avd == null ||
        device.avdWindow == false) {
      return null;
    }
    final pressKey = _pressKey(DeviceOnRow(device));
    if (_busy(pressKey)) return null;
    return () => show(avd, pressKey);
  }

  /// The triangle in the card of a stopped simulator, which boots it and
  /// opens it in Simulator. See [DevicesBlock.onShowSimulator].
  Widget? _startSimulatorAction(
    BuildContext context,
    String udid,
    String pressKey,
  ) {
    final show = widget.onShowSimulator;
    if (show == null) return null;
    return RowAction.sign(
      key: Key('simulator-start-$udid'),
      sign: _button(context, AgentSign.play),
      tooltip: AppLocalizations.of(context)!.rowActionStartSimulator,
      onPressed: _press(pressKey, () => show(udid, pressKey)),
    );
  }

  /// What a press on the row of a booted simulator does: brings it forward
  /// in Simulator, as a press on a running emulator's row brings its window.
  /// Nothing while another press made on the row is still on its way.
  ///
  /// A start is no such press. `simctl boot` returns once the simulator is
  /// booting and its window opens at once, while the helper may list it
  /// booted only many seconds later — on a loaded Mac on 2026-11-06 long
  /// enough for the owner to press the row meanwhile, and nothing came: «в
  /// это время нажатие на ряд не показывало симулятор». A press then is
  /// answered «booted already», and shows it.
  VoidCallback? _showSimulatorOnPress(PhoneOnRow phone) {
    final show = widget.onShowSimulator;
    final press = widget.underWay?.call(phone.key);
    if (show == null || (press != null && press != AdbPress.startSimulator)) {
      return null;
    }
    return () => show(phone.identity, phone.key);
  }

  /// The pin that keeps a closed emulator's or simulator's row in the block,
  /// by the AVD's name or the UDID, or the solid one that lets it go. Not
  /// under the row's press: nothing it does waits on adb, and the panel wears
  /// it from the press on.
  Widget? _pinAction(BuildContext context, String device) {
    final setPin = widget.onSetDevicePin;
    if (setPin == null) return null;
    final words = AppLocalizations.of(context)!;
    final pinned = widget.pinned.contains(device);
    return RowAction.sign(
      key: Key(pinned ? 'device-unpin-$device' : 'device-pin-$device'),
      sign: _button(context, pinned ? AgentSign.pinned : AgentSign.pin),
      tooltip: pinned ? words.rowActionUnpin : words.rowActionPinEmulator,
      onPressed: () {
        setPin(device, pinned: !pinned);
        _cardChanged();
      },
    );
  }

  /// What a remembered row offers: connecting at it again, and forgetting it.
  ///
  /// Two presses, and they are not the same kind of thing. The connect needs a
  /// server; forgetting needs nothing but the database, so it stands when the
  /// server has gone — which is the very minute the block is nothing but
  /// remembered rows.
  ///
  /// Forgetting stands last, in the red of the stop beside a session or a
  /// process — by the owner's word of 2026-09-25, the place and the colour
  /// forgetting has on every row of this block. Yellow came first, the same
  /// day, and he asked for red over it. It stood to the left of the connect
  /// before that, away from where the hand goes by habit; the colour sets it
  /// apart now, and does it on the iPhone's row too, where there is no connect
  /// to stand beside.
  List<Widget> _rememberedActions(
    BuildContext context,
    RememberedAdbAddress remembered, {
    List<Widget> lease = const [],
  }) {
    final pressKey = remembered.address;
    final words = AppLocalizations.of(context)!;
    final again = widget.onConnectAgain;
    final forget = widget.onForget;
    return [
      if (widget.facts.server.live && again != null)
        RowAction.sign(
          key: Key('adb-again-${remembered.address}'),
          sign: _button(context, AgentSign.magnifier),
          tooltip: words.rowActionLookAgain,
          onPressed: _press(pressKey, () => again(remembered.address)),
        ),
      ...lease,
      if (forget != null)
        RowAction.sign(
          key: Key('adb-forget-${remembered.address}'),
          sign: AgentMark(
            AgentSign.eraser,
            color: Theme.of(context).colorScheme.error,
          ),
          tooltip: words.rowActionForgetPhone,
          onPressed: _press(pressKey, () => forget(remembered.address)),
        ),
    ];
  }

  /// What an attached iPhone offers: «pair» or «prepare» when there is one of
  /// them to do — never both, a phone is prepared only once it is paired.
  List<Widget> _iosActions(BuildContext context, IosDevice device) {
    final key = iosRowKey(device.udid);
    final words = AppLocalizations.of(context)!;
    final pair = widget.onPairIosDevice;
    final prepare = widget.onPrepareIosDevice;
    final help = switch (device.xcode) {
      XcodeView(canPair: true) when pair != null => RowAction.sign(
        key: Key('ios-pair-${device.udid}'),
        sign: _button(context, AgentSign.link),
        tooltip: words.rowActionPairIphone,
        onPressed: _press(key, () => pair(device.udid)),
      ),
      XcodeView(canPrepare: true) when prepare != null => RowAction.sign(
        key: Key('ios-prepare-${device.udid}'),
        sign: _button(context, AgentSign.wrench),
        tooltip: words.rowActionPrepareIphone,
        onPressed: _press(key, () => prepare(device.udid)),
      ),
      _ => null,
    };
    return [?help];
  }

  /// What a remembered iPhone offers: the same eraser as the Android row's,
  /// after [lease] — there is nothing to connect here.
  List<Widget> _rememberedIosActions(
    BuildContext context,
    RememberedIosDevice remembered, {
    List<Widget> lease = const [],
  }) {
    final key = iosRowKey(remembered.udid);
    final forget = widget.onForgetIosDevice;
    return [
      ...lease,
      if (forget != null)
        RowAction.sign(
          key: Key('ios-forget-${remembered.udid}'),
          sign: AgentMark(
            AgentSign.eraser,
            color: Theme.of(context).colorScheme.error,
          ),
          tooltip: AppLocalizations.of(context)!.rowActionForgetPhone,
          onPressed: _press(key, () => forget(remembered.udid)),
        ),
    ];
  }

  bool _busy(String key) => widget.underWay?.call(key) != null;
}

/// The colour of a held phone's lock, by whose the lease is: a session's in
/// the colour the panel says a session's name in ([sessionColour]), the owner's in the blue of
/// the section he made himself. A lock of his own is not one to walk round,
/// and the two must read apart at a glance.
Color leaseColour(ThemeData theme, LeaseHolderView holder) => switch (holder) {
  SessionHolder() => sessionColour(theme),
  OwnerHolder() => headingByTheOwner(theme.brightness),
};
