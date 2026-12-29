import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/formatting.dart';
import '../../core/model/adb_facts.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/device_lease.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/window_measure.dart';
import '../compact_block.dart';
import '../hover_card.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show panelLabel;
import 'devices_block.dart' show adbPressWords, leaseColour;
import 'lease_presses.dart';
import 'load_desk_rows.dart' show LoadPlaceKind, LoadPlaceMark;
import 'names_apart.dart';
import 'platform_mark.dart';
import 'run_place.dart';
import 'session_sections.dart' show sessionNameColour;
import 'vendor_mark.dart';

/// The queues for the phones, emulators and simulators of this Mac (task 547):
/// each one somebody holds, with who holds it until when, what goes on with
/// it, and who waits for it in order. A free one is not here: it has no queue,
/// unless it is not there and sessions wait for it or another (task 549).
///
/// The same leases the devices block shows a lock for ([DeviceLease]), and the
/// same presses in the card ([leasePresses]); how a phone is reached is that
/// block's alone.
class DeviceQueuesBlock extends StatefulWidget {
  const DeviceQueuesBlock({
    super.key,
    required this.leases,
    this.queues = const {},
    this.problems = const {},
    this.pressOf,
    this.leaseUnderWay,
    this.sessionOf,
    this.link,
    this.home = '',
    this.onDrop,
    this.onSeize,
    this.onHandOver,
    this.onDismissProblem,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  /// The phones held, by their identity.
  final Map<String, DeviceLease> leases;

  /// The lines for the devices that are not there and nobody holds, by the
  /// same name.
  final Map<String, DeviceQueue> queues;

  /// What the last press on each phone could not do, by the phone, with the
  /// name it went by: it stands under its holder, and at the top once nobody
  /// holds the phone.
  final Map<String, ({String name, String said})> problems;

  /// The press made here on a phone that waits for its answer.
  final AdbPress? Function(String device)? pressOf;

  /// See [DevicesBlock.leaseUnderWay].
  final bool Function(String device)? leaseUnderWay;

  /// The panel's row of the session with that id, if it has one.
  final AgentSession? Function(String id)? sessionOf;

  /// The way a card reaches a session's row; its `open` is a press on a row
  /// here too.
  final SessionRowLink? link;

  /// The owner's home: the folders of the leases are written from `~`.
  final String home;

  final void Function(String device)? onDrop;
  final void Function(String device)? onSeize;
  final void Function(String device, HandoverTarget to)? onHandOver;
  final void Function(String device)? onDismissProblem;

  /// The panel's card beside a row, as `LoadDeskBlock.onHover`.
  final void Function(
    String? key,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;

  /// The key of the row whose card is open, if the panel's open card is one of
  /// a section's.
  final String? cardFor;
  final VoidCallback? onCardChanged;

  /// Closes the panel's card, as `LoadDeskBlock.onCloseCard` says.
  final VoidCallback? onCloseCard;

  /// Whether [key] is the key of a row of this block.
  static bool ownsKey(String? key) =>
      key?.startsWith(deviceQueuePrefix) ?? false;

  bool get cardOpen => ownsKey(cardFor);

  @override
  State<DeviceQueuesBlock> createState() => _DeviceQueuesBlockState();
}

class _DeviceQueuesBlockState extends State<DeviceQueuesBlock> {
  /// The keys drawn last: the open card closes once its row is not among them.
  final _drawn = <String>{};
  bool _cardLookPending = false;

  /// The project of each folder a session works in.
  final _places = RunPlaces();

  @override
  void didUpdateWidget(DeviceQueuesBlock old) {
    super.didUpdateWidget(old);
    // The card reads the lease and the presses as it builds.
    if (widget.cardOpen) widget.onCardChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final names = _names();
    final devices = names.keys.toList()
      ..sort((a, b) {
        final byName = names[a]!.toLowerCase().compareTo(
          names[b]!.toLowerCase(),
        );
        return byName != 0 ? byName : a.compareTo(b);
      });
    _drawn.clear();
    final rows = <CompactEntry>[
      for (final MapEntry(key: device, value: problem)
          in widget.problems.entries)
        if (!widget.leases.containsKey(device))
          _problem(context, device, problem.said, name: problem.name),
      for (final device in devices)
        switch (widget.leases[device]) {
          final lease? => _held(context, words, lease, names[device]!),
          null => _away(context, words, widget.queues[device]!, names[device]!),
        },
    ];
    if (widget.cardOpen && !_drawn.contains(widget.cardFor)) _lookAtCard();
    return CompactBlock(
      title: words.blockDeviceQueues,
      empty: '',
      sectionReach: agentsSectionReach,
      rows: rows,
    );
  }

  /// What each phone here is called, two of one name told apart.
  Map<String, String> _names() => namesApart([
    for (final MapEntry(key: device, value: lease) in widget.leases.entries)
      (key: device, name: lease.title ?? device, identity: device),
    for (final MapEntry(key: device, value: queue) in widget.queues.entries)
      if (!widget.leases.containsKey(device))
        (key: device, name: queue.title ?? device, identity: device),
  ]);

  void _lookAtCard() {
    if (_cardLookPending) return;
    _cardLookPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cardLookPending = false;
      if (!mounted) return;
      if (widget.cardOpen && !_drawn.contains(widget.cardFor)) {
        widget.onCloseCard?.call();
      }
    });
  }

  /// A phone somebody holds.
  CompactSection _held(
    BuildContext context,
    AppLocalizations words,
    DeviceLease lease,
    String name,
  ) {
    final theme = Theme.of(context);
    final device = lease.device;
    final key = deviceQueueKey(device);
    final press = widget.pressOf?.call(device);
    final problem = widget.problems[device];
    String until(DateTime time) =>
        formatClockTimeAhead(words, time, now: clock.now());
    final state = [
      if (lease.handover case final handover?)
        switch (handover.to) {
          HandoverTarget.owner => words.leaseHandingOverToYou,
          HandoverTarget.queue => words.leaseHandingOverToNext,
        }(until(handover.until)),
      if (lease.holder case SessionHolder(live: false)) words.leaseSessionEnded,
      if (lease.claim) words.deviceQueueClaim,
    ];
    return _section(
      context,
      words,
      device: device,
      name: name,
      platform: lease.platform,
      waiting: lease.waiting,
      press: press,
      entries: [
        _row(
          context,
          words,
          lease.holder,
          device: device,
          key: '$key/holder',
          mark: AgentMark(
            AgentSign.padlockSolid,
            size: 12,
            color: leaseColour(theme, lease.holder),
          ),
          trailing: _quiet(theme, words.leaseUntil(until(lease.until))),
        ),
        for (final (index, said) in state.indexed)
          CompactRow(
            key: ValueKey('$key/state-$index'),
            label: said,
            small: true,
            dimmed: true,
            wraps: true,
            lit: widget.cardFor == '$key/state-$index',
            onHover: _hover('$key/state-$index', device),
          ),
        if (press != null)
          CompactRow(
            key: ValueKey('$key/under-way'),
            label: adbPressWords(words, press),
            dimmed: true,
            wraps: true,
            lit: widget.cardFor == '$key/under-way',
            onHover: _hover('$key/under-way', device),
          ),
        if (problem != null) _problem(context, device, problem.said),
      ],
    );
  }

  /// One that is not there, with no card presses: there is no lease to end.
  CompactSection _away(
    BuildContext context,
    AppLocalizations words,
    DeviceQueue queue,
    String name,
  ) {
    final device = queue.device;
    final key = '${deviceQueueKey(device)}/away';
    return _section(
      context,
      words,
      device: device,
      name: name,
      platform: queue.platform,
      waiting: queue.waiting,
      entries: [
        CompactRow(
          key: ValueKey(key),
          label: queue.off
              ? words.deviceStateStopped
              : words.deviceStateNotAttached,
          small: true,
          dimmed: true,
          lit: widget.cardFor == key,
          onHover: _hover(key, device),
        ),
      ],
    );
  }

  static Text _quiet(ThemeData theme, String said) => Text(
    said,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    style: quieted(theme, theme.textTheme.bodySmall),
  );

  /// One device: its heading, [entries], and who waits for it.
  CompactSection _section(
    BuildContext context,
    AppLocalizations words, {
    required String device,
    required String name,
    required String platform,
    required List<LeaseWaiterView> waiting,
    AdbPress? press,
    required List<CompactRow> entries,
  }) {
    final theme = Theme.of(context);
    final key = deviceQueueKey(device);
    final mark = platform == 'ios'
        ? DevicePlatform.apple
        : DevicePlatform.android;
    // The owner is never in the line: his press takes a free phone.
    final line = [
      for (final waiter in waiting)
        if (waiter.holder case final SessionHolder session)
          (session: session, among: waiter.among),
    ];
    return CompactSection(
      id: key,
      label: name,
      folds: false,
      mark: PlatformMark(mark, color: platformColour(mark, theme.brightness)),
      onHover: _hover(key, device),
      actions: [
        if (press != null)
          SizedBox.square(
            key: Key('device-queue-busy-$device'),
            dimension: WindowMeasure.of(context)(11),
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: quieted(theme, theme.textTheme.bodySmall)?.color,
            ),
          )
        else if (line.isNotEmpty)
          Text(
            words.deviceQueueWaiting(line.length),
            maxLines: 1,
            style: quieted(theme, theme.textTheme.labelSmall),
          ),
      ],
      entries: [
        ...entries,
        for (final (index, waiter) in line.indexed)
          _row(
            context,
            words,
            waiter.session,
            device: device,
            key: '$key/$index',
            trailing: waiter.among.length < 2
                ? null
                : _quiet(theme, words.deviceQueueAnyOf(waiter.among.length)),
            mark: LoadPlaceMark(index + 1, kind: LoadPlaceKind.queue),
            groupLabel: index == 0 ? words.loadDeskWaitingGroup : null,
          ),
      ],
    );
  }

  /// Who holds a phone or waits for it, and the project they are in.
  CompactRow _row(
    BuildContext context,
    AppLocalizations words,
    LeaseHolderView holder, {
    required String device,
    required String key,
    required Widget mark,
    String? groupLabel,
    Widget? trailing,
  }) {
    final theme = Theme.of(context);
    final (
      String? who,
      AgentSession? known,
      String? project,
      Color? colour,
    ) = switch (holder) {
      OwnerHolder() => (null, null, null, null),
      final SessionHolder session => switch (_sessionOf(session)) {
        final known => (
          _nameOf(words, session, known),
          known,
          _projectOf(session, known),
          sessionNameColour(context, session.rowId),
        ),
      },
    };
    final link = widget.link;
    return CompactRow(
      key: ValueKey(key),
      mark: mark,
      lead: project == null ? null : who,
      leadIsSession: true,
      leadColour: colour,
      nameMark: switch (known) {
        final row? when VendorMark.draws(row.vendor) => VendorMark(
          row.vendor,
          color: programMarkColour(theme, row.vendor),
          size:
              VendorMark.sideOf(row.vendor) *
              VendorMark.scaleBeside(
                smaller(theme, theme.textTheme.bodySmall)?.fontSize,
              ),
        ),
        _ => null,
      },
      label: project ?? who ?? words.leaseHeldByYou,
      labelColour: project == null ? colour : null,
      startsGroup: groupLabel != null,
      groupLabel: groupLabel,
      lit: widget.cardFor == key,
      trailing: trailing,
      onTap: known == null || link == null
          ? null
          : acted(
              Act(OwnerAction.sessionOpen, session: known),
              () => link.open(known.id),
            ),
      onHover: _hover(key, device),
    );
  }

  AgentSession? _sessionOf(SessionHolder session) => switch (session.rowId) {
    final id? => widget.sessionOf?.call(id),
    null => null,
  };

  /// The session's name as the window calls it, or the helper's. A live one
  /// with neither is somebody else's; one that ended is called by its program,
  /// for whose it was nobody can say.
  String _nameOf(
    AppLocalizations words,
    SessionHolder session,
    AgentSession? known,
  ) {
    if (known != null) return panelLabel(known);
    final named = session.name?.isNotEmpty ?? false;
    return !named && session.live
        ? words.queueForeignSession
        : leaseHolderName(words, session);
  }

  String? _projectOf(SessionHolder session, AgentSession? known) {
    if (known?.project case final project?) return folderName(project);
    final cwd = session.cwd;
    if (cwd == null || cwd.isEmpty) return null;
    return _places
        .of(
          cwd == '~' || cwd.startsWith('~/')
              ? '${widget.home}${cwd.substring(1)}'
              : cwd,
        )
        .project;
  }

  /// What a press on [device] could not do: under its holder, with the card of
  /// the lease, or at the top with the [name] of a phone nobody holds, which
  /// has none.
  CompactRow _problem(
    BuildContext context,
    String device,
    String said, {
    String? name,
  }) => CompactRow(
    key: ValueKey('${deviceQueueKey(device)}/problem'),
    lead: name,
    label: said,
    failure: true,
    wraps: true,
    lit: widget.cardFor == '${deviceQueueKey(device)}/problem',
    onHover: name == null
        ? _hover('${deviceQueueKey(device)}/problem', device)
        : null,
    trailing: switch (widget.onDismissProblem) {
      final dismiss? => RowAction.sign(
        key: Key('device-queue-dismiss-$device'),
        sign: AgentMark(
          AgentSign.cross,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        tooltip: AppLocalizations.of(context)!.rowActionDismiss,
        act: const Act(OwnerAction.devicePress, what: ActOf.dismiss),
        onPressed: () => dismiss(device),
      ),
      null => null,
    },
  );

  /// The card of [device] beside the row or the heading of [key].
  void Function(bool inside, Rect rect)? _hover(String key, String device) {
    _drawn.add(key);
    final hover = widget.onHover;
    if (hover == null) return null;
    return (inside, rect) => hover(
      inside ? key : null,
      rect,
      inside ? (context) => _card(device) : null,
      inside ? _actions(device) : null,
    );
  }

  Widget _card(String device) {
    String? projectOf(SessionHolder session) =>
        _projectOf(session, _sessionOf(session));
    return switch ((widget.leases[device], widget.queues[device])) {
      (final lease?, _) => DeviceQueueHoverCard(
        lease,
        link: widget.link,
        projectOf: projectOf,
      ),
      (null, final queue?) => DeviceQueueHoverCard.away(
        queue,
        link: widget.link,
        projectOf: projectOf,
      ),
      (null, null) => const SizedBox.shrink(),
    };
  }

  RowCardActions _actions(String device) => RowCardActions((context) {
    final lease = widget.leases[device];
    if (lease == null) return const [];
    final drop = widget.onDrop;
    final seize = widget.onSeize;
    final handOver = widget.onHandOver;
    return leasePresses(
      context,
      lease,
      press: (act) => (widget.leaseUnderWay?.call(device) ?? false)
          ? null
          : () {
              act();
              widget.onCardChanged?.call();
            },
      onDrop: drop == null ? null : () => drop(device),
      onSeize: seize == null ? null : () => seize(device),
      onHandOver: handOver == null ? null : (to) => handOver(device, to),
    );
  });
}
