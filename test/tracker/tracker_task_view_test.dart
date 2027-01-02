import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/formatting.dart'
    show formatClockTime, formatTimeNear;
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/changes/task_changes.dart';
import 'package:saqlume/console/claude_theme.dart' show claudeTheme;
import 'package:saqlume/console/console_caret.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_metrics.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/conversation_view.dart'
    show conversationLitAlpha;
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/held_plates.dart'
    show HeldSection, heldPlateGround;
import 'package:saqlume/console/held_plates.dart' show HeldTaskPlate;
import 'package:saqlume/console/prompt_rule.dart';
import 'package:saqlume/console/session_words.dart'
    show HeldKind, HeldTask, recommendedSign;
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart' show MdFrame, MdGround;
import 'package:saqlume/markdown/md_glyphs.dart' show timeColour;
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_inline.dart' show MdInk;
import 'package:saqlume/marks/marked_picture.dart';
import 'package:saqlume/marks/marked_words.dart';
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/block_colour.dart' show BlockColoursScope;
import 'package:saqlume/panel/blocks/agent_marks.dart'
    show AgentMark, AgentSign;
import 'package:saqlume/panel/blocks/section_colours.dart'
    show SectionHue, SectionPaint, defaultSectionPaint, sectionHueColour;
import 'package:saqlume/panel/compact_block.dart' show loudIn, tintedGround;
import 'package:saqlume/shared/app_buttons.dart' show PlainPress;
import 'package:saqlume/shared/sign_beside.dart';
import 'package:saqlume/shared/smaller_image.dart';
import 'package:saqlume/tracker/routine_rule_choice.dart';
import 'package:saqlume/tracker/tracker_bar.dart'
    show TrackerBarButton, TrackerBarSeparator;
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_card.dart'
    show TrackerTaskCard, trackerOwnersStatusesFrom;
import 'package:saqlume/tracker/tracker_epic_tasks.dart';
import 'package:saqlume/tracker/tracker_feed.dart';
import 'package:saqlume/tracker/tracker_filter.dart'
    show TrackerEpicGroup, TrackerShelf;
import 'package:saqlume/tracker/tracker_item_block.dart'
    show trackerItemBlock, trackerItemPaint;
import 'package:saqlume/tracker/tracker_mark_place.dart';
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_page.dart';
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_routine_tab.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show trackerRoutineColour, trackerTypeSign;
import 'package:saqlume/tracker/tracker_rows.dart'
    show TrackerCardParts, TrackerCardsOf, TrackerCardsScope;
import 'package:saqlume/tracker/tracker_stage_pills.dart'
    show TrackerStagePills, trackerPlateType;
import 'package:saqlume/tracker/tracker_task_view.dart';
import 'package:saqlume/window/file_drop.dart';
import 'package:saqlume/window/project_page_layout.dart';
import 'package:saqlume/window/window_controller.dart';

import '../markdown/md_grid_helpers.dart';
import '../support/action_log_heard.dart';
import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/mark_fixtures.dart';
import '../support/selected_words.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_sessions_fakes.dart';
import '../support/tracker_workflow_fixture.dart';

const _project = '/Users/owner/dev/app';

/// The links of the feed: what opens is the page's own affair.
final _links = ConsoleLinks(
  opener: _Opener([]),
  home: '/tmp',
  hostNames: const {},
  note: (_) {},
  beep: () {},
);

final class _Opener implements LinkOpener {
  _Opener(this.opened);

  /// What it was asked to open, in order.
  final List<Uri> opened;

  @override
  Future<bool> open(Uri target) async {
    opened.add(target);
    return true;
  }

  @override
  Future<bool> select(String path) async => true;
}

/// The smallest PNG there is: one transparent pixel.
const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00, //
  0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82, //
];

/// Words longer than a line of tiles.
const _long =
    'Two pictures and words long enough to run past the tiles of the two '
    'of them, on and on to the edge of the bubble';

/// [_png] with its header saying [width] by [height] pixels: as large as
/// a picture of the feed reads, for its tiles.
List<int> _pngOf(int width, int height) {
  final bytes = [..._png];
  for (var i = 0; i < 4; i++) {
    bytes[16 + i] = (width >> (24 - 8 * i)) & 0xff;
    bytes[20 + i] = (height >> (24 - 8 * i)) & 0xff;
  }
  return bytes;
}

Map<String, Object?> _item({
  bool headerBroken = false,
  bool duplicate = false,
  bool isEpic = false,
  String status = 'review',
  String? type,
  String? stamp,
}) => {
  'number': 13,
  'folder': '13-feed',
  'is_epic': isEpic,
  'epic': null,
  'title': 'The feed with pictures',
  'status': status,
  'type': ?type,
  'order': 1024,
  'created': '2026-11-19T15:40:00+05:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': headerBroken,
  'duplicate': duplicate,
  'stamp': ?stamp,
};

Map<String, Object?> _list({
  int revision = 1,
  Map<String, String> aliases = const {},
  List<Map<String, Object?>>? items,
  List<Map<String, Object?>> routines = const [],
  String? archive,
  Map<String, Object?>? workflow,
}) => {
  'project': _project,
  'exists': true,
  'revision': revision,
  'items': items ?? [_item()],
  'routines': routines,
  'aliases': aliases,
  'notes': null,
  'workflow': ?workflow,
  if (archive != null)
    'archive': {
      'version': archive,
      'writable': true,
      'epics': <String, Object?>{},
    },
};

/// The archive's row of task [number], done.
Map<String, Object?> _archivedRow(int number, String title, String path) => {
  'number': number,
  'kind': 'task',
  'status': 'done',
  'title': title,
  'epic': null,
  'path': path,
  'created': '2026-11-19T15:40:00+05:00',
  'closed': '2026-11-30T14:02:11+05:00',
  'commit': 'c0ffee12',
};

Map<String, Object?> _snapshot(int revision) => snapshotJson()
  ..['trackers'] = [
    {'project': _project, 'revision': revision},
  ];

Finder _key(String key) => find.byKey(ValueKey(key));

/// The colour that calls the owner, as the tab's theme has it.
Color _errorColour(WidgetTester tester) =>
    Theme.of(tester.element(_key('tracker-review-bar'))).colorScheme.error;

/// The plate of a stage VoiceOver reads [tip] over, as a stage under its
/// card says it (task 322) in place of a tooltip.
Finder _stageTip(String tip) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.tooltip == tip,
);

/// The tab of task 13, as the book keeps it.
final _tabOf13 = trackerTabPath(_project, const TrackerNumber(13));

/// [count] entries from the owner, `entry 0` the oldest.
List<Map<String, String>> _entries(int count) => [
  for (var index = 0; index < count; index++)
    {
      'at': '2026-11-19 15:${(10 + index).toString().padLeft(2, '0')}',
      'author': 'owner',
      'text': 'entry $index',
    },
];

/// A number that is whole, to a hundredth.
final _whole = predicate<double>(
  (value) => (value - value.roundToDouble()).abs() < 0.01,
  'a whole number',
);

/// Says that [size] is a whole number of [cell]s across and down.
void _wholeCells(Size size, Size cell) {
  expect(size.width / cell.width, _whole, reason: 'width ${size.width}');
  expect(size.height / cell.height, _whole, reason: 'height ${size.height}');
}

/// Cards whose page buttons are one word, keyed `page-button`.
final class _OneButton implements TrackerCardsOf {
  @override
  TrackerCardParts? partsOf(String project, int number) => null;

  @override
  List<Widget> pageButtons(BuildContext context, String project, int number) =>
      const [Text('Button', key: ValueKey('page-button'))];
}

/// The [Visibility] that shows or hides [finder]'s widget.
Finder _visibilityOf(Finder finder) =>
    find.ancestor(of: finder, matching: find.byType(Visibility)).first;

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  late FakeHelper helper;
  late Directory scratch;
  late String folder;
  late String pastes;

  setUp(() {
    helper = FakeHelper();
    scratch = Directory.systemTemp.createTempSync('tracker-task-view-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    folder = '${scratch.path}/13-feed';
    Directory(folder).createSync();
    File('$folder/img-1.png').writeAsBytesSync(_png);
    File('$folder/plan.md').writeAsStringSync('# Plan');
    pastes = '${scratch.path}/tracker-paste';
  });

  Map<String, Object?> task({
    List<Map<String, Object?>>? entries,
    bool headerBroken = false,
    bool duplicate = false,
    bool isEpic = false,
    String status = 'review',
  }) => {
    'item': _item(
      headerBroken: headerBroken,
      duplicate: duplicate,
      isEpic: isEpic,
      status: status,
    ),
    'folder': folder,
    'body': 'Pictures in the feed, please.',
    'entries':
        entries ??
        [
          {'at': '2026-11-19 15:52', 'author': 'owner', 'text': 'As it is'},
          {'at': '2026-11-19 15:53', 'author': 'note', 'text': 'Taken'},
          {
            'at': '2026-11-19 16:10',
            'author': 'session tracker',
            'text': 'Done: ![](img-1.png)',
          },
          {
            'at': '2026-11-19 16:40',
            'author': 'verdict returned',
            'text': 'Too wide',
          },
        ],
    'files': ['img-1.png', 'plan.md'],
  };

  List<Map<String, Object?>> changes() => [
    for (final request in helper.requests)
      if (request.type == 'tracker_change')
        (request.payload['change']! as Map).cast<String, Object?>(),
  ];

  /// What the pointer over the part keyed [key] says: its tip, in it or
  /// the nearest round it.
  String? tipOf(WidgetTester tester, String key) {
    final within = find.descendant(
      of: _key(key),
      matching: find.byType(Tooltip),
      matchRoot: true,
    );
    return tester
        .widget<Tooltip>(
          within.evaluate().isNotEmpty
              ? within.first
              : find
                    .ancestor(of: _key(key), matching: find.byType(Tooltip))
                    .first,
        )
        .message;
  }

  int taskReads() =>
      helper.requests.where((request) => request.type == 'tracker_task').length;

  /// The archive's index at each version of [versions], read in one page.
  void archiveOf(Map<String, List<Map<String, Object?>>> versions) =>
      helper.replyBy('tracker_archive', (payload) {
        final version = payload['version']! as String;
        return {
          'version': version,
          'rows': versions[version] ?? const <Object?>[],
          'next': null,
        };
      });

  /// The tracker listed again at [revision], with [items] and the archive
  /// at [archive], as the helper tells it.
  Future<void> listAgain(
    WidgetTester tester,
    int revision, {
    required List<Map<String, Object?>> items,
    String? archive,
  }) async {
    helper.reply(
      'tracker_list',
      _list(revision: revision, items: items, archive: archive),
    );
    await tester.runAsync(() async {
      helper.publish(_snapshot(revision));
      await pumpEventQueue();
    });
  }

  /// Run once by the next layout of the tab's parent, which the centre
  /// lays out with its tabs.
  void Function()? duringLayout;

  /// The tab of task 13, or of [ref], over [book], shown again after
  /// [leaveTab]. An epic's opens on its conversation unless [epicTalk] is
  /// false (task 539).
  Future<void> showTab(
    WidgetTester tester,
    TrackerBook book, {
    TrackerRef ref = const TrackerNumber(13),
    Locale locale = const Locale('en'),
    ValueChanged<String>? onOpenFile,
    ValueChanged<int>? onOpenTask,
    Map<CompactBlockKind, DrawerColour>? blocks,
    Brightness? brightness,
    ValueListenable<int>? covered,
    TrackerCardsOf? cards,
    ConsoleLinks? links,
    bool epicTalk = true,
    ValueChanged<bool>? onEpicTalk,
    ValueNotifier<ProjectPageLayout>? epicPage,
  }) async {
    final page = epicPage ?? ValueNotifier(const ProjectPageLayout());
    await tester.pumpWidget(
      MaterialApp(
        theme: brightness == null ? null : ThemeData(brightness: brightness),
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // Under a layout builder, as the centre lays its tabs out: a build
        // the feed asks during its layout is refused there.
        home: Material(
          child: LayoutBuilder(
            builder: (context, constraints) {
              duringLayout?.call();
              duringLayout = null;
              final view = TrackerCardsScope(
                cards: cards,
                child: ListenableBuilder(
                  listenable: page,
                  builder: (context, _) => TrackerTaskView(
                    project: _project,
                    ref: ref,
                    book: book,
                    links: links ?? _links,
                    onOpenFile: onOpenFile,
                    onOpenTask: onOpenTask,
                    pasteFolder: pastes,
                    epicTalk: epicTalk,
                    onEpicTalk: onEpicTalk,
                    tasksPage: page.value,
                    onTasksPage: (change) => page.value = change(page.value),
                  ),
                ),
              );
              final shown = covered == null
                  ? view
                  // The centre's stack: a file opened over the task keeps
                  // its page under it (task 135).
                  : ValueListenableBuilder(
                      valueListenable: covered,
                      builder: (context, int index, _) => IndexedStack(
                        index: index,
                        children: [view, const SizedBox.shrink()],
                      ),
                    );
              return blocks == null
                  ? shown
                  : BlockColoursScope(
                      chosen: blocks,
                      onChoose: (_, _) {},
                      session: null,
                      child: shown,
                    );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Another tab shown in the tab's place, as the centre does: the view is
  /// let go at once, its fields never told they lost the keys.
  Future<void> leaveTab(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();
  }

  /// The tab of task 13, its project watched, in [locale].
  Future<({List<String> opened, TrackerBook book})> pumpTab(
    WidgetTester tester, {
    TrackerRef ref = const TrackerNumber(13),
    Locale locale = const Locale('en'),
    Map<String, Object?>? answer,
    Map<String, Object?>? list,
    ValueChanged<int>? onOpenTask,
    Map<CompactBlockKind, DrawerColour>? blocks,
    Brightness? brightness,
    ValueListenable<int>? covered,
    TrackerCardsOf? cards,
    ConsoleLinks? links,
    TrackerDrafts? drafts,
    bool epicTalk = true,
    ValueChanged<bool>? onEpicTalk,
    ValueNotifier<ProjectPageLayout>? epicPage,
  }) async {
    helper.reply('tracker_list', list ?? _list());
    helper.reply('tracker_task', answer ?? task());
    helper.reply('tracker_change', _list(revision: 2));
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final book = TrackerBook(controller, drafts: drafts);
    addTearDown(book.dispose);
    await tester.runAsync(() async {
      await controller.start();
      await book.watch(_project);
      await pumpEventQueue();
    });
    final opened = <String>[];
    await showTab(
      tester,
      book,
      ref: ref,
      locale: locale,
      onOpenFile: opened.add,
      onOpenTask: onOpenTask,
      blocks: blocks,
      brightness: brightness,
      covered: covered,
      cards: cards,
      links: links,
      epicTalk: epicTalk,
      onEpicTalk: onEpicTalk,
      epicPage: epicPage,
    );
    return (opened: opened, book: book);
  }

  /// The clipboard: [text] for the text field's own paste, [image] the
  /// path the host answers `clipboardImageToFile` with, or its refusal of a
  /// picture [tooLarge], with the copy it [kept] of each, [files] the files it
  /// holds. The folders the host was asked to write to go to [asked], the
  /// arguments of each paste to [pasteAsked].
  void clipboard(
    WidgetTester tester, {
    String? text,
    String? image,
    bool tooLarge = false,
    String? Function()? kept,
    List<Object?>? pasteAsked,
    bool unwritten = false,
    List<String> files = const [],
    List<String>? asked,
    String? shrunk,
    List<Object?>? shrinkAsked,
    String? Function(String source)? written,
  }) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => switch (call.method) {
        'Clipboard.getData' when text != null => {'text': text},
        'Clipboard.hasStrings' => {'value': text != null},
        _ => null,
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel(NativeControl.channelName),
      (call) async {
        switch (call.method) {
          case 'clipboardImageToFile':
            asked?.add((call.arguments as Map)['folder'] as String);
            pasteAsked?.add(call.arguments);
            if (tooLarge) {
              throw PlatformException(
                code: ClipboardImageTooLarge.code,
                details: kept?.call(),
              );
            }
            if (unwritten) {
              throw PlatformException(code: ClipboardImageUnwritten.code);
            }
            return image;
          case 'pictureFileToFile':
            final source = (call.arguments as Map)['source'] as String;
            return written?.call(source);
          case 'clipboardFiles':
            return files;
          case 'shrinkPictureToFile':
            shrinkAsked?.add(call.arguments);
            return shrunk;
        }
        return null;
      },
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(
        const MethodChannel(NativeControl.channelName),
        null,
      );
    });
  }

  Future<void> commandV(WidgetTester tester) async {
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.metaLeft,
      platform: 'macos',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV, platform: 'macos');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft, platform: 'macos');
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, {bool shift = false}) async {
    if (shift) {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.shiftLeft,
        platform: 'macos',
      );
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter, platform: 'macos');
    if (shift) {
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.shiftLeft,
        platform: 'macos',
      );
    }
    await tester.pumpAndSettle();
  }

  String fieldText(WidgetTester tester, String key) =>
      tester.widget<TextField>(_key(key)).controller!.text;

  /// The folder's name as the bar shows it while not edited.
  String folderName(WidgetTester tester) =>
      tester.widget<Text>(_key('tracker-task-folder-name')).data!;

  /// Presses the folder's name, which opens its field with the keys.
  Future<void> openFolder(WidgetTester tester) async {
    await tester.tap(_key('tracker-task-folder-button'));
    await tester.pumpAndSettle();
  }

  /// The mouse of a test: one, as the pointer of a Mac is.
  TestGesture? theMouse;
  Future<TestGesture> mouseOf(WidgetTester tester) async {
    if (theMouse case final mouse?) return mouse;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(() async {
      theMouse = null;
      await mouse.removePointer();
    });
    await mouse.addPointer(location: Offset.zero);
    return theMouse = mouse;
  }

  /// The page the feed draws.
  MdGridView pageOf(WidgetTester tester) =>
      tester.widget<MdGridView>(find.byType(MdGridView));

  /// The feed's text, as its page has it.
  String feedText(WidgetTester tester) => pageOf(tester).text;

  /// Where the feed's `#[number]` links to, as its Markdown is told; null
  /// when it stays words.
  String? feedLink(WidgetTester tester, int number) => tester
      .widget<MdGridView>(
        find.descendant(
          of: find.byType(TrackerFeed),
          matching: find.byType(MdGridView),
        ),
      )
      .numbers
      ?.target(number);

  TrackerFeedState feedOf(WidgetTester tester) =>
      tester.state<TrackerFeedState>(find.byType(TrackerFeed));

  /// Where the words of entry [index] stand on the screen,
  /// [trackerRequestEntry] the request's.
  Rect wordsOf(WidgetTester tester, int index) =>
      feedOf(tester).wordsOf(index)!;

  /// The frames of the feed's entries, the request's and the files' before
  /// them left out.
  List<MdFrame> entryFrames(WidgetTester tester) {
    final frames = pageOf(tester).frames;
    return [
      for (final entry in feedOf(tester).page!.entries) frames[entry.frame],
    ];
  }

  double pitchOf(WidgetTester tester) =>
      tester.state<MdGridViewState>(find.byType(MdGridView)).linePitch!;

  /// A point on line [line] of entry [index]'s words, a few cells in;
  /// counted from their bottom when negative.
  Offset lineOf(WidgetTester tester, int index, [int line = 0]) {
    final words = wordsOf(tester, index);
    final pitch = pitchOf(tester);
    final top = line >= 0
        ? words.top + line * pitch
        : words.bottom + line * pitch;
    return Offset(words.left + 3 * consoleCell().width, top + pitch / 2);
  }

  /// A plain click of the mouse at [at].
  Future<void> clickAt(WidgetTester tester, Offset at) async {
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
  }

  /// Opens every row of service notes the feed folds, and every short card
  /// (task 449).
  Future<void> openAll(WidgetTester tester) async {
    // Before the clicks: the mouse they add would be a second one.
    await mouseOf(tester);
    final opened = <int>{};
    for (;;) {
      final next = feedOf(tester).page!.entries
          .where((entry) => entry.opens != null && opened.add(entry.place))
          .firstOrNull;
      if (next == null) return;
      await clickAt(tester, lineOf(tester, next.place));
    }
  }

  /// Action [action] of entry [index] pressed, the pointer brought over the
  /// entry for its words to show.
  Future<void> act(WidgetTester tester, int index, String action) async {
    final mouse = await mouseOf(tester);
    await mouse.moveTo(lineOf(tester, index));
    await tester.pumpAndSettle();
    await tester.tap(
      _key('tracker-action-$action-$index'),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  group('what the task changed (task 452)', () {
    Map<String, Object?> note(String at, String text) => {
      'at': '2026-11-19 $at',
      'author': 'note',
      'text': text,
    };
    late List<(int, ChangesNear?)> asked;

    ConsoleLinks linked() =>
        ConsoleLinks(
            opener: _Opener([]),
            home: '/Users/ann',
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..taskChanges = (project, number, {at, comment}) =>
              asked.add((number, at));

    setUp(() => asked = []);

    testWidgets('the bar has nothing to open for a task no session took', (
      tester,
    ) async {
      await pumpTab(tester, links: linked(), answer: task());
      expect(_key('tracker-changes'), findsNothing);
    });

    testWidgets('the bar opens it once a session took the task', (
      tester,
    ) async {
      await pumpTab(
        tester,
        links: linked(),
        answer: task(
          entries: [note('15:50', 'taken by session tracker (claude/1)')],
        ),
      );
      await tester.tap(_key('tracker-changes'));
      expect(asked, [(13, null)]);
    });

    testWidgets("a comment's place in the feed opens it in the changes "
        '(task 382)', (tester) async {
      final opened = <String?>[];
      await pumpTab(
        tester,
        links: linked()
          ..taskChanges = (project, number, {at, comment}) =>
              opened.add(comment),
        answer: {
          ...task(
            entries: [
              {
                'at': '2026-11-19 15:51',
                'author': 'owner',
                'text': 'Comments.',
                'packet': 1,
              },
            ],
          ),
          'line_comments': {
            'packets': [
              {'number': 1, 'id': 'p1', 'at': 1},
            ],
            'comments': [
              {
                'number': 1,
                'id': 'c1',
                'place': {
                  'file': 'a.dart',
                  'lines': {
                    'new': {'blob': 'b', 'from': 7, 'to': 7},
                  },
                  'code': ['+x'],
                  'at': 1,
                },
                'thread': [
                  {'packet': 1, 'text': 'Why?'},
                ],
                'closed': false,
              },
            ],
          },
        },
      );
      // The words of the head, and of the comment, open nothing.
      await clickAt(tester, lineOf(tester, 0));
      await clickAt(tester, lineOf(tester, 0, 3));
      expect(opened, isEmpty);
      await clickAt(tester, lineOf(tester, 0, 2));
      expect(opened, ['c1']);
    });

    testWidgets("a round of review and the owner's return open what follows "
        'them', (tester) async {
      await pumpTab(
        tester,
        links: linked(),
        answer: task(
          entries: [
            note(
              '15:51',
              'findings of round 2 at stage review by session t: claude\n'
                  '- defect - fixed important: A crash',
            ),
            note('15:52', 'returned to stage build by owner'),
            {
              'at': '2026-11-19 15:53',
              'author': 'session tracker',
              'text': 'Done.',
            },
          ],
        ),
      );
      await act(tester, 0, 'changes');
      await act(tester, 1, 'changes');
      expect(asked, [
        (
          13,
          ChangesNear.review(
            stage: 'review',
            round: 2,
            at: trackerMomentOf('2026-11-19 15:51'),
          ),
        ),
        (13, ChangesNear.rework(trackerMomentOf('2026-11-19 15:52')!)),
      ]);
      final mouse = await mouseOf(tester);
      await mouse.moveTo(lineOf(tester, 2));
      await tester.pumpAndSettle();
      expect(_key('tracker-action-changes-2'), findsNothing);
    });
  });

  group("the owner's words to the session (task 447)", () {
    Map<String, Object?> said(
      String at,
      String author,
      String text, [
      String? flag,
    ]) => {'at': '2026-11-19 $at', 'author': author, 'text': text, ?flag: true};

    testWidgets('the bar shows them in the feed and hides them, and an entry '
        'after hidden ones is the one changed', (tester) async {
      await pumpTab(
        tester,
        locale: const Locale('ru'),
        answer: task(
          entries: [
            said('15:50', 'owner', 'make it blue', 'typed'),
            said('15:51', 'session tracker', 'Blue.'),
            said('15:52', 'owner', 'and round', 'typed'),
            said('15:53', 'owner', 'Friday?', 'sent'),
          ],
        ),
      );
      final button = _key('tracker-owner-words');
      expect(
        find.descendant(of: button, matching: find.text('Твои слова: 2')),
        findsOneWidget,
      );
      expect(feedText(tester), isNot(contains('make it blue')));

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(feedText(tester), contains('make it blue'));
      expect(entryFrames(tester).first.aside, startsWith('сказано сессии · '));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(feedText(tester), isNot(contains('make it blue')));

      await act(tester, 3, 'edit');
      expect(fieldText(tester, 'tracker-comment'), 'Friday?');
      await tester.enterText(_key('tracker-comment'), 'Thursday?');
      await enter(tester);
      expect(changes().single, containsPair('entry', 3));
      expect(changes().single, containsPair('delivered', false));
    });

    // Codex review of task 447, round 1, finding 9.
    testWidgets('shown, they stay so while the tab is open', (tester) async {
      final tab = await pumpTab(
        tester,
        answer: task(
          entries: [said('15:50', 'owner', 'make it blue', 'typed')],
        ),
      );
      final path = trackerTabPath(_project, const TrackerNumber(13));
      await tester.tap(_key('tracker-owner-words'));
      await tester.pumpAndSettle();
      expect(feedText(tester), contains('make it blue'));

      // Another tab beside the console, and back.
      await leaveTab(tester);
      tab.book.keepDraftsOf((open) => open == path);
      await showTab(tester, tab.book);
      expect(feedText(tester), contains('make it blue'));

      // Closed, and opened again.
      await leaveTab(tester);
      tab.book.keepDraftsOf((_) => false);
      await showTab(tester, tab.book);
      expect(feedText(tester), isNot(contains('make it blue')));
    });

    // Codex review of task 447, round 2, finding 3.
    testWidgets('an entry saved as it was is not sent again, one that lost '
        'a picture is', (tester) async {
      await pumpTab(
        tester,
        answer: task(
          entries: [
            said('15:53', 'owner', 'Friday?\n\n![](img-1.png)', 'sent'),
          ],
        ),
      );
      await act(tester, 0, 'edit');
      await enter(tester);
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);
      expect(_key('tracker-field-bar'), findsNothing);

      await act(tester, 0, 'edit');
      await tester.tap(_key('tracker-kept-remove-0'));
      await tester.pumpAndSettle();
      await enter(tester);
      expect(changes().single, containsPair('keep', isEmpty));
    });

    // Codex review of task 447, round 1, finding 1.
    testWidgets('an entry answered while it is changed is said to be sent '
        'again', (tester) async {
      await pumpTab(
        tester,
        answer: task(entries: [said('15:53', 'owner', 'Friday?', 'sent')]),
      );
      await act(tester, 0, 'edit');
      await tester.enterText(_key('tracker-comment'), 'Thursday?');
      helper.reply(
        'tracker_task',
        task(
          entries: [
            said('15:53', 'owner', 'Friday?', 'typed'),
            said('15:54', 'session tracker', 'Friday.'),
          ],
        ),
      );
      await listAgain(tester, 2, items: [_item()]);
      await tester.pumpAndSettle();
      expect(feedText(tester), isNot(contains('Friday?')));
      expect(fieldText(tester, 'tracker-comment'), 'Thursday?');

      await enter(tester);
      expect(changes().single, containsPair('text', 'Thursday?'));
      expect(changes().single, containsPair('delivered', false));
    });

    testWidgets('an archived item shows them too', (tester) async {
      archiveOf({
        'v1': [_archivedRow(13, 'Closed', 'done/13-closed')],
      });
      helper.reply('tracker_archived_task', {
        ...task(entries: [said('15:50', 'owner', 'make it blue', 'typed')]),
        'item': {..._item(), 'status': 'done'},
        'row': _archivedRow(13, 'Closed', 'done/13-closed'),
        'archived': true,
      });
      await pumpTab(
        tester,
        list: _list(items: [], archive: 'v1'),
      );
      expect(feedText(tester), isNot(contains('make it blue')));
      await tester.tap(_key('tracker-owner-words'));
      await tester.pumpAndSettle();
      expect(feedText(tester), contains('make it blue'));
    });

    testWidgets('an item with none has no button', (tester) async {
      await pumpTab(tester);
      expect(_key('tracker-owner-words'), findsNothing);
    });

    testWidgets('the field says beforehand that a live session gets what is '
        'written, an epic\'s lead for a task none holds', (tester) async {
      final mine = {..._item(), 'epic': 12};
      final epic = {
        ..._item(isEpic: true, status: 'working'),
        'number': 12,
        'folder': '12-epic',
        'session': 'claude lead',
      };
      final tab = await pumpTab(
        tester,
        list: _list(items: [epic, mine]),
        answer: {
          ...task(entries: [said('15:53', 'owner', 'Friday?', 'sent')]),
          'item': mine,
        },
      );
      expect(find.text(_en.trackerCommentHint), findsOneWidget);
      expect(entryFrames(tester).single.aside, isNot(contains('sent')));

      await leaveTab(tester);
      tab.book.sessions = fakeSessions(live: {'claude lead'});
      await showTab(tester, tab.book);
      expect(find.text(_en.trackerSessionHint), findsOneWidget);
      expect(find.text(_en.trackerCommentHint), findsNothing);
      expect(
        entryFrames(tester).single.aside,
        startsWith('sent to the session · '),
      );

      // Gone, what it did not answer is a comment.
      await leaveTab(tester);
      tab.book.sessions = fakeSessions();
      await showTab(tester, tab.book);
      expect(find.text(_en.trackerCommentHint), findsOneWidget);
    });
  });

  testWidgets("the request and the feed are shown in the window's language", (
    tester,
  ) async {
    final tab = await pumpTab(tester, locale: const Locale('ru'));

    expect(find.text('#13'), findsOneWidget);
    expect(fieldText(tester, 'tracker-task-title'), 'The feed with pictures');
    // Its state in the summary's pill at the right of its line (task 115).
    expect(
      tester
          .widget<TrackerPill>(
            find.descendant(
              of: _key('tracker-heading-state'),
              matching: find.byType(TrackerPill),
            ),
          )
          .words,
      trackerPillWords(
        lookupAppLocalizations(const Locale('ru')),
        TrackerStatus.review,
        accepted: false,
      ),
    );
    // The request first in the feed, the owner's (task 115).
    expect(feedText(tester), startsWith('Pictures in the feed, please.'));
    expect(pageOf(tester).frames.first.mark, '❯');
    // No writer is named: each entry has its sign, the owner's ❯, the
    // tracker's and a verdict's ◇, a session's ⏺ («писать, где трекер,
    // а где агент, где я, не надо», the owner, 2026-11-28).
    final frames = entryFrames(tester);
    expect([for (final frame in frames) frame.mark], ['❯', '◇', '⏺', '◇']);
    expect(feedText(tester), contains('Taken'));
    expect(frames[3].aside!.trim(), endsWith('16:40'));
    // A verdict says itself in its words.
    expect(feedText(tester), contains('возвращено: Too wide'));

    // Every file of the folder is a link, the feed's picture too, but
    // with no ×: its comment's × takes it away («хочу видеть все файлы
    // в шапке», the owner, 2026-12-01, task 43).
    expect(_key('tracker-file-plan.md'), findsOneWidget);
    expect(_key('tracker-file-delete-plan.md'), findsOneWidget);
    expect(_key('tracker-file-img-1.png'), findsOneWidget);
    expect(_key('tracker-file-delete-img-1.png'), findsNothing);
    // As History draws a link: «файлы в шапке показывай, как в беседе.
    // тем же цветом, без подчёркивания» (the owner, 2026-11-29).
    final link = tester
        .widget<Text>(
          find.descendant(
            of: _key('tracker-file-plan.md'),
            matching: find.byType(Text),
          ),
        )
        .style!;
    expect(
      link.color,
      claudeTheme(
        Theme.of(tester.element(_key('tracker-file-plan.md'))).brightness,
      ).link,
    );
    expect(link.decoration, isNot(TextDecoration.underline));
    await tester.tap(_key('tracker-file-plan.md'));
    expect(tab.opened, ['$folder/plan.md']);
  });

  // «убери показ карточки задачи из Беседы, из Задачи, из таба Задачи»
  // (the owner's task 115, 2026-12-05): the buttons of the card stand on
  // the page, no card opens over its title.
  testWidgets('resting on its number and title opens no card', (tester) async {
    await pumpTab(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(10, 590));
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('#13')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(TrackerTaskCard), findsNothing);
    await mouse.moveTo(const Offset(10, 590));
    await tester.pump(const Duration(milliseconds: 300));
  });

  // «название и описание задачи шапкой, которую видно (как сводка
  // в Беседе)» (the owner, 2026-11-28); its request stands in the feed,
  // «таким образом шапка станет меньше» (the owner's task 115, 2026-12-05).
  // Drawn as the Conversation's top since task 261, off the console's grid:
  // the window's face, the number bold in its block's words, the bar of its
  // properties along the bottom of its plate.
  for (final lines in [1, 20]) {
    testWidgets('a heading with $lines lines of request stays as it is', (
      tester,
    ) async {
      await pumpTab(
        tester,
        answer: task(entries: [])
          ..['body'] = [for (var line = 0; line < lines; line++) 'line $line']
              .join('\n')
          ..['files'] = <String>[],
      );
      final rule = tester.getSize(_key('tracker-heading-rule')).height;
      expect(rule, DrawerLine.thickness);
      expect(_key('tracker-heading-gap'), findsNothing);
      expect(_key('tracker-task-request'), findsNothing);
      expect(feedText(tester), startsWith('line 0'));
      expect(feedText(tester), contains('line ${lines - 1}'));
      // The folder, the kind, the epic and the mode on one line of the bar,
      // in that order, in a wide tab.
      final folder = tester.getRect(_key('tracker-task-folder-name'));
      final kind = tester.getRect(_key('tracker-tab-type'));
      final epic = tester.getRect(_key('tracker-tab-epic'));
      final mode = tester.getRect(_key('tracker-tab-mode'));
      expect(kind.left, greaterThan(folder.right));
      expect(epic.left, greaterThanOrEqualTo(kind.right));
      expect(mode.left, greaterThan(epic.right));
      for (final part in [kind, epic, mode]) {
        expect(part.center.dy, closeTo(folder.center.dy, 1));
      }
      expect(_key('tracker-heading-mark'), findsNothing);
      expect(_key('tracker-task-type-none'), findsOneWidget);
      final context = tester.element(_key('tracker-heading'));
      final number = tester.widget<Text>(find.text('#13'));
      expect(number.style!.fontWeight, FontWeight.w700);
      expect(number.style!.fontSize, 13);
      expect(number.style!.fontFamily, isNot(consoleTextStyle.fontFamily));
      expect(
        number.style!.color,
        trackerItemPaint(
          context,
          null,
          trackerTabPath(_project, TrackerNumber(13)),
        ).words(Theme.of(context).brightness),
      );
      // A task without a kind has the feature's sign, in the palette's sky
      // as is, dim (the owner's task 126, 2026-12-05).
      final sky = sectionHueColour(
        SectionHue.sky,
        Theme.of(context).brightness,
      );
      expect(
        tester
            .widget<AgentMark>(
              find.descendant(
                of: _key('tracker-task-type-none'),
                matching: find.byType(AgentMark),
              ),
            )
            .color,
        sky,
      );
      // The feed starts right under its line.
      expect(
        tester.getTopLeft(_key('tracker-feed')).dy,
        moreOrLessEquals(
          tester.getBottomLeft(_key('tracker-heading')).dy,
          epsilon: 0.01,
        ),
      );
    });
  }

  // «верни предел в 480 точек для высоты»: a high feed holds a picture to
  // 480 points, to a whole row of the grid.
  testWidgets('a picture stands no higher than 480 in a high feed', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    File('$folder/img-1.png').writeAsBytesSync(_pngOf(300, 3000));
    await pumpTab(tester);
    final cell = consoleCell();
    expect(
      tester.getSize(_key('tracker-image-2-img-1.png')).height,
      closeTo((480 / cell.height).floor() * cell.height, 0.01),
    );
  });

  testWidgets('an image link shows the picture', (tester) async {
    // Taller than the feed.
    File('$folder/img-1.png').writeAsBytesSync(_pngOf(300, 3000));
    final tab = await pumpTab(tester);

    final picture = tester.widget<Image>(_key('tracker-image-2-img-1.png'));
    // Decoded at the size it stands at.
    final file = picture.image as SmallerFileImage;
    expect(file.file.path, '$folder/img-1.png');
    expect(feedText(tester), contains('Done:'));
    // No higher than the feed less two lines of words: «вертикальная
    // картинка не должна быть больше высоты всего пространства чата
    // (за минусом двух строк текста)», to a whole row.
    final feed = tester.getSize(_key('tracker-feed')).height;
    final line = pitchOf(tester);
    expect(line, closeTo(consoleCell().height, 0.01));
    expect(
      tester.getSize(_key('tracker-image-2-img-1.png')).height,
      // Less a blank line over the first entry and one under the last.
      moreOrLessEquals(
        ((feed - 4 * line) / line).floor() * line,
        epsilon: 0.01,
      ),
    );

    // A click opens the picture beside the console.
    await clickAt(tester, tester.getCenter(_key('tracker-image-2-img-1.png')));
    expect(tab.opened, ['$folder/img-1.png']);
  });

  // The owner's word of 2026-11-20: «сделай снова картинки и сообщение
  // к ним одним сообщением. но сделай это какой-то красивой плиткой».
  // A sign before each entry, a blank line between any two.
  testWidgets('pictures stand as tiles over the words, each entry signed', (
    tester,
  ) async {
    // Large enough for a tile: no picture is blown up past its size.
    File('$folder/img-1.png').writeAsBytesSync(_pngOf(300, 300));
    File('$folder/img-2.png').writeAsBytesSync(_pngOf(300, 300));
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 15:52',
            'author': 'owner',
            'text': '![](img-1.png) ![](img-2.png) $_long',
          },
          {'at': '2026-11-19 15:53', 'author': 'owner', 'text': 'And more'},
          {'at': '2026-11-19 16:10', 'author': 'session x', 'text': 'Seen'},
          {'at': '2026-11-19 16:15', 'author': 'session x', 'text': 'Done'},
          {'at': '2026-11-19 16:21', 'author': 'session x', 'text': 'Later'},
        ],
      ),
    );
    Rect at(String key) => tester.getRect(_key(key));
    final cell = consoleCell();

    // One entry: the pictures as tiles, the words under them.
    for (final name in ['img-1.png', 'img-2.png']) {
      expect(
        find.ancestor(
          of: _key('tracker-image-0-$name'),
          matching: _key('tracker-mosaic-0'),
        ),
        findsOneWidget,
      );
    }
    expect(feedText(tester), contains(_long));
    // Two squares share a row, together in the middle of the mosaic: «пусть
    // они будут вместе, прижаты друг к другу, но вместе группой
    // и центрируются».
    final one = at('tracker-image-0-img-1.png');
    final two = at('tracker-image-0-img-2.png');
    final mosaic = at('tracker-mosaic-0');
    expect(one.top, two.top);
    expect(one.width, lessThanOrEqualTo(300));
    expect(wordsOf(tester, 0).top, greaterThanOrEqualTo(mosaic.bottom - 0.01));
    // In the room at the entry's top.
    expect(
      mosaic.top,
      moreOrLessEquals(
        wordsOf(tester, 0).top - entryFrames(tester)[0].room * pitchOf(tester),
        epsilon: 0.01,
      ),
    );
    expect(two.left - one.right, closeTo(1, 0.01));
    // Each tile, the point between them in it, and the mosaic stand in
    // whole cells of the grid: «при показе картинок подгоняй их размер под
    // матрицу ячеек» (the owner, 2026-11-28).
    for (final rect in [
      at('tracker-tile-0-img-1.png'),
      at('tracker-tile-0-img-2.png'),
      mosaic,
    ]) {
      _wholeCells(rect.size, cell);
    }
    expect(at('tracker-tile-0-img-1.png').width - one.width, closeTo(1, 0.01));
    expect(at('tracker-tile-0-img-2.png').size, two.size);
    final edge = one.left - mosaic.left;
    expect(edge, greaterThanOrEqualTo(0));
    expect(mosaic.right - two.right, closeTo(edge, 0.01));
    // The tiles and the words in the column after the signs'.
    final feed = at('tracker-feed');
    expect(mosaic.left - feed.left, closeTo(2 * cell.width, 0.01));
    expect(wordsOf(tester, 0).left - feed.left, closeTo(2 * cell.width, 0.01));

    // No bubble and no writer: a sign before every entry, the next of the
    // same writer too, and one blank line between any two.
    expect(
      [for (final frame in entryFrames(tester)) frame.mark],
      ['❯', '❯', '⏺', '⏺', '⏺'],
    );
    for (var index = 0; index < 4; index++) {
      expect(
        wordsOf(tester, index + 1).top - wordsOf(tester, index).bottom,
        closeTo(cell.height, 0.01),
        reason: 'after entry $index',
      );
    }
  });

  // The owner's word of 2026-11-20: «неполный ряд центрируй».
  testWidgets('a short row of tiles stands in the middle', (tester) async {
    for (final name in ['img-1.png', 'img-2.png', 'img-3.png']) {
      File('$folder/$name').writeAsBytesSync(_pngOf(280, 180));
    }
    // A feed high enough for two rows at their own size: a lower one
    // stands them in one row, smaller. And wide enough for two across by
    // the column of the time, a date and a time for an entry of another
    // day.
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 15:52',
            'author': 'session x',
            'text': '![](img-1.png) ![](img-2.png) ![](img-3.png)',
          },
        ],
      ),
    );
    final mosaic = tester.getRect(_key('tracker-mosaic-0'));
    final first = tester.getRect(_key('tracker-image-0-img-1.png'));
    final third = tester.getRect(_key('tracker-image-0-img-3.png'));
    final cell = consoleCell();
    // Two over one (three do not fit across at their size), the one at its
    // own size, to a cell, in the middle, to a cell.
    expect(third.top, greaterThan(first.bottom));
    expect(third.width, closeTo(280, cell.width / 2));
    _wholeCells(third.size, cell);
    expect(third.center.dx, closeTo(mosaic.center.dx, cell.width / 2 + 0.01));
    expect((third.left - mosaic.left) / cell.width, _whole);
    // The rows a point apart, the point in the tiles of the first.
    expect(third.top - first.bottom, closeTo(1, 0.01));
    expect(
      tester.getRect(_key('tracker-tile-0-img-1.png')).bottom,
      closeTo(third.top, 0.01),
    );
  });

  // «при показе картинок подгоняй их размер под матрицу ячеек» (the owner,
  // 2026-11-28): a picture alone stands in whole cells, and a window
  // narrower than it shrinks it to the whole columns of its words.
  for (final (width, held) in [(1400.0, 'at 600'), (520.0, 'by the window')]) {
    testWidgets('a wide picture stands in whole cells, held $held', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      File('$folder/img-1.png').writeAsBytesSync(_pngOf(1000, 300));
      await pumpTab(
        tester,
        answer: task(
          entries: [
            {
              'at': '2026-11-19 16:10',
              'author': 'session x',
              'text': '![](img-1.png)',
            },
          ],
        ),
      );
      final cell = consoleCell();
      final picture = tester.getRect(_key('tracker-image-0-img-1.png'));
      _wholeCells(picture.size, cell);
      // Its proportion kept to a cell.
      expect(picture.height, closeTo(picture.width * 0.3, cell.height));
      // The words' column: from the signs' to the time's, less the two
      // cells before the time.
      final columns = (tester.getSize(_key('tracker-feed')).width / cell.width)
          .floor();
      final words =
          trackerPictureColumns(columns, entryFrames(tester).single.aside!) *
          cell.width;
      final across = (math.min(600, words) / cell.width + 1e-6).floor();
      expect(picture.width, closeTo(across * cell.width, 0.01));
      if (width < 1000) expect(words, lessThan(600));
    });
  }

  testWidgets('Enter sends a comment, Shift-Enter breaks the line', (
    tester,
  ) async {
    await pumpTab(tester);
    await tester.enterText(_key('tracker-comment'), 'one');
    await enter(tester, shift: true);
    expect(fieldText(tester, 'tracker-comment'), 'one\n');
    expect(changes(), isEmpty);

    await tester.enterText(_key('tracker-comment'), 'one\ntwo');
    await tester.runAsync(() async {
      await enter(tester);
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();

    expect(changes(), [
      {'kind': 'comment', 'number': 13, 'text': 'one\ntwo', 'delivered': false},
    ]);
    expect(fieldText(tester, 'tracker-comment'), isEmpty);
  });

  // «можем мы сделать курсор как в консоли - серым немигающим
  // прямоугольником? везде, где у нас используется консольный внешний вид»
  // (the owner, 2026-12-01, task 50).
  // The comment field stands on the console's grid, its cursor the
  // console's; the heading's fields in the window's face, the cursor a
  // field's own (task 261).
  testWidgets('the comment field wears the console\'s cursor, the heading\'s '
      'their own', (tester) async {
    await pumpTab(tester);
    await tester.tap(_key('tracker-task-tags-edit'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(_key('tracker-comment')).showCursor, false);
    expect(
      find.ancestor(
        of: _key('tracker-comment'),
        matching: find.byType(ConsoleCaret),
      ),
      findsOneWidget,
    );
    void ownCursor(String key) {
      expect(
        tester.widget<TextField>(_key(key)).showCursor,
        isNull,
        reason: key,
      );
      expect(
        find.ancestor(of: _key(key), matching: find.byType(ConsoleCaret)),
        findsNothing,
        reason: key,
      );
    }

    ownCursor('tracker-task-title');
    ownCursor('tracker-task-tags');
    await openFolder(tester);
    ownCursor('tracker-task-folder');
  });

  // «сейчас при добавлении новой строки в "Что надо сделать" поле не
  // скроллится - курсор уходит за нижнюю границу поля» (the owner,
  // 2026-12-01, task 50): Shift-Enter put its line break in from outside
  // the field, and a field scrolls to its cursor only on what is typed.
  for (final (key, lines) in [('tracker-comment', 8)]) {
    testWidgets('Shift-Enter past the bottom of $key scrolls to the cursor', (
      tester,
    ) async {
      await pumpTab(tester);
      await tester.enterText(
        _key(key),
        [for (var line = 0; line < lines; line++) 'line $line'].join('\n'),
      );
      await tester.pumpAndSettle();
      final editable = tester
          .state<EditableTextState>(
            find.descendant(of: _key(key), matching: find.byType(EditableText)),
          )
          .renderEditable;
      expect(editable.offset.pixels, 0);

      await enter(tester, shift: true);
      await enter(tester, shift: true);
      await tester.pumpAndSettle();

      expect(fieldText(tester, key), endsWith('line ${lines - 1}\n\n'));
      expect(editable.offset.pixels, greaterThan(0));
      final caret = editable.getLocalRectForCaret(editable.selection!.extent);
      expect(caret.top, greaterThanOrEqualTo(-0.01));
      expect(caret.bottom, lessThanOrEqualTo(editable.size.height + 0.01));
    });
  }

  // «поле комментария, ответа на запись и правки … растут от одной строки
  // до восьми, как промпт» (the owner's task 209, 2026-12-10), in place of
  // «в три строки» (2026-11-30).
  testWidgets('the comment field stands one line, grows to eight', (
    tester,
  ) async {
    await pumpTab(tester);
    final pitch = pitchOf(tester);
    double field() => tester.getSize(_key('tracker-comment')).height;

    expect(field(), closeTo(pitch, 0.01));
    await tester.enterText(_key('tracker-comment'), 'one');
    await tester.pump();
    expect(field(), closeTo(pitch, 0.01));
    await tester.enterText(_key('tracker-comment'), 'one\ntwo\nthree\nfour');
    await tester.pump();
    expect(field(), closeTo(4 * pitch, 0.01));
    await tester.enterText(
      _key('tracker-comment'),
      List.generate(12, (i) => '$i').join('\n'),
    );
    await tester.pump();
    expect(field(), closeTo(8 * pitch, 0.01));
  });

  // A hint wrapped on a narrow tab held its height under a line of words:
  // the field holds it only while empty (`maintainHintSize: false`).
  testWidgets('on a narrow tab the hint wraps, a line of words stands one '
      'line high', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpTab(tester);
    final cell = consoleCell();
    double field() => tester.getSize(_key('tracker-comment')).height;

    expect(field(), greaterThan(1.5 * cell.height));
    await tester.enterText(_key('tracker-comment'), 'one');
    await tester.pump();
    expect(field(), closeTo(cell.height, 0.01));
  });

  testWidgets('a comment sent takes a feed scrolled up to its bottom', (
    tester,
  ) async {
    await pumpTab(tester, answer: task(entries: _entries(30)));
    await tester.drag(_key('tracker-feed'), const Offset(0, 600));
    await tester.pumpAndSettle();
    final feed = tester.getRect(_key('tracker-feed'));
    expect(wordsOf(tester, 29).top, greaterThan(feed.bottom));

    helper.reply('tracker_task', task(entries: _entries(31)));
    await tester.enterText(_key('tracker-comment'), 'one');
    await tester.runAsync(() async {
      await enter(tester);
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();

    final last = wordsOf(tester, 30);
    expect(last.top, greaterThanOrEqualTo(feed.top));
    expect(last.bottom, lessThanOrEqualTo(feed.bottom));
  });

  testWidgets(
    'a pasted image waits under the field and goes with the comment',
    (tester) async {
      await pumpTab(tester);
      Directory(pastes).createSync();
      final pasted = '$pastes/paste-1.png';
      File(pasted).writeAsBytesSync(_png);
      final asked = <String>[];
      clipboard(tester, image: pasted, asked: asked);

      await tester.tap(_key('tracker-comment'));
      await commandV(tester);

      expect(asked, [pastes]);
      expect(_key('tracker-pasted'), findsOneWidget);
      expect(fieldText(tester, 'tracker-comment'), isEmpty);

      await tester.enterText(_key('tracker-comment'), 'see');
      helper.hold('tracker_change');
      await enter(tester);
      expect(changes(), [
        {
          'kind': 'comment',
          'number': 13,
          'text': 'see',
          'images': [pasted],
          'delivered': false,
        },
      ]);
      // The helper copies the file before it answers: it is kept till then.
      expect(File(pasted).existsSync(), isTrue);

      await tester.runAsync(() async {
        helper.letGo('tracker_change');
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();

      expect(File(pasted).existsSync(), isFalse);
      expect(_key('tracker-pasted'), findsNothing);
    },
  );

  /// A picture written by the host into the paste folder and pasted.
  Future<String> pastePicture(WidgetTester tester, {String name = 'p'}) async {
    Directory(pastes).createSync(recursive: true);
    final pasted = '$pastes/paste-$name.png';
    File(pasted).writeAsBytesSync(_png);
    clipboard(tester, image: pasted);
    await tester.tap(_key('tracker-comment'));
    await commandV(tester);
    return pasted;
  }

  Future<void> answered(
    WidgetTester tester,
    Future<void> Function() act,
  ) async {
    await tester.runAsync(() async {
      await act();
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
  }

  // «внизу сделай поле ввода комментария тоже в стиле Беседы/Консоли»
  // (the owner, 2026-11-28): the field is the console's line of input, on
  // the ground of the owner's words, ❯ before it, a whole line at a time.
  for (final lines in [3, 5]) {
    testWidgets('a comment of $lines lines stands in whole rows', (
      tester,
    ) async {
      await pumpTab(tester);
      final cell = consoleCell();
      await tester.enterText(
        _key('tracker-comment'),
        [for (var line = 0; line < lines; line++) 'line $line'].join('\n'),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getSize(_key('tracker-comment')).height,
        closeTo(lines * cell.height, 0.01),
      );
      // A rule over and under it, a line each, in the owner's colour, and
      // no grey ground (task 209): the field is as high as its lines.
      expect(
        tester.getSize(_key('tracker-field')).height,
        closeTo((lines + 2) * cell.height, 0.01),
      );
      final frame = find.byKey(const ValueKey('tracker-field'));
      final owner = drawerLineColours(Brightness.light, historyPaint).line;
      final rules = find.descendant(
        of: frame,
        matching: find.byType(PromptRule),
      );
      expect(rules, findsNWidgets(2));
      for (final rule in tester.widgetList<PromptRule>(rules)) {
        expect(rule.colour, owner);
      }
      expect(
        tester.getRect(rules.first).width,
        tester.getRect(frame).width,
        reason: 'the whole width',
      );
      expect(
        find.descendant(
          of: frame,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ColoredBox &&
                widget.color == promptGround(Brightness.light),
          ),
        ),
        findsNothing,
      );
      expect(
        tester.widget<Text>(_key('tracker-field-mark')).style!.color,
        timeColour(Brightness.light, owner),
      );
      final comment = tester.widget<TextField>(_key('tracker-comment'));
      expect(comment.decoration!.border, InputBorder.none);
      expect(comment.style!.letterSpacing, 0);
      // ❯ in the column of signs at the edge, the words after it.
      final feed = tester.getRect(_key('tracker-feed'));
      expect(tester.widget<Text>(_key('tracker-field-mark')).data, '❯');
      expect(
        tester.getTopLeft(_key('tracker-field-mark')).dx,
        moreOrLessEquals(feed.left, epsilon: 0.01),
      );
      expect(
        tester.getTopLeft(_key('tracker-comment')).dx,
        moreOrLessEquals(feed.left + 2 * cell.width, epsilon: 0.01),
      );
      // Right under the feed, its rule first.
      expect(
        tester.getTopLeft(_key('tracker-field')).dy,
        moreOrLessEquals(feed.bottom, epsilon: 0.01),
      );
      expect(
        tester.getTopLeft(_key('tracker-comment')).dy,
        moreOrLessEquals(feed.bottom + cell.height, epsilon: 0.01),
      );
    });
  }

  testWidgets('a refused comment keeps its picture for the next Enter', (
    tester,
  ) async {
    await pumpTab(tester);
    final pasted = await pastePicture(tester);
    await tester.enterText(_key('tracker-comment'), 'see');
    helper.refuse(
      'tracker_change',
      code: 'tracker_write_failed',
      message: 'Could not write.',
    );
    await answered(tester, () => enter(tester));

    expect(
      find.text(_en.trackerRefused('tracker_write_failed')),
      findsOneWidget,
    );
    expect(_key('tracker-pasted'), findsOneWidget);
    expect(File(pasted).existsSync(), isTrue);
    expect(fieldText(tester, 'tracker-comment'), 'see');

    helper.stopRefusing('tracker_change');
    await answered(tester, () => enter(tester));

    expect(changes().last, {
      'kind': 'comment',
      'number': 13,
      'text': 'see',
      'images': [pasted],
      'delivered': false,
    });
    expect(File(pasted).existsSync(), isFalse);
    expect(_key('tracker-pasted'), findsNothing);
  });

  testWidgets('words typed while a comment goes stay in the field', (
    tester,
  ) async {
    await pumpTab(tester);
    await tester.enterText(_key('tracker-comment'), 'one');
    helper.hold('tracker_change');
    await enter(tester);
    await tester.enterText(_key('tracker-comment'), 'one more');
    await answered(tester, () async => helper.letGo('tracker_change'));

    expect(changes(), [
      {'kind': 'comment', 'number': 13, 'text': 'one', 'delivered': false},
    ]);
    expect(fieldText(tester, 'tracker-comment'), 'one more');
  });

  testWidgets('a picture too large leaves the one waiting, typing clears it', (
    tester,
  ) async {
    final words = lookupAppLocalizations(const Locale('en'));
    await pumpTab(tester);
    final pasted = await pastePicture(tester);
    clipboard(tester, tooLarge: true);
    await commandV(tester);

    expect(find.text(words.trackerImageTooLarge), findsOneWidget);
    expect(_key('tracker-pasted'), findsOneWidget);
    expect(File(pasted).existsSync(), isTrue);

    await tester.enterText(_key('tracker-comment'), 'see');
    await tester.pump();
    expect(find.text(words.trackerImageTooLarge), findsNothing);

    clipboard(tester, tooLarge: true);
    await commandV(tester);
    expect(find.text(words.trackerImageTooLarge), findsOneWidget);
    await tester.tap(_key('tracker-pasted-remove-0'));
    await tester.pumpAndSettle();
    expect(find.text(words.trackerImageTooLarge), findsNothing);
    expect(File(pasted).existsSync(), isFalse);
  });

  testWidgets('the × takes a pasted image away', (tester) async {
    await pumpTab(tester);
    Directory(pastes).createSync();
    final pasted = '$pastes/paste-1.png';
    File(pasted).writeAsBytesSync(_png);
    clipboard(tester, image: pasted);
    await tester.tap(_key('tracker-comment'));
    await commandV(tester);

    await tester.tap(_key('tracker-pasted-remove-0'));
    await tester.pumpAndSettle();

    expect(_key('tracker-pasted'), findsNothing);
    expect(File(pasted).existsSync(), isFalse);
  });

  testWidgets('pictures pasted one after another all go with the comment', (
    tester,
  ) async {
    await pumpTab(tester);
    final first = await pastePicture(tester, name: 'a');
    final second = await pastePicture(tester, name: 'b');
    final third = await pastePicture(tester, name: 'c');

    expect(_key('tracker-pasted-0'), findsOneWidget);
    expect(_key('tracker-pasted-2'), findsOneWidget);

    // The × of the first takes it alone away.
    await tester.tap(_key('tracker-pasted-remove-0'));
    await tester.pumpAndSettle();
    expect(File(first).existsSync(), isFalse);
    expect(_key('tracker-pasted-2'), findsNothing);
    expect(File(second).existsSync(), isTrue);

    await tester.enterText(_key('tracker-comment'), 'see');
    await answered(tester, () => enter(tester));

    expect(changes().last, {
      'kind': 'comment',
      'number': 13,
      'text': 'see',
      'images': [second, third],
      'delivered': false,
    });
    expect(File(second).existsSync(), isFalse);
    expect(File(third).existsSync(), isFalse);
    expect(_key('tracker-pasted'), findsNothing);
  });

  testWidgets('a pasted text is just text', (tester) async {
    await pumpTab(tester);
    clipboard(tester, text: 'hello');

    await tester.tap(_key('tracker-comment'));
    final said = actionsHeard();
    await commandV(tester);

    expect(fieldText(tester, 'tracker-comment'), 'hello');
    expect(_key('tracker-pasted'), findsNothing);
    // The fact of it, and never what.
    expect(
      [for (final line in said) (line['event'], line['by'], line['what'])],
      [('edit_command', 'key', 'paste')],
    );
  });

  testWidgets('a file that is not a picture is pasted as its path', (
    tester,
  ) async {
    await pumpTab(tester);
    clipboard(tester, text: 'notes.txt', files: ['/Users/owner/notes.txt']);

    await tester.tap(_key('tracker-comment'));
    await commandV(tester);

    expect(fieldText(tester, 'tracker-comment'), '/Users/owner/notes.txt');
    expect(_key('tracker-pasted'), findsNothing);
  });

  // Task 282: of the files copied in the Finder the host's own picture
  // took the first alone; a TIFF there is a picture all the same, written
  // by the host as a PNG, not a file for the helper.
  testWidgets('every picture copied in the Finder waits, a TIFF as a picture', (
    tester,
  ) async {
    await pumpTab(tester);
    final shots = [
      for (final name in ['a.png', 'b.jpg', 'c.tiff']) '${scratch.path}/$name',
    ];
    for (final shot in shots) {
      File(shot).writeAsBytesSync(_png);
    }
    final made = '${scratch.path}/made.png';
    File(made).writeAsBytesSync(_png);
    final hostAsked = <String>[];
    clipboard(
      tester,
      image: made,
      files: shots,
      written: (source) {
        hostAsked.add(source);
        return made;
      },
    );

    await tester.tap(_key('tracker-comment'));
    await tester.runAsync(() => commandV(tester));
    // The files go one by one and the TIFF, the host's, last: the folder of
    // pastes is there from the first copy on, so under a loaded run only the
    // third picture under the field says all three were taken.
    for (var i = 0; i < 500; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
      if (_key('tracker-pasted-2').evaluate().isNotEmpty) break;
    }
    await tester.pumpAndSettle();

    expect(hostAsked, [shots.last]);
    expect(_key('tracker-pasted-2'), findsOneWidget);
    expect(_key('tracker-files-waiting'), findsNothing);
    expect(fieldText(tester, 'tracker-comment'), '');
  });

  testWidgets('a picture the disk refused is said under the field', (
    tester,
  ) async {
    await pumpTab(tester);
    clipboard(tester, unwritten: true);

    await tester.tap(_key('tracker-comment'));
    await commandV(tester);

    expect(
      find.text('The picture could not be written to the disk'),
      findsOneWidget,
    );
    expect(_key('tracker-pasted'), findsNothing);
    expect(fieldText(tester, 'tracker-comment'), '');
  });

  // «файлы в комментарии» (the owner, 2026-11-30, task 44): a file waits
  // under the field by its name and goes with the comment by its own path,
  // for the helper to copy; the window never deletes it.
  testWidgets('a file pasted waits under the field and goes with the comment', (
    tester,
  ) async {
    await pumpTab(tester);
    final notes = '${scratch.path}/notes.md';
    final log = '${scratch.path}/run.log';
    File(notes).writeAsStringSync('# notes');
    File(log).writeAsStringSync('log');
    final folder = Directory('${scratch.path}/dir')..createSync();
    clipboard(tester, text: 'notes.md', files: [notes, log, folder.path]);

    await tester.tap(_key('tracker-comment'));
    await commandV(tester);

    expect(_key('tracker-file-waiting-0'), findsOneWidget);
    expect(_key('tracker-file-waiting-1'), findsOneWidget);
    expect(find.text('notes.md'), findsOneWidget);
    // A folder is not copied: its path goes into the words.
    expect(fieldText(tester, 'tracker-comment'), folder.path);

    // The × lets one go; the file itself stays.
    await tester.tap(_key('tracker-file-waiting-remove-1'));
    await tester.pumpAndSettle();
    expect(_key('tracker-file-waiting-1'), findsNothing);
    expect(File(log).existsSync(), isTrue);

    await tester.enterText(_key('tracker-comment'), '');
    await answered(tester, () => enter(tester));
    expect(changes().last, {
      'kind': 'comment',
      'number': 13,
      'text': '',
      'files': [notes],
      'delivered': false,
    });
    expect(File(notes).existsSync(), isTrue);
    expect(_key('tracker-files-waiting'), findsNothing);
  });

  testWidgets('a file past 20 MB is refused under the field', (tester) async {
    await pumpTab(tester);
    final words = lookupAppLocalizations(const Locale('en'));
    final huge = '${scratch.path}/huge.bin';
    File(huge).openSync(mode: FileMode.write)
      ..truncateSync(trackerLargestFile + 1)
      ..closeSync();
    final small = '${scratch.path}/small.txt';
    File(small).writeAsStringSync('x');

    await tester.runAsync(() async {
      expect(
        FileDrop.drop([
          huge,
          small,
        ], tester.getCenter(_key('tracker-task-drop'))),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();

    expect(find.text(words.trackerFileTooLarge('huge.bin')), findsOneWidget);
    expect(_key('tracker-file-waiting-0'), findsOneWidget);
    expect(_key('tracker-file-waiting-1'), findsNothing);
    expect(fieldText(tester, 'tracker-comment'), '');

    // Typing lets the line go.
    await tester.enterText(_key('tracker-comment'), 'see');
    await tester.pumpAndSettle();
    expect(_key('tracker-file-too-large'), findsNothing);
  });

  // «перетаскивание файла-картинки в поле комментария» — «делай».
  testWidgets('files dragged onto the tab are taken as a paste takes them', (
    tester,
  ) async {
    await pumpTab(tester);
    final shot = '${scratch.path}/shot.PNG';
    File(shot).writeAsBytesSync(_png);
    final centre = tester.getCenter(_key('tracker-task-drop'));

    await tester.runAsync(() async {
      expect(FileDrop.drop([shot, '/Users/owner/notes.txt'], centre), isTrue);
      // The picture is copied for real before it waits.
      for (var i = 0; i < 100; i++) {
        final there =
            Directory(pastes).existsSync() &&
            Directory(pastes).listSync().isNotEmpty;
        if (there) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();

    final copies = Directory(pastes).listSync();
    expect(copies, hasLength(1));
    final copy = copies.single.path;
    expect(copy, endsWith('.png'));
    expect(_key('tracker-pasted-0'), findsOneWidget);
    // Another file goes in as its path, as Command-V puts it.
    expect(fieldText(tester, 'tracker-comment'), '/Users/owner/notes.txt');

    await answered(tester, () => enter(tester));
    expect(changes().last, {
      'kind': 'comment',
      'number': 13,
      'text': '/Users/owner/notes.txt',
      'images': [copy],
      'delivered': false,
    });
    // The copy is done with; the owner's own file stays where it was.
    expect(File(copy).existsSync(), isFalse);
    expect(File(shot).existsSync(), isTrue);

    // Let go where no tab takes files, they are nobody's.
    expect(FileDrop.drop([shot], const Offset(-10, -10)), isFalse);
  });

  // The owner's task 647: remarks on places of a mock-up opened from the
  // task go into its comment.
  group('remarks on places', () {
    final words = _en;
    final path = trackerTabPath(_project, const TrackerNumber(13));
    const line = '[Frame 1, login.png](/work/login.png)\nbigger';

    Future<({TrackerBook book, TrackerMarkPlace place})> shown(
      WidgetTester tester,
    ) async {
      final tab = await pumpTab(
        tester,
        drafts: TrackerDrafts(
          '${scratch.path}/tracker-drafts',
          pasteFolder: pastes,
        ),
      );
      final place = TrackerMarkPlace(
        tab.book,
        _project,
        const TrackerNumber(13),
      );
      addTearDown(place.dispose);
      return (book: tab.book, place: place);
    }

    Future<MarkRefusal?> add(
      WidgetTester tester,
      TrackerMarkPlace place, {
      String say = 'bigger',
    }) async {
      final refusal = await tester.runAsync(
        () async =>
            place.add(remarkOn(await pictureOf(100, 80), words: say), words),
      );
      await tester.pumpAndSettle();
      return refusal;
    }

    testWidgets('come into the open field, which goes on with them', (
      tester,
    ) async {
      final (:book, :place) = await shown(tester);
      expect(place.label(words), 'To the comment on #13');
      await tester.enterText(_key('tracker-comment'), 'Look:');
      expect(await add(tester, place), isNull);
      expect(fieldText(tester, 'tracker-comment'), 'Look:\n\n$line');
      expect(_key('tracker-pasted-0'), findsOneWidget);
      // The field's next letter wipes none of it.
      await tester.enterText(_key('tracker-comment'), 'Look!\n\n$line');
      expect(place.marked.single.marks, hasLength(1));
      // The line wiped, the frame goes; back, it comes back.
      await tester.enterText(_key('tracker-comment'), 'Look!');
      await pumpUntilDrawn(tester, () => book.draft(path)!.pictures.isEmpty);
      await tester.pumpAndSettle();
      expect(_key('tracker-pasted-0'), findsNothing);
      await tester.enterText(_key('tracker-comment'), line);
      await pumpUntilDrawn(tester, () => book.draft(path)!.pictures.isNotEmpty);
      await tester.pumpAndSettle();
      expect(_key('tracker-pasted-0'), findsOneWidget);
      expect(Directory(pastes).listSync(), hasLength(1));

      await answered(tester, () => enter(tester));
      expect(changes().last, containsPair('text', line));
      expect(changes().last['images'], hasLength(1));
      expect(fieldText(tester, 'tracker-comment'), '');
      expect(book.draft(path), isNull);
    });

    testWidgets('wait for no entry being edited', (tester) async {
      final (:book, :place) = await shown(tester);
      book.putDraft(
        path,
        const TrackerDraft().withMode(
          edit: const TrackerDraftEdit(
            entry: TrackerEntryName(entry: 1, at: 'a', author: 'b'),
            base: 'was',
          ),
        ),
      );
      expect(await add(tester, place), MarkRefusal.editing);
    });

    testWidgets('wait in the comment while an entry is edited', (tester) async {
      final (:book, :place) = await shown(tester);
      await add(tester, place);
      final draft = book.draft(path)!;
      book.putDraft(
        path,
        draft.withMode(
          edit: const TrackerDraftEdit(
            entry: TrackerEntryName(entry: 1, at: 'a', author: 'b'),
            base: 'was',
            text: 'was',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_key('tracker-comment'), 'now');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(fieldText(tester, 'tracker-comment'), line);
      expect(book.draft(path)!.marked, draft.marked);
      expect(_key('tracker-pasted-0'), findsOneWidget);
    });

    testWidgets('are refused by a full comment and by a task that is gone', (
      tester,
    ) async {
      final (:book, :place) = await shown(tester);
      book.keepDraft(
        path,
        text: '',
        pictures: [for (var i = 0; i < trackerMostPictures; i++) '/p$i.png'],
      );
      expect(await add(tester, place), MarkRefusal.pictures);
      final gone = TrackerMarkPlace(book, _project, const TrackerNumber(999));
      addTearDown(gone.dispose);
      expect(await add(tester, gone), MarkRefusal.gone);
    });

    testWidgets('sent as their frames are drawn, the comment goes with them, '
        'the tab left meanwhile', (tester) async {
      final (:book, :place) = await shown(tester);
      await add(tester, place);
      await add(tester, place, say: 'red');
      final old = book.draft(path)!.pictures.single;
      await tester.enterText(
        _key('tracker-comment'),
        '[Frame 2, login.png](/work/login.png)\nred',
      );
      await enter(tester);
      expect(changes(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpUntilDrawn(tester, () => changes().isNotEmpty);
      final sent = changes().single;
      expect(sent['text'], startsWith('[Frame 2, '));
      expect(sent['images'], hasLength(1));
      expect(sent['images'], isNot(contains(old)));
      await pumpUntilDrawn(tester, () => book.draft(path) == null);
      expect(Directory(pastes).listSync(), isEmpty);
    });

    testWidgets('sent right after a remark was added, the comment waits for '
        'it', (tester) async {
      final (:book, :place) = await shown(tester);
      await add(tester, place);
      // The keys in the field.
      await tester.enterText(_key('tracker-comment'), line);
      await tester.runAsync(() async {
        final picture = await pictureOf(100, 80);
        unawaited(place.add(remarkOn(picture, words: 'red'), words));
      });
      expect(fieldText(tester, 'tracker-comment'), line);
      await enter(tester);
      await enter(tester);
      expect(changes(), isEmpty);
      await pumpUntilDrawn(tester, () => changes().isNotEmpty);
      await answered(tester, () async {});
      expect(fieldText(tester, 'tracker-comment'), '');
      expect(book.draft(path), isNull);
      expect(
        changes().single['text'],
        '$line\n\n[Frame 2, login.png](/work/login.png)\nred',
      );
      expect(changes().single['images'], hasLength(1));
    });

    testWidgets('not drawn, the comment stays and says why', (tester) async {
      final (:book, :place) = await shown(tester);
      await add(tester, place);
      await add(tester, place, say: 'red');
      File(book.draft(path)!.marked.single.clean).deleteSync();
      await tester.enterText(_key('tracker-comment'), line);
      await enter(tester);
      await pumpUntilDrawn(tester, () => !book.sendingDraftOf(path));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);
      expect(fieldText(tester, 'tracker-comment'), line);
      expect(find.text(words.pictureUnwritten), findsOneWidget);
      expect(_key('tracker-pasted-0'), findsOneWidget);
    });

    testWidgets('the × of their picture takes their lines', (tester) async {
      final (:book, :place) = await shown(tester);
      await add(tester, place);
      await tester.tap(_key('tracker-pasted-remove-0'));
      await tester.pumpAndSettle();
      expect(fieldText(tester, 'tracker-comment'), 'bigger');
      expect(book.draft(path)!.pictures, isEmpty);
    });
  });

  // In a low tab fifteen lines of pictures over the comment field pushed
  // it past the tab's bottom: the pictures waiting stand a third of the
  // tab high at most, and the field its line (task 209).
  testWidgets('pictures waiting stand a third of a low tab', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpTab(
      tester,
      answer: task(entries: [])
        ..['body'] = [for (var line = 0; line < 6; line++) 'line $line']
            .join('\n'),
    );
    final shots = [for (var i = 0; i < 12; i++) '${scratch.path}/shot-$i.png'];
    for (final shot in shots) {
      File(shot).writeAsBytesSync(_png);
    }
    await tester.runAsync(() async {
      expect(
        FileDrop.drop(shots, tester.getCenter(_key('tracker-task-drop'))),
        isTrue,
      );
      for (var i = 0; i < 200; i++) {
        final there =
            Directory(pastes).existsSync() &&
            Directory(pastes).listSync().length >= shots.length;
        if (there) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final cell = consoleCell();
    final tab = tester.getRect(_key('tracker-task-drop'));
    final thumbs = tester.getSize(_key('tracker-thumbs')).height;
    expect(thumbs, lessThanOrEqualTo(tab.height / 3));
    expect(thumbs / cell.height, closeTo((thumbs / cell.height).round(), 0.01));
    expect(
      tester.getSize(_key('tracker-comment')).height,
      closeTo(cell.height, 0.01),
    );
    expect(
      tester.getRect(_key('tracker-field')).bottom,
      lessThanOrEqualTo(tab.bottom + 0.01),
    );
  });

  // «подними до 64 и пусть окно само говорит про предел»: 17 pictures got
  // «Invalid saqlume request payload» from the helper.
  testWidgets('a comment takes 64 pictures, and says so of the rest', (
    tester,
  ) async {
    // A tab high enough for the fifteen lines: a low one gives them a third
    // of itself, see «pictures waiting stand a third of a low tab».
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpTab(tester);
    final shots = [
      for (var i = 0; i < trackerMostPictures + 2; i++)
        '${scratch.path}/shot-$i.png',
    ];
    for (final shot in shots) {
      File(shot).writeAsBytesSync(_png);
    }
    await tester.runAsync(() async {
      expect(
        FileDrop.drop(shots, tester.getCenter(_key('tracker-task-drop'))),
        isTrue,
      );
      for (var i = 0; i < 200; i++) {
        final there =
            Directory(pastes).existsSync() &&
            Directory(pastes).listSync().length >= trackerMostPictures;
        if (there) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();

    expect(Directory(pastes).listSync(), hasLength(trackerMostPictures));
    // The thumbnails stand scrolled down to the last pasted: «при вставке
    // картинок поле с картинками сейчас не скроллится вниз».
    final thumbs = tester.state<ScrollableState>(
      find.descendant(
        of: _key('tracker-thumbs'),
        matching: find.byType(Scrollable),
      ),
    );
    expect(thumbs.position.maxScrollExtent, greaterThan(0));
    expect(thumbs.position.pixels, thumbs.position.maxScrollExtent);
    expect(_key('tracker-pasted-${trackerMostPictures - 1}'), findsOneWidget);
    expect(_key('tracker-pasted-$trackerMostPictures'), findsNothing);
    expect(
      find.text('A comment holds 64 pictures at most: the rest were not added'),
      findsOneWidget,
    );

    // They scroll in two rows and a half, the feed and the field kept:
    // «желтая полоса внизу». Fifteen lines of the grid: two thumbnails of
    // five and a half, and the lines between.
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(_key('tracker-thumbs')).height,
      closeTo(15 * consoleCell().height, 0.01),
    );
    expect(tester.getSize(_key('tracker-feed')).height, greaterThan(100));

    // A picture let go makes room, and the words go.
    await tester.ensureVisible(_key('tracker-pasted-remove-0'));
    await tester.pumpAndSettle();
    await tester.tap(_key('tracker-pasted-remove-0'));
    await tester.pumpAndSettle();
    expect(_key('tracker-image-too-many'), findsNothing);
  });

  // «можем предлагать уменьшить картинку?» (2026-11-20).
  testWidgets('a picture too large is offered smaller', (tester) async {
    final words = lookupAppLocalizations(const Locale('en'));
    await pumpTab(tester);
    final big = '${scratch.path}/big.jpg';
    File(big).openSync(mode: FileMode.write)
      ..truncateSync(trackerLargestImage + 1)
      ..closeSync();
    Directory(pastes).createSync(recursive: true);
    final shrunk = '$pastes/shrunk-1.jpg';
    File(shrunk).writeAsBytesSync(_png);
    final asked = <Object?>[];
    clipboard(tester, shrunk: shrunk, shrinkAsked: asked);

    await tester.runAsync(() async {
      FileDrop.drop([big], tester.getCenter(_key('tracker-task-drop')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();
    expect(find.text(words.trackerImageTooLarge), findsOneWidget);
    expect(_key('tracker-pasted'), findsNothing);

    await tester.tap(_key('tracker-image-shrink'));
    await tester.pumpAndSettle();

    expect(asked, [
      {'folder': pastes, 'source': big},
    ]);
    expect(_key('tracker-pasted-0'), findsOneWidget);
    expect(_key('tracker-image-too-large'), findsNothing);
    // The owner's own file is not touched.
    expect(File(big).existsSync(), isTrue);
  });

  testWidgets('a pasted picture that cannot be made smaller says so', (
    tester,
  ) async {
    final words = lookupAppLocalizations(const Locale('en'));
    await pumpTab(tester);
    final asked = <Object?>[];
    clipboard(tester, tooLarge: true, shrinkAsked: asked);
    await tester.tap(_key('tracker-comment'));
    await commandV(tester);

    await tester.tap(_key('tracker-image-shrink'));
    await tester.pumpAndSettle();

    // The clipboard's picture: no file named.
    expect(asked, [
      {'folder': pastes},
    ]);
    expect(find.text(words.trackerImageShrinkFailed), findsOneWidget);
    expect(_key('tracker-image-shrink'), findsNothing);
    expect(_key('tracker-pasted'), findsNothing);
  });

  /// The picture the host kept as it refused it is the one made smaller,
  /// by its path: not whatever the clipboard holds by then, nor the one
  /// another comment refused since (task 416 and its review).
  testWidgets('a pasted picture refused is made smaller by the copy the '
      'host kept', (tester) async {
    await pumpTab(tester);
    Directory(pastes).createSync(recursive: true);
    final kept = '$pastes/refused-1.png';
    final shrunk = '$pastes/shrunk-1.jpg';
    File(shrunk).writeAsBytesSync(_png);
    final pasteAsked = <Object?>[];
    final asked = <Object?>[];
    clipboard(
      tester,
      tooLarge: true,
      pasteAsked: pasteAsked,
      shrunk: shrunk,
      shrinkAsked: asked,
      kept: () => kept,
    );
    await tester.tap(_key('tracker-comment'));
    await commandV(tester);

    expect(pasteAsked, [
      {'folder': pastes, 'keep': 'true'},
    ]);
    await tester.tap(_key('tracker-image-shrink'));
    await tester.pumpAndSettle();

    expect(asked, [
      {'folder': pastes, 'source': kept},
    ]);
    expect(_key('tracker-pasted-0'), findsOneWidget);
    expect(_key('tracker-image-too-large'), findsNothing);
  });

  /// Each copy the host kept of a picture refused is a picture of 20 MB and
  /// more: it goes as its offer goes, not a month on with the folder's
  /// sweep (review of task 416, round 2).
  testWidgets('the copy the host kept goes with the offer to make it '
      'smaller', (tester) async {
    await pumpTab(tester);
    Directory(pastes).createSync(recursive: true);
    var copies = 0;
    String keep() {
      final path = '$pastes/refused-${++copies}.png';
      File(path).writeAsBytesSync(_png);
      return path;
    }

    clipboard(tester, tooLarge: true, kept: keep);
    await tester.tap(_key('tracker-comment'));
    await commandV(tester);
    expect(File('$pastes/refused-1.png').existsSync(), isTrue);

    // Refused again: the copy of the first goes, the second's stays.
    await commandV(tester);
    expect(File('$pastes/refused-1.png').existsSync(), isFalse);
    expect(File('$pastes/refused-2.png').existsSync(), isTrue);

    // The words changed, the offer goes, and the copy with it.
    await tester.enterText(_key('tracker-comment'), 'one');
    await tester.pumpAndSettle();
    expect(_key('tracker-image-too-large'), findsNothing);
    expect(File('$pastes/refused-2.png').existsSync(), isFalse);

    // A file of the owner's refused is never taken for a copy.
    final owners = '${scratch.path}/refused-big.png';
    File(owners).openSync(mode: FileMode.write)
      ..truncateSync(trackerLargestImage + 1)
      ..closeSync();
    await tester.runAsync(() async {
      FileDrop.drop([owners], tester.getCenter(_key('tracker-task-drop')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();
    expect(_key('tracker-image-too-large'), findsOneWidget);
    await tester.enterText(_key('tracker-comment'), 'one two');
    await tester.pumpAndSettle();
    expect(File(owners).existsSync(), isTrue);
  });

  testWidgets('a too large image is refused in the field', (tester) async {
    final words = lookupAppLocalizations(const Locale('en'));
    await pumpTab(tester);
    Directory(pastes).createSync();
    final pasted = '$pastes/paste-1.png';
    File(pasted).openSync(mode: FileMode.write)
      ..truncateSync(trackerLargestImage + 1)
      ..closeSync();
    clipboard(tester, image: pasted);

    await tester.tap(_key('tracker-comment'));
    await commandV(tester);

    expect(find.text(words.trackerImageTooLarge), findsOneWidget);
    expect(_key('tracker-pasted'), findsNothing);
    expect(File(pasted).existsSync(), isFalse);
    expect(changes(), isEmpty);
  });

  // «выведи название папки и сделай сразу возможность редактирования»
  // (the owner, 2026-11-28).
  testWidgets('the folder stands under the title, renamed in place', (
    tester,
  ) async {
    await pumpTab(tester);
    expect(folderName(tester), 'feed');
    expect(find.text('13-'), findsOneWidget);
    // A title of its own that the folder does not follow offers nothing:
    // the title was not changed here.
    expect(_key('tracker-rename-offer'), findsNothing);

    // The helper renames it: the task read next is in the new folder.
    helper.reply('tracker_task', {
      ...task(),
      'item': {..._item(), 'folder': '13-novoe-imya'},
    });
    await openFolder(tester);
    await tester.enterText(_key('tracker-task-folder'), 'Новое имя!');
    await answered(
      tester,
      () => tester.testTextInput.receiveAction(TextInputAction.done),
    );
    // Made a slug as the helper makes it.
    expect(changes(), [
      {'kind': 'rename_folder', 'number': 13, 'slug': 'novoe-imya'},
    ]);
    expect(folderName(tester), 'novoe-imya');
  });

  // «добавить задачам теги. при нажатии на тег, показывать все задачи по
  // этому тегу» (task 30 of the tracker, 2026-11-30).
  testWidgets('the tags stand after the folder, changed in place, a press '
      'on one narrows the panel to it', (tester) async {
    final tab = await pumpTab(
      tester,
      answer: {
        ...task(),
        'item': {
          ..._item(),
          'tags': ['ui', 'db'],
        },
      },
    );
    expect(find.text('ui'), findsOneWidget);
    // On the folder's line of the bar, after the name: no line of their
    // own.
    expect(
      tester.getCenter(find.text('ui')).dy,
      closeTo(tester.getCenter(_key('tracker-task-folder-name')).dy, 1),
    );
    expect(
      tester.getTopLeft(find.text('ui')).dx,
      greaterThan(tester.getTopRight(_key('tracker-task-folder-name')).dx),
    );

    await tester.tap(_key('tracker-task-tag-db'));
    await tester.pumpAndSettle();
    expect(tab.book.tags(_project), {'db'});

    await tester.tap(_key('tracker-task-tags-edit'));
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'tracker-task-tags'), 'ui, db');
    // Esc lets them go as they were.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_key('tracker-task-tags'), findsNothing);
    expect(changes(), isEmpty);

    await tester.tap(_key('tracker-task-tags-edit'));
    await tester.pumpAndSettle();
    await tester.enterText(_key('tracker-task-tags'), '#ui, Login,, ui');
    await answered(
      tester,
      () => tester.testTextInput.receiveAction(TextInputAction.done),
    );
    // What was typed: the helper alone makes it tags.
    expect(changes(), [
      {
        'kind': 'set_tags',
        'number': 13,
        'tags': ['#ui', 'Login', 'ui'],
      },
    ]);
    expect(_key('tracker-task-tags'), findsNothing);
  });

  // A narrow tab in Russian: the number, the folder's name and the tags
  // overflowed their line, «add tags» out of reach (task 242). The bar
  // wraps its groups (task 261); the tab is the centre's, 480 at least.
  for (final width in [380.0, 420.0, 480.0]) {
    for (final tags in [
      <String>[],
      ['интерфейс', 'база-данных'],
    ]) {
      testWidgets('on a tab $width wide in Russian the bar fits, the tags\' '
          'press in reach${tags.isEmpty ? '' : ' (with tags)'}', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(Size(width, 600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpTab(
          tester,
          locale: const Locale('ru'),
          answer: {
            ...task(),
            'item': {
              ..._item(),
              'folder': '13-ochen-dlinnoe-imya-papki-zadachi',
              'tags': tags,
            },
          },
        );
        expect(tester.takeException(), isNull);
        final press = _key('tracker-task-tags-edit');
        expect(press.hitTestable(), findsOneWidget);
        expect(tester.getRect(press).right, lessThanOrEqualTo(width + 0.01));
        await tester.tap(press);
        await tester.pumpAndSettle();
        expect(_key('tracker-task-tags'), findsOneWidget);
      });
    }
  }

  // Tags past the bar's two lines took «+» with them, the last of the
  // lines clipped (review of task 242).
  testWidgets('with six long tags in Russian on a tab 480 wide, «+» is in '
      'reach', (tester) async {
    await tester.binding.setSurfaceSize(const Size(480, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final row = {
      ..._item(),
      'folder': '13-ochen-dlinnoe-imya-papki-zadachi',
      'tags': [
        'пользовательский-интерфейс',
        'проверка-состояния-данных',
        'интеграция-с-внешними-сервисами',
        'обработка-событий-консоли',
        'межпроцессное-взаимодействие',
        'настройка-панели-инструментов',
      ],
    };
    await pumpTab(
      tester,
      locale: const Locale('ru'),
      answer: {...task(), 'item': row},
      list: _list(items: [row]),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(_key('tracker-task-tag-line')).height,
      lessThanOrEqualTo(2 * 20 + 2 + 0.01),
    );
    final press = _key('tracker-task-tags-edit');
    expect(press.hitTestable(), findsOneWidget);
    expect(tester.getRect(press).right, lessThanOrEqualTo(480 + 0.01));
    await tester.tap(press);
    await tester.pumpAndSettle();
    expect(_key('tracker-task-tags'), findsOneWidget);
  });

  // Codex's review of task 30 (2026-11-30).
  testWidgets('a press on the tag shown shows all again, the tab marking it', (
    tester,
  ) async {
    final tab = await pumpTab(
      tester,
      answer: {
        ...task(),
        'item': {
          ..._item(),
          'tags': ['ui', 'db'],
        },
      },
    );
    // In the accent while the list is narrowed to it, framed.
    final accent = Theme.of(tester.element(_key('tracker-task-tag-db')))
        .colorScheme
        .primary;
    bool mark() =>
        tester.widget<Text>(_key('tracker-task-tag-db')).style?.color == accent;
    expect(mark(), isFalse);
    await tester.tap(_key('tracker-task-tag-db'));
    await tester.pumpAndSettle();
    expect(tab.book.tags(_project), {'db'});
    expect(mark(), isTrue);
    await tester.tap(_key('tracker-task-tag-db'));
    await tester.pumpAndSettle();
    expect(tab.book.tags(_project), isEmpty);
    expect(mark(), isFalse);
  });

  testWidgets('Enter on the tags untouched sends nothing, though a new '
      'revision brought others', (tester) async {
    await pumpTab(
      tester,
      answer: {
        ...task(),
        'item': {
          ..._item(),
          'tags': ['ui'],
        },
      },
    );
    await tester.tap(_key('tracker-task-tags-edit'));
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'tracker-task-tags'), 'ui');

    helper
      ..reply('tracker_task', {
        ...task(),
        'item': {
          ..._item(),
          'tags': ['ui', 'db'],
        },
      })
      ..reply('tracker_list', _list(revision: 5));
    await tester.runAsync(() async {
      helper.publish(_snapshot(5));
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'tracker-task-tags'), 'ui');

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(changes(), isEmpty, reason: 'db stays');
  });

  testWidgets('twenty long tags leave the feed its room', (tester) async {
    final many = [for (var i = 10; i < 30; i++) '${'a' * 38}$i'];
    await pumpTab(
      tester,
      answer: {
        ...task(),
        'item': {..._item(), 'tags': many},
      },
    );
    // Two lines of the bar at most.
    expect(
      tester.getSize(_key('tracker-task-tag-line')).height,
      lessThanOrEqualTo(2 * 20 + 2 + 0.01),
    );
    expect(tester.getSize(_key('tracker-feed')).height, greaterThan(0));
    // «+» stands out of the lines it clips: in reach whatever they hold.
    expect(_key('tracker-task-tags-edit').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a task with no tags offers to add them', (tester) async {
    await pumpTab(tester);
    expect(tipOf(tester, 'tracker-task-tags-edit'), 'Add tags');
  });

  // The fields of a task's type on the bar, each edited there (task 425,
  // `docs/records/2026-12-22-type-fields-design.md`, «Карточка и
  // вкладка», «Правка каждого вида»).
  group('fields', () {
    // Tuesday, 22 December 2026.
    final today = DateTime(2026, 12, 22, 9);
    final workflow = <String, Object?>{
      'origin': 'standard',
      'problems': <Object?>[],
      'cycles': {
        'task': [
          {'id': 'build', 'name': 'Build'},
        ],
        'epic': [
          {'id': 'plan', 'name': 'Plan', 'gate': true},
        ],
      },
      'types': [
        trackerTypeJson(
          'post',
          name: 'Post',
          fields: [
            trackerFieldJson(
              'day',
              'date',
              name: 'Day out',
              important: true,
              hint: 'The day it goes out.',
            ),
            trackerFieldJson(
              'kind',
              'choice',
              name: 'Kind',
              options: ['short', 'long'],
            ),
            trackerFieldJson(
              'channels',
              'choices',
              name: 'Channels',
              options: ['ru', 'en', 'linkedin'],
              names: {'linkedin': 'LinkedIn'},
              important: true,
            ),
            trackerFieldJson('links', 'text', name: 'Links'),
          ],
        ),
      ],
      'default_type': 'post',
      'epic_fields': [
        trackerFieldJson(
          'tickets',
          'text',
          name: 'Tickets',
          links: {'TT-{n}': 'https://jira.example/browse/TT-{n}'},
        ),
      ],
    };

    // Task 599: «мне нужно тоже самое и внутри вкладок, на плашках задач».
    testWidgets('important ones stand in the heading, before the title', (
      tester,
    ) async {
      final long = List.generate(30, (i) => 'TT-${3000 + i}').join(', ');
      final tickets = trackerFieldJson('tickets', 'text', important: true);
      final fielded = {
        ...workflow,
        'types': [
          trackerTypeJson(
            'post',
            stages: ['build'],
            fields: [tickets, trackerFieldJson('note', 'text')],
          ),
        ],
        'epic_fields': [tickets],
      };
      final epic = {
        ..._item(isEpic: true),
        'number': 8,
        'folder': '8-pay',
        'title': 'Pay',
        'status': null,
        'fields': {'tickets': 'TT-8'},
      };
      Future<void> opened(Map<String, String> fields, {int number = 13}) async {
        final item = {..._item(type: 'post'), 'epic': 8, 'fields': fields};
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpTab(
          tester,
          ref: TrackerNumber(number),
          list: _list(items: [epic, item], workflow: fielded),
          answer: {...task(), 'item': number == 8 ? epic : item},
        );
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
      }

      String heading(String key) =>
          tester.widget<Text>(_key(key)).textSpan!.toPlainText();

      await opened({'tickets': 'TT-3279', 'note': 'quiet'});
      expect(heading('tracker-heading-fields'), 'TT-3279');
      final fields = tester.getRect(_key('tracker-heading-fields'));
      expect(fields.left, greaterThan(tester.getRect(find.text('#13')).right));
      expect(
        fields.right,
        lessThan(tester.getRect(_key('tracker-task-title')).left),
      );
      expect(heading('tracker-heading-epic-name'), contains('#8  TT-8  '));

      await opened({'note': 'quiet'});
      expect(_key('tracker-heading-fields'), findsNothing);

      // More than fits leaves the title its room.
      await opened({'tickets': long});
      expect(tester.takeException(), isNull);
      final plate = tester.getRect(_key('tracker-heading-plate'));
      expect(
        tester.getSize(_key('tracker-heading-fields')).width,
        lessThanOrEqualTo(plate.width * 0.4),
      );
      expect(
        tester.getSize(_key('tracker-task-title')).width,
        greaterThan(plate.width * 0.2),
      );

      await opened({}, number: 8);
      expect(heading('tracker-heading-fields'), 'TT-8');

      // An epic's band has its state and its progress too: in the narrowest
      // centre the title keeps most of what they leave (the review of task
      // 599, finding 2).
      epic['fields'] = {'tickets': long};
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 600);
      addTearDown(tester.view.reset);
      await opened({}, number: 8);
      expect(tester.takeException(), isNull);
      expect(find.text('0/1'), findsOneWidget);
      expect(
        tester.getSize(_key('tracker-task-title')).width,
        greaterThan(tester.getSize(_key('tracker-heading-fields')).width),
      );
    });

    // The second review of task 599: the first important field filled built
    // the title's field anew, and what was typed there could not be undone.
    testWidgets('the first important one filled keeps the undo of the title '
        'being edited', (tester) async {
      final fielded = {
        ...workflow,
        'types': [
          trackerTypeJson(
            'post',
            stages: ['build'],
            fields: [trackerFieldJson('tickets', 'text', important: true)],
          ),
        ],
      };
      Map<String, Object?> post(Map<String, String> fields) => {
        ..._item(type: 'post'),
        'fields': fields,
      };
      Future<void> filled(int revision, Map<String, String> fields) async {
        helper
          ..reply(
            'tracker_list',
            _list(revision: revision, items: [post(fields)], workflow: fielded),
          )
          ..reply('tracker_task', {...task(), 'item': post(fields)});
        await tester.runAsync(() async {
          helper.publish(_snapshot(revision));
          await pumpEventQueue();
        });
        await tester.pump(const Duration(milliseconds: 600));
      }

      await pumpTab(
        tester,
        list: _list(items: [post(const {})], workflow: fielded),
        answer: {...task(), 'item': post(const {})},
      );
      final title = _key('tracker-task-title');
      await tester.enterText(title, 'Half');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.enterText(title, 'Half a title');
      await tester.pump(const Duration(milliseconds: 600));

      await filled(2, {'tickets': 'TT-1'});
      expect(_key('tracker-heading-fields'), findsOneWidget);
      expect(fieldText(tester, 'tracker-task-title'), 'Half a title');
      const meta = LogicalKeyboardKey.metaLeft;
      await tester.sendKeyDownEvent(meta, platform: 'macos');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, platform: 'macos');
      await tester.sendKeyUpEvent(meta, platform: 'macos');
      await tester.pump();
      expect(fieldText(tester, 'tracker-task-title'), 'Half');

      await filled(3, const {});
      expect(_key('tracker-heading-fields'), findsNothing);
      await tester.enterText(title, 'Half again');
      await tester.pump(const Duration(milliseconds: 600));
      expect(fieldText(tester, 'tracker-task-title'), 'Half again');
      await leaveTab(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a title the owner only stands in takes the one a session '
        'gave, and leaving it sends nothing', (tester) async {
      Map<String, Object?> titled(String title) => {..._item(), 'title': title};
      await pumpTab(
        tester,
        list: _list(items: [titled('Login')]),
        answer: {...task(), 'item': titled('Login')},
      );
      await tester.tap(_key('tracker-task-title'));
      await tester.pump();
      helper
        ..reply('tracker_list', _list(revision: 2, items: [titled('Sign in')]))
        ..reply('tracker_task', {...task(), 'item': titled('Sign in')});
      await tester.runAsync(() async {
        helper.publish(_snapshot(2));
        await pumpEventQueue();
      });
      await tester.pump(const Duration(milliseconds: 600));
      expect(fieldText(tester, 'tracker-task-title'), 'Sign in');

      FocusManager.instance.primaryFocus!.unfocus();
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(changes(), isEmpty);
      await leaveTab(tester);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    /// The fields of 13 as the helper keeps them: a change writes its
    /// values, and the list answering it carries them.
    var kept = <String, String>{};
    Map<String, Object?> post() => {
      ..._item(type: 'post'),
      'fields': {...kept},
    };
    Map<String, Object?> listed(int revision) =>
        _list(revision: revision, items: [post()], workflow: workflow);

    /// The tab of post 13 with [fields], each change of them answered as
    /// the helper writes it.
    Future<void> pumpPost(
      WidgetTester tester,
      Map<String, String> fields,
    ) async {
      kept = {...fields};
      await pumpTab(
        tester,
        list: listed(1),
        answer: {...task(), 'item': post()},
      );
      var revision = 1;
      helper.replyBy('tracker_change', (payload) {
        final change = payload['change']! as Map<String, Object?>;
        if (change['kind'] == 'set_fields') {
          for (final MapEntry(:key, :value)
              in (change['fields']! as Map<String, Object?>).entries) {
            if (value == null) {
              kept.remove(key);
            } else {
              kept[key] = value is List ? value.join(', ') : '$value';
            }
          }
        }
        return listed(++revision);
      });
    }

    /// The words on field [key]'s button of the bar.
    String shown(WidgetTester tester, String key) => [
      for (final text in tester.widgetList<Text>(
        find.descendant(
          of: _key('tracker-task-field-$key'),
          matching: find.byType(Text),
        ),
      ))
        text.data ?? text.textSpan!.toPlainText(),
    ].join(' ');

    /// The signs on [finder]'s widget.
    List<AgentSign> signsOf(WidgetTester tester, Finder finder) => [
      for (final mark in tester.widgetList<AgentMark>(
        find.descendant(of: finder, matching: find.byType(AgentMark)),
      ))
        mark.sign,
    ];

    /// The set_fields changes sent, in their order.
    List<Map<String, Object?>> fieldChanges() => [
      for (final change in changes())
        if (change['kind'] == 'set_fields') change,
    ];

    Map<String, Object?> setFields(
      Map<String, Object?> fields,
      Map<String, Object?> expected,
    ) => {
      'kind': 'set_fields',
      'number': 13,
      'fields': fields,
      'expected': expected,
    };

    /// Opens [key]'s edit: by its pencil, when its value is a link.
    Future<void> open(WidgetTester tester, String key) async {
      final pencil = _key('tracker-task-field-$key-pencil');
      await tester.tap(
        pencil.evaluate().isEmpty ? _key('tracker-task-field-$key') : pencil,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('fields stand in the bar beside the tags', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {
          'day': '2026-12-23',
          'channels': 'ru, linkedin',
          'kind': 'long',
          'links': 'https://example.com/a',
        });
        expect(shown(tester, 'day'), 'Wed 23.12');
        expect(shown(tester, 'channels'), 'ru, LinkedIn');
        expect(shown(tester, 'kind'), 'long');
        expect(shown(tester, 'links'), 'https://example.com/a');
        // Each its kind's sign before its value.
        expect(signsOf(tester, _key('tracker-task-field-day')), [
          AgentSign.calendar,
        ]);
        expect(signsOf(tester, _key('tracker-task-field-channels')), [
          AgentSign.checklist,
        ]);
        expect(signsOf(tester, _key('tracker-task-field-kind')), [
          AgentSign.checklist,
        ]);
        // A value with a link to press has a pencil to edit it by.
        expect(signsOf(tester, _key('tracker-task-field-links')), [
          AgentSign.comment,
          AgentSign.pencil,
        ]);
        // On the bar, with the type and the tags.
        expect(
          find.descendant(
            of: _key('tracker-task-bar'),
            matching: _key('tracker-task-fields'),
          ),
          findsOneWidget,
        );
        // In the order the type declares them.
        final lefts = [
          for (final key in ['day', 'kind', 'channels', 'links'])
            tester.getTopLeft(_key('tracker-task-field-$key')).dx,
        ];
        expect(lefts, orderedEquals([...lefts]..sort()));
        // The field's name and its hint under the pointer.
        expect(tipOf(tester, 'tracker-task-field-day'), contains('Day out'));
        expect(
          tipOf(tester, 'tracker-task-field-day'),
          contains('The day it goes out.'),
        );
      });
    });

    testWidgets('an empty field shows a plus to the owner', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {'day': '2026-12-23'});
        for (final key in ['kind', 'channels', 'links']) {
          expect(
            signsOf(tester, _key('tracker-task-field-$key')),
            contains(AgentSign.plus),
            reason: key,
          );
        }
        expect(
          signsOf(tester, _key('tracker-task-field-day')),
          isNot(contains(AgentSign.plus)),
        );
        // After the type, on its line while they fit.
        expect(
          tester.getCenter(_key('tracker-task-field-day')).dy,
          closeTo(tester.getCenter(_key('tracker-tab-type')).dy, 1),
        );
        expect(
          tester.getTopLeft(_key('tracker-task-field-day')).dx,
          greaterThan(tester.getTopRight(_key('tracker-tab-type')).dx),
        );
        expect(
          tipOf(tester, 'tracker-task-field-links'),
          contains('Add: Links'),
        );
      });
    });

    // The trial of task 425: a day and three channels wrap the bar of a
    // tab 640 wide, and the group that went to the next line began it with
    // its thin line.
    testWidgets('no line of a wrapped bar begins or ends with a separator', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(640, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {
          'day': '2026-12-23',
          'channels': 'ru, en, linkedin',
        });
        final bar = tester.getRect(_key('tracker-task-bar'));
        // It wraps: the fields stand under the type.
        expect(
          tester.getRect(_key('tracker-task-fields')).top,
          greaterThan(tester.getRect(_key('tracker-tab-type')).bottom),
        );
        final work = find.descendant(
          of: _key('tracker-task-bar'),
          matching: _key('tracker-heading-work'),
        );
        bool outOfWork(Element element) => work.evaluate().every(
          (button) => find
              .descendant(
                of: find.byElementPredicate((e) => e == button),
                matching: find.byElementPredicate((e) => e == element),
              )
              .evaluate()
              .isEmpty,
        );
        final parts = [
          for (final element
              in find
                  .descendant(
                    of: _key('tracker-task-bar'),
                    matching: find.byWidgetPredicate(
                      (widget) => widget is AgentMark || widget is Text,
                    ),
                  )
                  .evaluate())
            if (outOfWork(element))
              tester.getRect(find.byElementPredicate((e) => e == element)),
        ];
        final separators = [
          for (final rect
              in find
                  .descendant(
                    of: _key('tracker-task-bar'),
                    matching: find.byWidgetPredicate(
                      (widget) => widget is TrackerBarSeparator,
                    ),
                  )
                  .evaluate()
                  .map(
                    (e) =>
                        tester.getRect(find.byElementPredicate((x) => x == e)),
                  ))
            if (rect.width > 0) rect,
        ];
        expect(separators, isNotEmpty);
        for (final separator in separators) {
          bool onItsLine(Rect part) =>
              (part.center.dy - separator.center.dy).abs() < 8;
          expect(
            separator.left,
            greaterThan(bar.left + 1),
            reason: '$separator',
          );
          expect(
            parts.where(onItsLine).any((p) => p.right <= separator.left + 0.5),
            isTrue,
            reason: 'nothing before $separator on its line',
          );
          expect(
            parts.where(onItsLine).any((p) => p.left >= separator.right - 0.5),
            isTrue,
            reason: 'nothing after $separator on its line',
          );
        }
      });
    });

    ConsoleLinks pages(List<Uri> opened) => ConsoleLinks(
      opener: _Opener(opened),
      home: '/tmp',
      hostNames: const {},
      note: (_) {},
      beep: () {},
    );

    // Task 602: a number in the heading opens its page, and on the band of
    // the epic over a task, whose rest opens the epic.
    testWidgets(
      'a number of an important one opens its page from the heading',
      (tester) async {
        final opened = <Uri>[];
        final items = <int>[];
        final tickets = trackerFieldJson(
          'tickets',
          'text',
          important: true,
          links: {'TT-{n}': 'https://jira.example/browse/TT-{n}'},
        );
        final fielded = {
          ...workflow,
          'types': [
            trackerTypeJson('post', stages: ['build'], fields: [tickets]),
          ],
          'epic_fields': [tickets],
        };
        final epic = {
          ..._item(isEpic: true),
          'number': 8,
          'folder': '8-pay',
          'title': 'Pay',
          'status': null,
          'fields': {'tickets': 'TT-8'},
        };
        final item = {
          ..._item(type: 'post'),
          'epic': 8,
          'fields': {'tickets': 'TT-3279'},
        };
        Future<void> shown(int number) async {
          await tester.pumpWidget(const SizedBox.shrink());
          await pumpTab(
            tester,
            ref: TrackerNumber(number),
            list: _list(items: [epic, item], workflow: fielded),
            answer: {...task(), 'item': number == 8 ? epic : item},
            links: pages(opened),
            onOpenTask: items.add,
          );
          await tester.runAsync(pumpEventQueue);
          await tester.pumpAndSettle();
        }

        Future<void> press(String key, String words) async {
          await tester.tapOnText(
            find.textRange.ofSubstring(
              words,
              descendentOf: find.byKey(ValueKey(key)),
            ),
          );
          await tester.pump();
        }

        await shown(13);
        await press('tracker-heading-epic', 'TT-8');
        await press('tracker-heading-name', 'TT-3279');
        expect(opened, [
          for (final ticket in ['TT-8', 'TT-3279'])
            Uri.parse('https://jira.example/browse/$ticket'),
        ]);
        expect(items, isEmpty);
        await press('tracker-heading-epic', 'Pay');
        expect(items, [8]);
        opened.clear();
        await shown(8);
        await press('tracker-heading-name', 'TT-8');
        expect(opened, [Uri.parse('https://jira.example/browse/TT-8')]);
      },
    );

    // The fields of an epic (task 492): each number opens its page, and the
    // rest of the button, the space between two among it, the edit.
    testWidgets('a number of an epic opens its page, beside it the edit', (
      tester,
    ) async {
      final opened = <Uri>[];
      final epic = {
        ..._item(isEpic: true),
        'fields': {'tickets': 'TT-3365, TT-3367'},
      };
      await pumpTab(
        tester,
        list: _list(items: [epic], workflow: workflow),
        answer: {...task(), 'item': epic},
        links: pages(opened),
      );
      expect(shown(tester, 'tickets'), 'TT-3365, TT-3367');
      expect(_key('tracker-task-field-day'), findsNothing);
      await tester.tapOnText(find.textRange.ofSubstring('TT-3367'));
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('https://jira.example/browse/TT-3367')]);
      expect(_key('tracker-task-field-tickets-words'), findsNothing);

      await tester.tapOnText(
        find.textRange.ofSubstring(
          ', ',
          descendentOf: _key('tracker-task-field-tickets'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        fieldText(tester, 'tracker-task-field-tickets-words'),
        'TT-3365, TT-3367',
      );
      await tester.enterText(
        _key('tracker-task-field-tickets-words'),
        'TT-3367',
      );
      await answered(
        tester,
        () => tester.testTextInput.receiveAction(TextInputAction.done),
      );
      expect(fieldChanges(), [
        setFields({'tickets': 'TT-3367'}, {'tickets': 'TT-3365, TT-3367'}),
      ]);
      expect(opened, hasLength(1));
    });

    // Task 638: the number is for the eye alone. The edit opens with the
    // value as written, and one that changes nothing sends nothing.
    testWidgets('an address shows as its number and is edited as written', (
      tester,
    ) async {
      const address = 'https://jira.example/browse/TT-3365';
      final opened = <Uri>[];
      final epic = {
        ..._item(isEpic: true),
        'fields': {'tickets': address},
      };
      await pumpTab(
        tester,
        list: _list(items: [epic], workflow: workflow),
        answer: {...task(), 'item': epic},
        links: pages(opened),
      );
      expect(shown(tester, 'tickets'), 'TT-3365');
      await tester.tapOnText(find.textRange.ofSubstring('TT-3365'));
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse(address)]);

      await tester.tap(_key('tracker-task-field-tickets-pencil'));
      await tester.pumpAndSettle();
      expect(fieldText(tester, 'tracker-task-field-tickets-words'), address);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(fieldChanges(), isEmpty);

      await tester.tap(_key('tracker-task-field-tickets-pencil'));
      await tester.pumpAndSettle();
      await tester.enterText(
        _key('tracker-task-field-tickets-words'),
        'TT-3367',
      );
      await answered(
        tester,
        () => tester.testTextInput.receiveAction(TextInputAction.done),
      );
      expect(fieldChanges(), [
        setFields({'tickets': 'TT-3367'}, {'tickets': address}),
      ]);
    });

    // An archived task has no card: its tab gives a value with links whole,
    // over several lines, or the last would open nowhere (task 492).
    testWidgets('a tab that only shows gives the links whole', (tester) async {
      final opened = <Uri>[];
      final value = [for (var n = 1; n <= 7; n++) 'https://example.com/a/$n']
          .join(', ');
      for (final fields in [
        {'links': value},
        {'links': 'x' * 180},
      ]) {
        archiveOf({
          'v1': [
            {
              ..._archivedRow(13, 'The feed with pictures', '13-feed'),
              'type': 'post',
            },
          ],
        });
        helper.reply('tracker_archived_task', {
          ...task(),
          'item': {
            ..._item(type: 'post'),
            'status': 'done',
            'closed': '2026-11-30T14:02:11+05:00',
            'fields': fields,
          },
          'archived': true,
          'row': {
            ..._archivedRow(13, 'The feed with pictures', '13-feed'),
            'type': 'post',
            'fields': fields,
          },
        });
        await pumpTab(
          tester,
          list: _list(items: const [], archive: 'v1', workflow: workflow),
          links: pages(opened),
        );
        final field = tester.getRect(_key('tracker-task-field-links'));
        final linked = fields['links'] == value;
        expect(
          field.height,
          linked ? greaterThan(30) : 20,
          reason: 'words with no link stay a line',
        );
        expect(_key('tracker-task-field-links-pencil'), findsNothing);
        if (linked) {
          expect(field.right, lessThanOrEqualTo(800));
          await tester.tapOnText(find.textRange.ofSubstring('/a/7'));
          await tester.pump();
          expect(opened, [Uri.parse('https://example.com/a/7')]);
        }
        await leaveTab(tester);
      }
    });

    // The review of task 492, finding 5: whole links over many lines took the
    // feed's place in a low tab.
    testWidgets('links given whole leave a low tab its feed', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(320, 320);
      addTearDown(tester.view.reset);
      final opened = <Uri>[];
      final row = {
        ..._archivedRow(13, 'Feed', '13-feed'),
        'type': 'post',
        'fields': {
          'links': [for (var n = 1; n <= 7; n++) 'https://example.com/a/$n']
              .join(', '),
        },
      };
      archiveOf({
        'v1': [row],
      });
      helper.reply('tracker_archived_task', {
        ...task(),
        'item': {
          ..._item(type: 'post'),
          'title': 'Feed',
          'status': 'done',
          'closed': '2026-11-30T14:02:11+05:00',
          'fields': row['fields'],
        },
        'archived': true,
        'row': row,
      });
      await pumpTab(
        tester,
        list: _list(items: const [], archive: 'v1', workflow: workflow),
        links: pages(opened),
      );
      expect(tester.takeException(), isNull);
      final feed = tester.getRect(_key('tracker-feed'));
      expect(feed.height, greaterThan(60));
      expect(feed.bottom, lessThanOrEqualTo(320));
      final field = _key('tracker-task-field-links');
      final room = tester.getRect(
        find.ancestor(of: field, matching: find.byType(SingleChildScrollView)),
      );
      expect(tester.getSize(field).height, greaterThan(room.height));
      expect(room.height, lessThanOrEqualTo(80), reason: 'a quarter');

      await tester.drag(field, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.tapOnText(find.textRange.ofSubstring('/a/7'));
      await tester.pump();
      expect(opened, [Uri.parse('https://example.com/a/7')]);
    });

    testWidgets('a read-only tab hides empty fields', (tester) async {
      await withClock(Clock.fixed(today), () async {
        Map<String, Object?> archived(Map<String, String> fields) => {
          ...task(),
          'item': {
            ..._item(type: 'post'),
            'status': 'done',
            'closed': '2026-11-30T14:02:11+05:00',
            'fields': fields,
          },
          'archived': true,
          'row': {
            ..._archivedRow(13, 'The feed with pictures', '13-feed'),
            'type': 'post',
            'fields': fields,
          },
        };
        archiveOf({
          'v1': [
            {
              ..._archivedRow(13, 'The feed with pictures', '13-feed'),
              'type': 'post',
            },
          ],
        });
        helper.reply('tracker_archived_task', archived({'day': '2026-12-23'}));
        await pumpTab(
          tester,
          list: _list(items: const [], archive: 'v1', workflow: workflow),
        );
        expect(shown(tester, 'day'), 'Wed 23.12');
        for (final key in ['kind', 'channels', 'links']) {
          expect(_key('tracker-task-field-$key'), findsNothing, reason: key);
        }
        // Shown, not edited.
        await open(tester, 'day');
        expect(_key('tracker-task-field-day-calendar'), findsNothing);
        expect(fieldChanges(), isEmpty);
      });
    });

    // The review of task 425, finding 1: the helper's item of a closed task
    // came without its fields, and the tab of a closed post showed none,
    // though its row carried them.
    testWidgets('a closed task shows the fields of its answer', (tester) async {
      await withClock(Clock.fixed(today), () async {
        const fields = {'day': '2026-12-23', 'channels': 'ru'};
        archiveOf({
          'v1': [
            {
              ..._archivedRow(13, 'The feed with pictures', '13-feed'),
              'type': 'post',
              'fields': fields,
            },
          ],
        });
        helper.reply('tracker_archived_task', {
          ...task(),
          'item': {
            ..._item(type: 'post'),
            'status': 'done',
            'closed': '2026-11-30T14:02:11+05:00',
          },
          'archived': true,
          'row': {
            ..._archivedRow(13, 'The feed with pictures', '13-feed'),
            'type': 'post',
            'fields': fields,
          },
        });
        await pumpTab(
          tester,
          list: _list(items: const [], archive: 'v1', workflow: workflow),
        );
        expect(shown(tester, 'day'), 'Wed 23.12');
        expect(_key('tracker-task-field-channels'), findsOneWidget);
      });
    });

    testWidgets('a read-only tab with no values has no fields', (tester) async {
      archiveOf({
        'v1': [
          {
            ..._archivedRow(13, 'The feed with pictures', '13-feed'),
            'type': 'post',
          },
        ],
      });
      helper.reply('tracker_archived_task', {
        ...task(),
        'item': {
          ..._item(type: 'post'),
          'status': 'done',
          'closed': '2026-11-30T14:02:11+05:00',
        },
        'archived': true,
        'row': {
          ..._archivedRow(13, 'The feed with pictures', '13-feed'),
          'type': 'post',
        },
      });
      await pumpTab(
        tester,
        list: _list(items: const [], archive: 'v1', workflow: workflow),
      );
      expect(_key('tracker-task-fields'), findsNothing);
    });

    testWidgets('the calendar sets and clears a day', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {'day': '2026-12-23'});
        await open(tester, 'day');
        final calendar = _key('tracker-task-field-day-calendar');
        expect(calendar, findsOneWidget);
        await answered(
          tester,
          () => tester.tap(
            find.descendant(of: calendar, matching: find.text('24')),
          ),
        );
        expect(fieldChanges(), [
          setFields({'day': '2026-12-24'}, {'day': '2026-12-23'}),
        ]);
        expect(calendar, findsNothing);
        expect(shown(tester, 'day'), 'Thu 24.12');

        await open(tester, 'day');
        await answered(
          tester,
          () => tester.tap(_key('tracker-task-field-day-clear')),
        );
        expect(
          fieldChanges().last,
          setFields({'day': null}, {'day': '2026-12-24'}),
        );
        expect(
          signsOf(tester, _key('tracker-task-field-day')),
          contains(AgentSign.plus),
        );
      });
    });

    // The calendar calls back with a day when a year is chosen in its
    // header's list, the day it had or the month's first: a year only
    // turns the calendar to it, a day pressed writes.
    for (final (fields, year) in [
      (<String, String>{}, '2027'),
      (<String, String>{}, '2026'),
      ({'day': '2026-12-23'}, '2028'),
      ({'day': '2026-12-23'}, '2026'),
    ]) {
      testWidgets(
        'a year chosen in the calendar of ${fields['day'] ?? 'no '
                'day'} to $year writes no day',
        (tester) async {
          await withClock(Clock.fixed(today), () async {
            await pumpPost(tester, fields);
            await open(tester, 'day');
            final calendar = _key('tracker-task-field-day-calendar');
            Finder inCalendar(String text) =>
                find.descendant(of: calendar, matching: find.text(text));
            await tester.tap(inCalendar('December 2026'));
            await tester.pumpAndSettle();
            await answered(tester, () => tester.tap(inCalendar(year)));
            expect(fieldChanges(), isEmpty);
            expect(calendar, findsOneWidget);
            expect(inCalendar('December $year'), findsOneWidget);

            await answered(tester, () => tester.tap(inCalendar('15')));
            expect(fieldChanges(), [
              setFields({'day': '$year-12-15'}, {'day': fields['day']}),
            ]);
            expect(calendar, findsNothing);
          });
        },
      );
    }

    testWidgets('choice menu ticks one', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {'kind': 'short'});
        await open(tester, 'kind');
        expect(
          signsOf(tester, _key('tracker-task-field-kind-to-short')),
          contains(AgentSign.tick),
        );
        expect(
          signsOf(tester, _key('tracker-task-field-kind-to-long')),
          isNot(contains(AgentSign.tick)),
        );
        await answered(
          tester,
          () => tester.tap(_key('tracker-task-field-kind-to-long')),
        );
        expect(fieldChanges(), [
          setFields({'kind': 'long'}, {'kind': 'short'}),
        ]);
        expect(_key('tracker-task-field-kind-to-short'), findsNothing);
        expect(shown(tester, 'kind'), 'long');

        await open(tester, 'kind');
        await answered(
          tester,
          () => tester.tap(_key('tracker-task-field-kind-none')),
        );
        expect(
          fieldChanges().last,
          setFields({'kind': null}, {'kind': 'long'}),
        );
      });
    });

    testWidgets('choices menu stays open and sends the set', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {'channels': 'ru'});
        await open(tester, 'channels');
        await answered(
          tester,
          () => tester.tap(_key('tracker-task-field-channels-to-en')),
        );
        expect(fieldChanges(), [
          setFields(
            {
              'channels': ['ru', 'en'],
            },
            {
              'channels': ['ru'],
            },
          ),
        ]);
        // Open still, the next tick taken there.
        expect(_key('tracker-task-field-channels-to-linkedin'), findsOneWidget);
        await answered(
          tester,
          () => tester.tap(_key('tracker-task-field-channels-to-ru')),
        );
        expect(
          fieldChanges().last,
          setFields(
            {
              'channels': ['en'],
            },
            {
              'channels': ['ru', 'en'],
            },
          ),
        );
        await answered(
          tester,
          () => tester.tap(_key('tracker-task-field-channels-to-en')),
        );
        expect(
          fieldChanges().last,
          setFields(
            {'channels': null},
            {
              'channels': ['en'],
            },
          ),
        );
      });
    });

    // The review focus of the plan, 1: the second tick goes while the
    // first is on its way, the list showing neither yet.
    testWidgets('two ticks in flight send the first as expected', (
      tester,
    ) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {'channels': 'ru'});
        helper.hold('tracker_change');
        await open(tester, 'channels');
        await tester.tap(_key('tracker-task-field-channels-to-en'));
        await tester.pumpAndSettle();
        // Shown at once, before the helper answers.
        expect(shown(tester, 'channels'), 'ru, en');
        await tester.tap(_key('tracker-task-field-channels-to-linkedin'));
        await tester.pumpAndSettle();
        expect(shown(tester, 'channels'), 'ru, en, LinkedIn');
        expect(fieldChanges(), [
          setFields(
            {
              'channels': ['ru', 'en'],
            },
            {
              'channels': ['ru'],
            },
          ),
          setFields(
            {
              'channels': ['ru', 'en', 'linkedin'],
            },
            {
              'channels': ['ru', 'en'],
            },
          ),
        ]);
        await answered(tester, () async => helper.letGo('tracker_change'));
        expect(kept, {'channels': 'ru, en, linkedin'});
        expect(shown(tester, 'channels'), 'ru, en, LinkedIn');
      });
    });

    // The review focus of the plan, 5: an option the type's file no longer
    // has stays with the task until the next tick.
    testWidgets('a removed option drops out with the next tick', (
      tester,
    ) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {'channels': 'ru, tg'});
        expect(shown(tester, 'channels'), contains('ru, tg'));
        expect(
          signsOf(tester, _key('tracker-task-field-channels')),
          contains(AgentSign.warning),
        );
        await open(tester, 'channels');
        final stale = _key('tracker-task-field-channels-stale-tg');
        expect(signsOf(tester, stale), contains(AgentSign.warning));
        await answered(
          tester,
          () => tester.tap(_key('tracker-task-field-channels-to-en')),
        );
        expect(fieldChanges(), [
          setFields(
            {
              'channels': ['ru', 'en'],
            },
            {'channels': 'ru, tg'},
          ),
        ]);
        expect(stale, findsNothing);
        expect(shown(tester, 'channels'), 'ru, en');
      });
    });

    testWidgets('text field sends on enter and keeps 200', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {'links': 'https://example.com/a'});
        final words = _key('tracker-task-field-links-words');
        await open(tester, 'links');
        expect(
          fieldText(tester, 'tracker-task-field-links-words'),
          'https://example.com/a',
        );
        // Esc lets it go as it was.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(words, findsNothing);
        expect(fieldChanges(), isEmpty);

        await open(tester, 'links');
        await tester.enterText(words, 'x' * 250);
        await tester.pumpAndSettle();
        expect(fieldText(tester, 'tracker-task-field-links-words'), 'x' * 200);
        await answered(
          tester,
          () => tester.testTextInput.receiveAction(TextInputAction.done),
        );
        expect(fieldChanges(), [
          setFields({'links': 'x' * 200}, {'links': 'https://example.com/a'}),
        ]);
        expect(words, findsNothing);
        expect(shown(tester, 'links'), 'x' * 200);

        // Leaving the field sends it too: emptied, it takes the value away.
        await open(tester, 'links');
        await tester.enterText(words, '  ');
        await answered(tester, () async {
          await tester.tap(_key('tracker-comment'));
        });
        expect(
          fieldChanges().last,
          setFields({'links': null}, {'links': 'x' * 200}),
        );
        expect(words, findsNothing);
      });
    });

    // The review of task 425, finding 2: a session's link come while the
    // owner typed was written over, the edit expecting the list's new value.
    testWidgets('a text edit expects the words its field opened with', (
      tester,
    ) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {'links': 'https://example.com/a'});
        final words = _key('tracker-task-field-links-words');
        await open(tester, 'links');
        // A session adds a link meanwhile, and the list brings it.
        kept = {'links': 'https://example.com/a https://example.com/b'};
        helper
          ..reply('tracker_task', {...task(), 'item': post()})
          ..reply('tracker_list', listed(5));
        await tester.runAsync(() async {
          helper.publish(_snapshot(5));
          await pumpEventQueue();
        });
        await tester.pumpAndSettle();
        await tester.enterText(words, 'https://example.com/c');
        await answered(
          tester,
          () => tester.testTextInput.receiveAction(TextInputAction.done),
        );
        expect(fieldChanges(), [
          setFields(
            {'links': 'https://example.com/c'},
            {'links': 'https://example.com/a'},
          ),
        ]);

        // While an edit of its own is on its way, the next expects it.
        helper.hold('tracker_change');
        await open(tester, 'links');
        await tester.enterText(words, 'https://example.com/d');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await open(tester, 'links');
        await tester.enterText(words, 'https://example.com/e');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(fieldChanges().skip(1), [
          setFields(
            {'links': 'https://example.com/d'},
            {'links': 'https://example.com/c'},
          ),
          setFields(
            {'links': 'https://example.com/e'},
            {'links': 'https://example.com/d'},
          ),
        ]);
        await answered(tester, () async => helper.letGo('tracker_change'));
      });
    });

    testWidgets('a refusal is said under the field', (tester) async {
      await withClock(Clock.fixed(today), () async {
        await pumpPost(tester, {'day': '2026-12-23'});
        helper.refuse(
          'tracker_change',
          code: 'tracker_field_changed',
          message:
              'The fields of task 13 have changed since they were read: now '
              'day 2026-12-25. Nothing was written: repeat the edit over these '
              'values, with them as expected.',
        );
        await open(tester, 'day');
        await answered(
          tester,
          () => tester.tap(
            find.descendant(
              of: _key('tracker-task-field-day-calendar'),
              matching: find.text('24'),
            ),
          ),
        );
        expect(find.text(_en.trackerRefusedFieldChanged), findsOneWidget);
        expect(
          tester.getRect(_key('tracker-task-problem')).top,
          greaterThan(tester.getRect(_key('tracker-task-fields')).bottom),
        );
        // What the task has stands back.
        expect(shown(tester, 'day'), 'Wed 23.12');

        // The next edit expects what the list shows, not what was refused.
        helper.stopRefusing('tracker_change');
        await open(tester, 'day');
        await answered(
          tester,
          () => tester.tap(
            find.descendant(
              of: _key('tracker-task-field-day-calendar'),
              matching: find.text('28'),
            ),
          ),
        );
        expect(
          fieldChanges().last,
          setFields({'day': '2026-12-28'}, {'day': '2026-12-23'}),
        );
        expect(find.text(_en.trackerRefusedFieldChanged), findsNothing);
      });
    });
  });

  testWidgets('a folder name let go without Enter stands back', (tester) async {
    await pumpTab(tester);
    await openFolder(tester);
    await tester.enterText(_key('tracker-task-folder'), 'other');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_key('tracker-task-folder'), findsNothing);
    expect(folderName(tester), 'feed');

    await openFolder(tester);
    await tester.enterText(_key('tracker-task-folder'), 'other');
    await tester.tap(_key('tracker-comment'));
    await tester.pumpAndSettle();
    expect(_key('tracker-task-folder'), findsNothing);
    expect(folderName(tester), 'feed');

    // Nothing to keep, or the name it has: nothing goes.
    for (final name in ['  !! ', 'Feed']) {
      await openFolder(tester);
      await tester.enterText(_key('tracker-task-folder'), name);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(folderName(tester), 'feed', reason: name);
    }
    expect(changes(), isEmpty);
  });

  // «при изменении названия задачи предлагай переименовать папку» (the
  // owner, 2026-11-28).
  testWidgets('a title changed offers its folder the name, rename renames', (
    tester,
  ) async {
    await pumpTab(tester);
    await tester.enterText(_key('tracker-task-title'), 'Pictures');
    await answered(
      tester,
      () => tester.testTextInput.receiveAction(TextInputAction.done),
    );
    expect(find.text('folder 13-feed → 13-pictures'), findsOneWidget);
    // Its words capitalised, as the mock writes them («Переименовать
    // / Оставить», the design of task 261).
    expect(
      find.descendant(
        of: _key('tracker-rename-offer-rename'),
        matching: find.text('Rename'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: _key('tracker-rename-offer-keep'),
        matching: find.text('Keep'),
      ),
      findsOneWidget,
    );
    // Right under the bar and the folder it renames: «перенеси её сразу под
    // название папки» (the owner's task 125); under the bar since task 261.
    final offerTop = tester.getTopLeft(_key('tracker-rename-offer')).dy;
    expect(offerTop, greaterThan(tester.getBottomLeft(find.text('13-')).dy));
    expect(
      offerTop,
      closeTo(tester.getBottomLeft(_key('tracker-task-bar')).dy + 4, 0.01),
    );

    await answered(
      tester,
      () => tester.tap(_key('tracker-rename-offer-rename')),
    );
    expect(changes(), [
      {'kind': 'edit', 'number': 13, 'title': 'Pictures'},
      {'kind': 'rename_folder', 'number': 13, 'slug': 'pictures'},
    ]);
    expect(_key('tracker-rename-offer'), findsNothing);
  });

  testWidgets('keep takes the offer away, a title of the same name offers '
      'none', (tester) async {
    await pumpTab(tester);
    await tester.enterText(_key('tracker-task-title'), 'Pictures');
    await answered(
      tester,
      () => tester.testTextInput.receiveAction(TextInputAction.done),
    );
    await tester.tap(_key('tracker-rename-offer-keep'));
    await tester.pumpAndSettle();
    expect(_key('tracker-rename-offer'), findsNothing);

    await tester.enterText(_key('tracker-task-title'), 'Feed');
    await answered(
      tester,
      () => tester.testTextInput.receiveAction(TextInputAction.done),
    );
    expect(_key('tracker-rename-offer'), findsNothing);
    expect(changes(), [
      {'kind': 'edit', 'number': 13, 'title': 'Pictures'},
      {'kind': 'edit', 'number': 13, 'title': 'Feed'},
    ]);
  });

  testWidgets('a refused rename stands back to the name it had', (
    tester,
  ) async {
    await pumpTab(tester);
    helper.refuse(
      'tracker_change',
      code: 'tracker_write_failed',
      message: 'Could not write.',
    );
    await openFolder(tester);
    await tester.enterText(_key('tracker-task-folder'), 'other');
    await answered(
      tester,
      () => tester.testTextInput.receiveAction(TextInputAction.done),
    );
    expect(
      find.text(_en.trackerRefused('tracker_write_failed')),
      findsOneWidget,
    );
    expect(_key('tracker-task-folder'), findsNothing);
    expect(folderName(tester), 'feed');
  });

  // «до 200 pt (узкая — 130) с многоточием» (the design of task 261): a
  // field draws none, the name shown is words (the review of task 261,
  // finding 4).
  testWidgets('a long folder name ends in an ellipsis, whole in its field', (
    tester,
  ) async {
    const slug = 'posle-togo-kak-zadacha-vzyata-v-rabotu';
    await pumpTab(
      tester,
      answer: {
        ...task(),
        'item': {..._item(), 'folder': '13-$slug'},
      },
    );
    expect(
      find.descendant(
        of: _key('tracker-task-bar'),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.data == slug &&
              widget.overflow == TextOverflow.ellipsis &&
              widget.maxLines == 1 &&
              widget.softWrap == false,
        ),
      ),
      findsOneWidget,
    );
    expect(
      tester.getSize(_key('tracker-task-folder-name')).width,
      lessThanOrEqualTo(200),
    );
    expect(tipOf(tester, 'tracker-task-folder-button'), contains(slug));

    // A button one presses, as a reader of the screen does too.
    final semantics = tester.ensureSemantics();
    await tester.pump();
    final button = find.semantics.byLabel(RegExp(slug));
    expect(
      button.evaluate().single,
      isSemantics(isButton: true, hasTapAction: true),
    );
    tester.semantics.tap(button);
    await tester.pumpAndSettle();
    semantics.dispose();
    expect(fieldText(tester, 'tracker-task-folder'), slug);
    expect(
      tester.widget<TextField>(_key('tracker-task-folder')).focusNode!.hasFocus,
      isTrue,
    );
  });

  testWidgets('a refused title goes again on the next Enter', (tester) async {
    await pumpTab(tester);
    helper.refuse(
      'tracker_change',
      code: 'tracker_write_failed',
      message: 'Could not write.',
    );
    await tester.enterText(_key('tracker-task-title'), 'Pictures');
    await answered(
      tester,
      () => tester.testTextInput.receiveAction(TextInputAction.done),
    );
    expect(
      find.text(_en.trackerRefused('tracker_write_failed')),
      findsOneWidget,
    );

    helper.stopRefusing('tracker_change');
    // Enter let the field go: it is taken again.
    await tester.enterText(_key('tracker-task-title'), 'Pictures');
    await answered(
      tester,
      () => tester.testTextInput.receiveAction(TextInputAction.done),
    );

    expect(changes(), [
      for (var i = 0; i < 2; i++)
        {'kind': 'edit', 'number': 13, 'title': 'Pictures'},
    ]);
    expect(find.text(_en.trackerRefused('tracker_write_failed')), findsNothing);
  });

  testWidgets('hovering an entry shows its actions under it', (tester) async {
    await pumpTab(tester);
    expect(_key('tracker-actions-0'), findsNothing);
    final mouse = await mouseOf(tester);
    await mouse.moveTo(lineOf(tester, 0));
    await tester.pumpAndSettle();

    // In the blank line under the entry, in the column of its words:
    // «показывать кнопки при наведении в пустой строке под ответом или
    // промптом» (the owner, 2026-11-28).
    final words = wordsOf(tester, 0);
    final actions = tester.getRect(_key('tracker-actions-0'));
    expect(actions.top, moreOrLessEquals(words.bottom, epsilon: 0.01));
    expect(actions.left, moreOrLessEquals(words.left, epsilon: 0.01));
    expect(actions.height, closeTo(pitchOf(tester), 0.01));
    // Words on the grid, two cells apart.
    final cell = consoleCell();
    final reply = tester.getRect(_key('tracker-action-reply-0'));
    final edit = tester.getRect(_key('tracker-action-edit-0'));
    final delete = tester.getRect(_key('tracker-action-delete-0'));
    expect(reply.width, closeTo('reply'.length * cell.width, 0.01));
    expect(edit.left - reply.right, closeTo(2 * cell.width, 0.01));
    expect(delete.left - edit.right, closeTo(2 * cell.width, 0.01));
    expect(find.text('reply'), findsOneWidget);
    // As the ways to go on: History's colour quieted, lit by a ground
    // under the pointer, «кнопки под ответами и промптами сделай
    // идентичными подсказкам, т.е. выделяй при наведении фоном, а не
    // зеленым», «и сделай их все приглушёнными» (the owner, 2026-11-29).
    final context = tester.element(find.text('reply'));
    final brightness = Theme.of(context).brightness;
    final bright = drawerLineColours(brightness, historyPaint).line;
    final quiet = timeColour(brightness, bright);
    Color? ink() => tester.widget<Text>(find.text('reply')).style?.color;
    Color ground() => tester
        .widget<ColoredBox>(
          find
              .ancestor(
                of: find.text('reply'),
                matching: find.byType(ColoredBox),
              )
              .first,
        )
        .color;
    expect(ink(), quiet);
    expect(ground().a, 0, reason: 'no ground away from the pointer');
    await mouse.moveTo(reply.center);
    await tester.pump();
    // «при наведении на кнопку меняй не только фон, но и возвращай яркость
    // тексту» (the owner, 2026-11-29).
    expect(ink(), bright, reason: 'bright under the pointer');
    expect(
      ground(),
      consoleTheme(brightness).foreground
          .withValues(alpha: conversationLitAlpha),
    );

    // On their line they stay, for the pointer to reach them.
    await mouse.moveTo(delete.center);
    await tester.pumpAndSettle();
    expect(_key('tracker-actions-0'), findsOneWidget);

    // A note takes no reply and no edit, only its deletion.
    await mouse.moveTo(lineOf(tester, 1));
    await tester.pumpAndSettle();
    expect(_key('tracker-actions-0'), findsNothing);
    expect(_key('tracker-action-reply-1'), findsNothing);
    expect(_key('tracker-action-edit-1'), findsNothing);
    expect(_key('tracker-action-delete-1'), findsOneWidget);

    // Off the feed, none.
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(_key('tracker-actions-1'), findsNothing);
  });

  testWidgets('a drag across entries shows no actions', (tester) async {
    await pumpTab(tester);
    final drag = await tester.startGesture(
      lineOf(tester, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await drag.moveTo(lineOf(tester, 3));
    await tester.pump();
    final shown = find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey<String>(:final value) => value.startsWith('tracker-action'),
        _ => false,
      },
    );
    expect(shown, findsNothing);
    await drag.up();
    await tester.pump();
    // Let go, the entry under the pointer shows its actions again.
    await drag.moveTo(lineOf(tester, 3) + const Offset(1, 0));
    await tester.pumpAndSettle();
    expect(_key('tracker-actions-3'), findsOneWidget);
    // They stand over the page, not in its text: a selection copies none.
    expect(feedText(tester), isNot(contains('delete')));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // «нужен вариант печати номера задачи так, чтобы, встречая его, ты мог
  // его разворачивать - выводить название и оборачивать ссылкой, как это
  // делается в Jira» (the owner, 2026-11-28).
  testWidgets('a ⌘-click on #12 opens its tab', (tester) async {
    final opened = <int>[];
    await pumpTab(
      tester,
      list: _list(
        items: [
          _item(),
          {..._item(), 'number': 12, 'folder': '12-head', 'title': 'Heading'},
        ],
      ),
      answer: task(
        entries: [
          {'at': '2026-11-19 16:10', 'author': 'session x', 'text': 'see #12'},
        ],
      ),
      onOpenTask: opened.add,
    );
    expect(feedText(tester), contains('see #12'));
    expect(feedLink(tester, 12), 'saqlume-task:12');

    final words = wordsOf(tester, 0);
    final at = Offset(
      words.left + 5.5 * consoleCell().width,
      words.top + pitchOf(tester) / 2,
    );
    await clickAt(tester, at);
    expect(opened, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, [12]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Task 527: «ссылка на задачу другого проекта». The link comes with the
  // directory, and one an agent wrote to a folder of no known project opens
  // nothing.
  testWidgets('a ⌘-click on tez #41 opens the task of that project', (
    tester,
  ) async {
    final opened = <(String, TrackerRef)>[];
    final links = ConsoleLinks(
      opener: _Opener([]),
      home: '/nonexistent-home',
      hostNames: const {},
      note: (_) {},
    )..trackerItem = (project, ref) => opened.add((project, ref));
    helper.reply('tracker_directory', {
      'mark': 1,
      'projects': [
        {
          'project': '/w/tez',
          'names': ['tez'],
          'numbers': [
            [1, 41],
          ],
          'routines': <String>[],
        },
      ],
    });
    await pumpTab(
      tester,
      list: _list(items: [_item()]),
      answer: task(
        entries: [
          {
            'at': '2026-11-19 16:10',
            'author': 'session x',
            'text': 'see tez #41',
          },
          {
            'at': '2026-11-19 16:11',
            'author': 'session x',
            'text': '[elsewhere](saqlume-task:1?in=%2Fw%2Fevil)',
          },
          {
            'at': '2026-11-19 16:12',
            'author': 'note',
            'text': 'added from offer 2 of #40 in /w/tez by the owner',
          },
        ],
      ),
      links: links,
    );
    Future<void> press(int entry, double column, {int line = 0}) async {
      final words = wordsOf(tester, entry);
      final at = Offset(
        words.left + column * consoleCell().width,
        words.top + (line + 0.5) * pitchOf(tester),
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 500));
    }

    await press(0, 5.5);
    expect(opened, isEmpty, reason: 'the directory is not read yet');
    await tester.runAsync(() async {
      helper.publish({...snapshotJson(), 'tracker_directory_mark': 1});
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
    await press(0, 5.5);
    expect(opened, [('/w/tez', const TrackerNumber(41))]);
    await press(1, 3.5);
    expect(opened, hasLength(1), reason: 'a folder of no known project');
    // «the owner made the task of finding 2 of / tez#40», by the path.
    await press(2, 2.5, line: 1);
    expect(opened.skip(1), [('/w/tez', const TrackerNumber(40))]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Task 426: a routine's key the tracker has opens its routine's tab.
  testWidgets('a ⌘-click on @mail opens its routine\'s tab', (tester) async {
    final opened = <(String, TrackerRef)>[];
    final links = ConsoleLinks(
      opener: _Opener([]),
      home: '/nonexistent-home',
      hostNames: const {},
      note: (_) {},
    )..trackerItem = (project, ref) => opened.add((project, ref));
    await pumpTab(
      tester,
      list: {
        ..._list(items: [_item()]),
        'routine_archive': [
          {'key': 'mail', 'title': 'Mail', 'status': 'done'},
        ],
      },
      answer: task(
        entries: [
          {
            'at': '2026-11-19 16:10',
            'author': 'session x',
            'text': 'see @mail',
          },
        ],
      ),
      links: links,
    );
    expect(feedText(tester), contains('see @mail'));
    final words = wordsOf(tester, 0);
    final at = Offset(
      words.left + 6.5 * consoleCell().width,
      words.top + pitchOf(tester) / 2,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, [(_project, const TrackerRoutineKey('mail'))]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // The owner's task 86: a session names a file `put_file` laid in the
  // task by the name alone. A bare path of the feed was read from the
  // project's folder, where the task's file is not, and looked for in the
  // project, which found another task's file of that name or none.
  testWidgets("a ⌘-click on a file of the task named alone opens it", (
    tester,
  ) async {
    File('$folder/requirements.md').writeAsStringSync('# Requirements');
    final opened = <Uri>[];
    var beeps = 0;
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 16:10',
            'author': 'session tracker',
            'text': 'see `requirements.md`',
          },
        ],
      ),
      links: ConsoleLinks(
        opener: _Opener(opened),
        home: '/nonexistent-home',
        hostNames: const {},
        note: (_) {},
        beep: () => beeps++,
        find: (_, _) async => const [],
      ),
    );
    expect(feedText(tester), contains('see `requirements.md`'));

    final words = wordsOf(tester, 0);
    final at = Offset(
      words.left + 7.5 * consoleCell().width,
      words.top + pitchOf(tester) / 2,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 500));
    expect(beeps, 0);
    expect(opened, [Uri.file('$folder/requirements.md')]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // The project's folder was asked first, and its own `requirements.md`
  // opened in the place of the task's (codex's review of task 86, finding
  // 1).
  testWidgets("a file of the task named alone opens before the project's", (
    tester,
  ) async {
    File('$folder/requirements.md').writeAsStringSync('# Requirements');
    final opened = <Uri>[];
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 16:10',
            'author': 'session tracker',
            'text': 'see `requirements.md`',
          },
        ],
      ),
      links: ConsoleLinks(
        opener: _Opener(opened),
        home: '/nonexistent-home',
        hostNames: const {},
        note: (_) {},
        beep: () => fail('beeped'),
        // The project has a file of the name too.
        exists: (path) =>
            path == '$_project/requirements.md' ||
            FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound,
        find: (_, _) async => const [],
      ),
    );

    final words = wordsOf(tester, 0);
    final at = Offset(
      words.left + 7.5 * consoleCell().width,
      words.top + pitchOf(tester) / 2,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, [Uri.file('$folder/requirements.md')]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a click on a picture opens it', (tester) async {
    File('$folder/img-1.png').writeAsBytesSync(_pngOf(400, 300));
    final tab = await pumpTab(tester);
    final picture = tester.getCenter(_key('tracker-image-2-img-1.png'));

    await clickAt(tester, picture);
    expect(tab.opened, ['$folder/img-1.png']);
    // Under ⌘ the same.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await clickAt(tester, picture);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    expect(tab.opened, ['$folder/img-1.png', '$folder/img-1.png']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('delete deletes an entry, once asked', (tester) async {
    await pumpTab(tester);

    await act(tester, 2, 'delete');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(changes(), isEmpty);

    await act(tester, 2, 'delete');
    await tester.runAsync(() async {
      await tester.tap(_key('tracker-entry-delete-confirm'));
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
    expect(changes(), [
      {
        'kind': 'delete_entry',
        'number': 13,
        'entry': 2,
        'at': '2026-11-19 16:10',
        'author': 'session tracker',
      },
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  Future<void> send(WidgetTester tester) async {
    await tester.runAsync(() async {
      await enter(tester);
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
  }

  testWidgets('Edit puts the comment in the field, Enter changes it', (
    tester,
  ) async {
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 15:52',
            'author': 'owner',
            'text': 'As it is\n\n![](img-1.png)',
          },
          {'at': '2026-11-19 16:10', 'author': 'session tracker', 'text': 'Ok'},
        ],
      ),
    );
    await tester.enterText(_key('tracker-comment'), 'a draft');
    await tester.pump();
    final mouse = await mouseOf(tester);
    await mouse.moveTo(lineOf(tester, 1));
    await tester.pumpAndSettle();
    // Only the owner's entries are edited.
    expect(_key('tracker-action-reply-1'), findsOneWidget);
    expect(_key('tracker-action-edit-1'), findsNothing);
    expect(_key('tracker-action-delete-1'), findsOneWidget);

    await act(tester, 0, 'edit');
    expect(fieldText(tester, 'tracker-comment'), 'As it is');
    expect(find.text('Editing'), findsOneWidget);
    expect(_key('tracker-kept-0'), findsOneWidget);

    // Escape lets it go: the draft is back.
    await tester.tap(_key('tracker-comment'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'tracker-comment'), 'a draft');
    expect(_key('tracker-field-bar'), findsNothing);
    expect(_key('tracker-kept-0'), findsNothing);

    await act(tester, 0, 'edit');
    await tester.enterText(_key('tracker-comment'), 'As it was');
    await tester.tap(_key('tracker-kept-remove-0'));
    await tester.pumpAndSettle();
    await send(tester);
    expect(changes(), [
      {
        'kind': 'edit_entry',
        'number': 13,
        'entry': 0,
        'at': '2026-11-19 15:52',
        'author': 'owner',
        'text': 'As it was',
        'keep': <String>[],
      },
    ]);
    expect(fieldText(tester, 'tracker-comment'), 'a draft');
    expect(_key('tracker-field-bar'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // The × of an entry's picture, the last thing before the tab was left:
  // the edit came back with the picture taken away (review of task 209,
  // finding 1).
  testWidgets('a picture taken from an edit stays away when the tab comes '
      'back', (tester) async {
    final tab = await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 15:52',
            'author': 'owner',
            'text': 'As it is\n\n![](img-1.png)',
          },
          {'at': '2026-11-19 16:10', 'author': 'session tracker', 'text': 'Ok'},
        ],
      ),
    );
    final mouse = await mouseOf(tester);
    await mouse.moveTo(lineOf(tester, 1));
    await tester.pumpAndSettle();
    await act(tester, 0, 'edit');
    expect(_key('tracker-kept-0'), findsOneWidget);

    await tester.tap(_key('tracker-kept-remove-0'));
    await tester.pumpAndSettle();
    expect(_key('tracker-kept-0'), findsNothing);

    await leaveTab(tester);
    await showTab(tester, tab.book);
    expect(find.text('Editing'), findsOneWidget);
    expect(fieldText(tester, 'tracker-comment'), 'As it is');
    expect(_key('tracker-kept-0'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Reply answers an entry, its quote shown over the words', (
    tester,
  ) async {
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 16:10',
            'author': 'session tracker',
            'text': 'Done:\nall of it',
          },
          {
            'at': '2026-11-19 16:20',
            'author': 'owner',
            'text':
                '> 2026-11-19 16:10 · session tracker\n> Done:\n> all of it'
                '\n\nThanks',
          },
        ],
      ),
    );
    expect(feedText(tester), contains('Thanks'));
    // The quote names its writer by its sign, quiet, as the Conversation
    // draws what is past: «писать, где трекер, а где агент, где я, не надо»
    // (the owner, 2026-11-28).
    final page = pageOf(tester);
    final quote = entryFrames(tester)[1].spans.first;
    expect(quote.ink, MdInk.quiet);
    final quoted = page.text.substring(quote.start, quote.end);
    expect(quoted, contains('⏺'));
    expect(quoted, contains('Done:'));
    expect(quoted, isNot(contains('tracker')));

    await act(tester, 1, 'reply');
    // The entry answered by its writer's sign, the owner's ❯ in the owner's
    // colour.
    expect(find.text('Reply to ❯'), findsOneWidget);
    final bar = tester.widget<Text>(_key('tracker-field-bar-title'));
    TextSpan? signed;
    bar.textSpan!.visitChildren((span) {
      if (span is TextSpan && span.text == '❯') signed = span;
      return signed == null;
    });
    expect(signed!.style!.color, isNotNull);
    await tester.enterText(_key('tracker-comment'), 'Me again');
    await send(tester);
    expect(changes(), [
      {
        'kind': 'comment',
        'number': 13,
        'text': 'Me again',
        'reply': {'entry': 1, 'at': '2026-11-19 16:20', 'author': 'owner'},
        'delivered': false,
      },
    ]);
    expect(_key('tracker-field-bar'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('the × of a picture takes it out of the entry, once asked', (
    tester,
  ) async {
    File('$folder/img-1.png').writeAsBytesSync(_pngOf(400, 300));
    File('$folder/img-2.png').writeAsBytesSync(_pngOf(400, 300));
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 16:10',
            'author': 'session tracker',
            'text': 'Two: ![](img-1.png) ![](img-2.png)',
          },
        ],
      ),
    );
    final remove = _key('tracker-image-remove-0-img-2.png');
    final other = _key('tracker-image-remove-0-img-1.png');
    expect(remove.hitTestable(), findsNothing);
    final mouse = await mouseOf(tester);
    await mouse.moveTo(tester.getCenter(_key('tracker-image-0-img-2.png')));
    await tester.pumpAndSettle();
    // «крестик удаления картинки показывай только у той картинки, где
    // указатель».
    expect(remove.hitTestable(), findsOneWidget);
    expect(other.hitTestable(), findsNothing);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('Delete the picture?'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(_key('tracker-entry-delete-confirm'));
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();
    expect(changes(), [
      {
        'kind': 'edit_entry',
        'number': 13,
        'entry': 0,
        'at': '2026-11-19 16:10',
        'author': 'session tracker',
        'keep': ['img-1.png'],
      },
    ]);
  });

  testWidgets('a refusal of the helper is said in the tab', (tester) async {
    await pumpTab(tester);
    helper.refuse(
      'tracker_change',
      code: 'tracker_duplicate',
      message: 'Two folders carry number 13.',
    );
    await tester.enterText(_key('tracker-comment'), 'one');
    await tester.runAsync(() async {
      await enter(tester);
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();

    expect(find.text(_en.trackerRefused('tracker_duplicate')), findsOneWidget);
    expect(fieldText(tester, 'tracker-comment'), 'one');
    // A line of the plate under its bar, as the header's flags: the
    // window's face, with its sign (task 261), not the grid's words under
    // the plate.
    final problem = _key('tracker-task-problem');
    expect(
      find.descendant(of: _key('tracker-heading-plate'), matching: problem),
      findsOneWidget,
    );
    expect(
      tester.getRect(problem).top,
      greaterThan(tester.getRect(_key('tracker-task-bar')).bottom),
    );
    final theme = Theme.of(tester.element(problem));
    final style = tester.widget<Text>(problem).style!;
    expect(style.fontFamily, trackerPlateType(theme, 12).fontFamily);
    expect(style.fontSize, 12);
    expect(style.color, theme.colorScheme.error);
    expect(
      find.descendant(
        of: _key('tracker-heading-plate'),
        matching: find.byIcon(Icons.info_outline),
      ),
      findsOneWidget,
    );
  });

  // «из шапки задачи вынеси текст "Что надо сделать" в ленту задачи в виде
  // первого авторского комментария с возможностью ответить и изменить.
  // удалять не надо. полоску с файлами размести под ней» (the owner's task
  // 115, 2026-12-05).
  testWidgets("the request is the feed's first entry, the owner's, with the "
      'files under it', (tester) async {
    await pumpTab(tester);
    final page = feedOf(tester).page!;
    final request = page.request!;
    final frame = pageOf(tester).frames[request.frame];
    expect(request.frame, 0);
    expect(frame.mark, '❯');
    expect(frame.ground, MdGround.said);
    expect(feedText(tester), startsWith('Pictures in the feed, please.'));

    // The files' strip under its words, over the first entry's.
    final files = tester.getRect(_key('tracker-feed-files'));
    final words = wordsOf(tester, trackerRequestEntry);
    expect(files.top, greaterThan(words.bottom));
    expect(files.bottom, lessThanOrEqualTo(wordsOf(tester, 0).top));
    expect(files.left, words.left);
    expect(
      tester.getTopLeft(_key('tracker-file-plan.md')).dy,
      closeTo(files.top, 0.01),
    );
    expect(files.height, page.files!.rows * pitchOf(tester));

    // Answered and changed, never deleted.
    final mouse = await mouseOf(tester);
    await mouse.moveTo(lineOf(tester, trackerRequestEntry));
    await tester.pumpAndSettle();
    expect(_key('tracker-action-reply--1'), findsOneWidget);
    expect(_key('tracker-action-edit--1'), findsOneWidget);
    expect(_key('tracker-action-delete--1'), findsNothing);
  });

  // Over the files, nothing to do: the request's words were offered under
  // them (codex review of task 115, finding 7).
  testWidgets('the files under the request offer no words', (tester) async {
    await pumpTab(tester);
    final mouse = await mouseOf(tester);
    await mouse.moveTo(tester.getCenter(_key('tracker-feed-files')));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'tracker-action',
            ),
      ),
      findsNothing,
    );
  });

  // A name wider than the line wraps beside its ×, in lines the line less
  // the × wide: the strip counts them so, and the file after it stands in
  // the strip, to be pressed (codex review of task 115, finding 4).
  testWidgets('a long file name leaves the next file in the strip', (
    tester,
  ) async {
    final long = 'a-${'b' * 40}-${'c' * 40}-${'d' * 40}-${'e' * 40}.md';
    await pumpTab(tester, answer: task()..['files'] = [long, 'next.md']);
    final strip = tester.getRect(_key('tracker-feed-files'));
    final next = tester.getRect(_key('tracker-file-next.md'));
    expect(next.top, greaterThanOrEqualTo(strip.top));
    expect(next.bottom, lessThanOrEqualTo(strip.bottom + 0.01));
    expect(
      tester.getRect(_key('tracker-files')).bottom,
      lessThanOrEqualTo(strip.bottom + 0.01),
    );
    expect(wordsOf(tester, 0).top, greaterThanOrEqualTo(strip.bottom));
    expect(_key('tracker-file-next.md').hitTestable(), findsOneWidget);
  });

  // Taken into the field and left as it was, the request changed elsewhere
  // meanwhile: Enter sends nothing, not the words it took over the new
  // ones (codex review of task 115, finding 1).
  testWidgets('an edit left as it was keeps a request changed elsewhere', (
    tester,
  ) async {
    await pumpTab(tester);
    await act(tester, trackerRequestEntry, 'edit');
    helper
      ..reply('tracker_task', task()..['body'] = 'New request.')
      ..reply('tracker_list', _list(revision: 5));
    await answered(tester, () async => helper.publish(_snapshot(5)));
    expect(feedText(tester), startsWith('New request.'));

    await answered(tester, () => enter(tester));
    expect(changes(), isEmpty);
    expect(_key('tracker-field-bar'), findsNothing);
  });

  // The request changed in the field and left waits as the tab's draft,
  // edited, the comment put aside with it: «недописанное само не уходит:
  // ни при уходе с вкладки, ни по ⌘Q» (the owner's task 209), where it
  // went (codex review of task 115, finding 3). Esc lets the edit go and
  // brings the comment back.
  testWidgets('a request changed and left waits, edited, for the tab', (
    tester,
  ) async {
    final tab = await pumpTab(tester);
    final path = trackerTabPath(_project, TrackerNumber(13));
    await tester.enterText(_key('tracker-comment'), 'Half a comment');
    await act(tester, trackerRequestEntry, 'edit');
    await tester.enterText(_key('tracker-comment'), 'More pictures.');
    await leaveTab(tester);
    expect(changes(), isEmpty);

    await showTab(tester, tab.book);
    await answered(tester, () async {});
    expect(fieldText(tester, 'tracker-comment'), 'More pictures.');
    expect(_key('tracker-field-bar'), findsOneWidget);
    expect(tab.book.draft(path)?.text, 'Half a comment');

    await tester.tap(_key('tracker-comment'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(fieldText(tester, 'tracker-comment'), 'Half a comment');
    expect(_key('tracker-field-bar'), findsNothing);
    expect(tab.book.draft(path)?.edit, isNull);
    expect(changes(), isEmpty);
  });

  // «Для ответа — на какую запись он пишется», and the cursor where it
  // stood (the owner's task 209).
  testWidgets('a reply comes back with the tab, its words selected as left', (
    tester,
  ) async {
    final tab = await pumpTab(tester);
    await act(tester, trackerRequestEntry, 'reply');
    await tester.enterText(_key('tracker-comment'), 'Which ones?');
    tester.widget<TextField>(_key('tracker-comment')).controller!.selection =
        const TextSelection(baseOffset: 6, extentOffset: 10);
    await tester.pump();
    await leaveTab(tester);
    expect(changes(), isEmpty);

    await showTab(tester, tab.book);
    await answered(tester, () async {});
    expect(find.text('Reply to ❯'), findsOneWidget);
    final field = tester.widget<TextField>(_key('tracker-comment')).controller!;
    expect(field.text, 'Which ones?');
    expect(
      field.selection,
      const TextSelection(baseOffset: 6, extentOffset: 10),
    );
  });

  testWidgets('a request taken into the field and left as it was stays', (
    tester,
  ) async {
    await pumpTab(tester);
    await act(tester, trackerRequestEntry, 'edit');
    await leaveTab(tester);
    expect(changes(), isEmpty);
  });

  testWidgets("a reply to the request quotes it, and the request counts it", (
    tester,
  ) async {
    await pumpTab(tester);
    await act(tester, trackerRequestEntry, 'reply');
    expect(find.text('Reply to ❯'), findsOneWidget);
    await tester.enterText(_key('tracker-comment'), 'Which ones?');
    await answered(tester, () => enter(tester));
    expect(changes(), [
      {
        'kind': 'comment',
        'number': 13,
        'text': '> request\n> Pictures in the feed, please.\n\nWhich ones?',
        'delivered': false,
      },
    ]);

    // As the helper writes it, the reply shows its quote, and the request
    // its count of replies.
    helper
      ..reply(
        'tracker_task',
        task(
          entries: [
            {
              'at': '2026-11-19 17:00',
              'author': 'owner',
              'text':
                  '> request\n> Pictures in the feed, please.\n\nWhich ones?',
            },
          ],
        ),
      )
      ..reply('tracker_list', _list(revision: 5));
    await answered(tester, () async => helper.publish(_snapshot(5)));
    final page = feedOf(tester).page!;
    expect(page.entries.single.quoted, trackerRequestEntry);
    expect(page.request!.replies, [0]);
    final quote = page.entries.single.quote!;
    expect(page.text.substring(quote.start, quote.end), contains('❯'));
  });

  // Its quote pressed, a reply takes the feed up to the request (codex
  // review of task 115, finding 12).
  testWidgets("a reply's quote of the request takes the feed to it", (
    tester,
  ) async {
    final entries = _entries(30);
    entries[29] = {
      ...entries[29],
      'text': '> request\n> Pictures in the feed, please.\n\nanswer',
    };
    await pumpTab(tester, answer: task(entries: entries));
    final feed = tester.getRect(_key('tracker-feed'));
    expect(
      feedOf(tester).wordsOf(trackerRequestEntry)?.bottom ?? feed.top - 1,
      lessThan(feed.top),
    );

    await clickAt(tester, lineOf(tester, 29));

    final request = wordsOf(tester, trackerRequestEntry);
    expect(request.top, greaterThanOrEqualTo(feed.top));
    expect(request.bottom, lessThanOrEqualTo(feed.bottom));
  });

  testWidgets('a request with no words says what goes there and takes them', (
    tester,
  ) async {
    final words = lookupAppLocalizations(const Locale('en'));
    await pumpTab(
      tester,
      list: _list(items: [_item(status: 'open')]),
      answer: task(status: 'open')..['body'] = '',
    );
    final page = feedOf(tester).page!;
    expect(feedText(tester), startsWith(words.trackerRequestHint));
    final hint = pageOf(tester).frames[page.request!.frame].spans.single;
    expect(hint.ink, MdInk.quiet);
    expect(page.request!.canReply, isFalse);

    await act(tester, trackerRequestEntry, 'edit');
    expect(fieldText(tester, 'tracker-comment'), isEmpty);
    // The request takes words alone: a picture pasted waits for nothing.
    await pastePicture(tester);
    expect(_key('tracker-pasted'), findsNothing);
    await tester.enterText(_key('tracker-comment'), 'Do it.');
    await answered(tester, () => enter(tester));
    expect(changes(), [
      {'kind': 'edit', 'number': 13, 'body': 'Do it.'},
    ]);
  });

  // «после того как задача взята в работу убрать пустое поле "Что надо
  // сделать"», «дописать владелец сможет коммантрием» (the owner's task
  // 217): a task taken shows no empty request, one waiting to be taken does.
  for (final status in ['working', 'review', 'returned']) {
    testWidgets('a task $status shows no empty request', (tester) async {
      final words = lookupAppLocalizations(const Locale('en'));
      await pumpTab(
        tester,
        list: _list(items: [_item(status: status)]),
        answer: task(status: status)..['body'] = '',
      );
      expect(feedOf(tester).page!.request, isNull);
      expect(feedText(tester), isNot(contains(words.trackerRequestHint)));
    });
  }

  for (final status in ['open', 'waiting', 'deferred']) {
    testWidgets('a task $status keeps its empty request', (tester) async {
      final words = lookupAppLocalizations(const Locale('en'));
      await pumpTab(
        tester,
        list: _list(items: [_item(status: status)]),
        answer: task(status: status)..['body'] = '',
      );
      expect(feedOf(tester).page!.request, isNotNull);
      expect(feedText(tester), startsWith(words.trackerRequestHint));
    });
  }

  testWidgets('a task taken shows its request with words', (tester) async {
    await pumpTab(
      tester,
      list: _list(items: [_item(status: 'working')]),
      answer: task(status: 'working'),
    );
    expect(feedOf(tester).page!.request, isNotNull);
    expect(feedText(tester), startsWith('Pictures in the feed, please.'));
  });

  testWidgets('the title is changed in place, the request in the field', (
    tester,
  ) async {
    final words = lookupAppLocalizations(const Locale('en'));
    await pumpTab(tester);

    await tester.enterText(_key('tracker-task-title'), 'Pictures');
    await tester.runAsync(() async {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpEventQueue();
    });
    // The offer to rename the folder comes under the title.
    await tester.pumpAndSettle();
    // «из шапки задачи вынеси текст "Что надо сделать" в ленту задачи в виде
    // первого авторского комментария с возможностью ответить и изменить»
    // (the owner's task 115, 2026-12-05): its «Edit» puts it into the field.
    await act(tester, trackerRequestEntry, 'edit');
    expect(
      fieldText(tester, 'tracker-comment'),
      'Pictures in the feed, please.',
    );
    expect(find.text(words.trackerEditingRequest), findsOneWidget);
    await tester.enterText(_key('tracker-comment'), 'More pictures.');
    await answered(tester, () => enter(tester));

    expect(changes(), [
      {'kind': 'edit', 'number': 13, 'title': 'Pictures'},
      {'kind': 'edit', 'number': 13, 'body': 'More pictures.'},
    ]);
    expect(fieldText(tester, 'tracker-comment'), isEmpty);
  });

  // «при редактировании описания в поле "Что нужно сделать" в задаче
  // добавляется зачем-то перевод строки» (the owner, 2026-11-30): the file
  // ends the request with a line break, the field does not show it.
  testWidgets('the request edits without the line break its file ends with', (
    tester,
  ) async {
    await pumpTab(
      tester,
      answer: task()..['body'] = '  Pictures in the feed,\r\nplease.\n',
    );
    await act(tester, trackerRequestEntry, 'edit');
    // Leading spaces stay; the file's CRLF reads as the field's lines.
    expect(
      fieldText(tester, 'tracker-comment'),
      '  Pictures in the feed,\nplease.',
    );

    // Left as it was, Enter sends nothing and lets the edit go.
    await answered(tester, () => enter(tester));
    expect(changes(), isEmpty);
    expect(_key('tracker-field-bar'), findsNothing);

    // Blank lines typed at its end do not go to the file.
    await act(tester, trackerRequestEntry, 'edit');
    await tester.enterText(_key('tracker-comment'), 'More pictures.\n\n');
    await answered(tester, () => enter(tester));
    expect(changes(), [
      {'kind': 'edit', 'number': 13, 'body': 'More pictures.'},
    ]);
  });

  // The owner's task 646.
  group('a quote of the feed', () {
    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
    const field = 'tracker-comment';
    FocusNode keys(WidgetTester tester) =>
        tester.widget<TextField>(_key(field)).focusNode!;

    /// Chooses [words] of the feed and presses Command-'.
    Future<void> quote(WidgetTester tester, String words) async {
      final start = feedText(tester).indexOf(words);
      expect(start, isNonNegative);
      await tester.tapAt(lineOf(tester, 0), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      tester
          .state<MdGridViewState>(find.byType(MdGridView))
          .debugSelect(MdSelection(start, start + words.length));
      await tester.pump();
      const meta = LogicalKeyboardKey.metaLeft;
      await tester.sendKeyDownEvent(meta, platform: 'macos');
      await tester.sendKeyEvent(
        LogicalKeyboardKey.quoteSingle,
        physicalKey: PhysicalKeyboardKey.quote,
      );
      await tester.sendKeyUpEvent(meta, platform: 'macos');
      await tester.pumpAndSettle();
    }

    testWidgets("goes into the comment, back by Command-Z, its draft's own", (
      tester,
    ) async {
      await pumpTab(tester);
      await tester.pump(const Duration(milliseconds: 600));
      await quote(tester, 'Too wide');
      expect(fieldText(tester, field), '> Too wide\n\n');
      expect(keys(tester).hasPrimaryFocus, isTrue);
      final value = tester.widget<TextField>(_key(field)).controller!.value;
      expect(value.selection.extentOffset, value.text.length);
      await tester.pump(const Duration(milliseconds: 600));
      const meta = LogicalKeyboardKey.metaLeft;
      await tester.sendKeyDownEvent(meta, platform: 'macos');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, platform: 'macos');
      await tester.sendKeyUpEvent(meta, platform: 'macos');
      await tester.pump();
      expect(fieldText(tester, field), isEmpty);
    }, variant: macOS);

    for (final action in ['reply', 'edit']) {
      testWidgets('goes into the $action the field holds', (tester) async {
        await pumpTab(tester);
        await act(tester, 0, action);
        final before = fieldText(tester, field);
        await quote(tester, 'Too wide');
        expect(_key('tracker-field-bar'), findsOneWidget);
        expect(
          fieldText(tester, field),
          '${before.isEmpty ? '' : '$before\n\n'}> Too wide\n\n',
        );
      }, variant: macOS);
    }

    // The menu gives the keys back to what had them as it closes.
    testWidgets('by the menu leaves the keys in the field', (tester) async {
      await pumpTab(tester);
      final start = feedText(tester).indexOf('As it is');
      final at = lineOf(tester, 0);
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      tester
          .state<MdGridViewState>(find.byType(MdGridView))
          .debugSelect(MdSelection(start, start + 'As it is'.length));
      await tester.pump();
      await tester.tapAt(
        at,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quote'));
      await tester.pumpAndSettle();
      expect(fieldText(tester, field), '> As it is\n\n');
      expect(keys(tester).hasPrimaryFocus, isTrue);
    }, variant: macOS);

    for (final closed in [false, true]) {
      testWidgets('has ${closed ? 'no' : 'a'} place where the field is '
          '${closed ? 'closed' : 'open'}', (tester) async {
        await pumpTab(tester, answer: task(duplicate: closed));
        expect(
          pageOf(tester).quoteTo?.call()?.take,
          closed ? isNull : isNotNull,
        );
      });
    }
  });

  // One field stands for the comment and for the edits, and Command-Z in
  // an edit brought the comment's words into it: Enter wrote them over the
  // request. After the edit it brought the edit's into the comment (task
  // 362).
  group('Command-Z in the field', () {
    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
    const field = 'tracker-comment';

    Future<void> undo(WidgetTester tester, {bool again = false}) async {
      const meta = LogicalKeyboardKey.metaLeft;
      const shift = LogicalKeyboardKey.shiftLeft;
      await tester.sendKeyDownEvent(meta, platform: 'macos');
      if (again) await tester.sendKeyDownEvent(shift, platform: 'macos');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, platform: 'macos');
      if (again) await tester.sendKeyUpEvent(shift, platform: 'macos');
      await tester.sendKeyUpEvent(meta, platform: 'macos');
      await tester.pump();
    }

    /// Past the half a second Flutter keeps what was typed for.
    Future<void> settle(WidgetTester tester) =>
        tester.pump(const Duration(milliseconds: 600));

    /// Neither step brings anything but [text], at once and once settled.
    Future<void> holds(WidgetTester tester, String text) async {
      for (final wait in [false, true]) {
        if (wait) {
          await settle(tester);
          // Drawn as the helper answers, the field counts its half a second
          // by the clock itself.
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 600)),
          );
        }
        for (final again in [false, false, true, false]) {
          await undo(tester, again: again);
          expect(fieldText(tester, field), text, reason: 'settled: $wait');
        }
      }
    }

    for (final (what, entry, own) in [
      ('the request', trackerRequestEntry, 'Pictures in the feed, please.'),
      ('an entry', 0, null),
    ]) {
      for (final sent in [false, true]) {
        testWidgets('as $what is edited, then ${sent ? 'sent' : 'let go'}, '
            'brings no words of one into the other', (tester) async {
          await pumpTab(tester);
          await tester.enterText(_key(field), 'Half');
          await settle(tester);
          await tester.enterText(_key(field), 'Half a comment');
          await act(tester, entry, 'edit');
          final took = fieldText(tester, field);
          if (own != null) expect(took, own);
          expect(took, isNot('Half a comment'));
          await holds(tester, took);

          // The edit's own steps, down to the words it took.
          await tester.enterText(_key(field), 'More');
          await settle(tester);
          await tester.enterText(_key(field), 'More pictures.');
          await settle(tester);
          await undo(tester);
          expect(fieldText(tester, field), 'More');
          await undo(tester);
          expect(fieldText(tester, field), took);
          await undo(tester, again: true);
          await undo(tester, again: true);
          expect(fieldText(tester, field), 'More pictures.');
          await tester.enterText(_key(field), 'More pictures. And');

          if (sent) {
            await answered(tester, () => enter(tester));
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
          }
          expect(_key('tracker-field-bar'), findsNothing);
          expect(fieldText(tester, field), 'Half a comment');
          expect(
            tester.widget<TextField>(_key(field)).focusNode!.hasPrimaryFocus,
            isTrue,
          );
          await holds(tester, 'Half a comment');
          await tester.enterText(_key(field), 'Half a comment more');
          await settle(tester);
          await undo(tester);
          expect(fieldText(tester, field), 'Half a comment');
          expect(changes(), hasLength(sent ? 1 : 0));
        }, variant: macOS);
      }
    }

    // A guard: an edit the helper took while it was written on is one edit.
    testWidgets('goes on in an edit written on while it was sent', (
      tester,
    ) async {
      await pumpTab(tester);
      await act(tester, trackerRequestEntry, 'edit');
      await settle(tester);
      await tester.enterText(_key(field), 'More pictures.');
      await settle(tester);
      helper.hold('tracker_change');
      await enter(tester);
      await tester.enterText(_key(field), 'More pictures. And sounds.');
      await answered(tester, () async => helper.letGo('tracker_change'));
      await settle(tester);
      await undo(tester);
      expect(fieldText(tester, field), 'More pictures.');
      await undo(tester, again: true);
      expect(fieldText(tester, field), 'More pictures. And sounds.');
    }, variant: macOS);
  });

  // The field let the edit go as the helper took it, and what was written
  // while it went was gone with it (task 362); a comment's words stayed.
  group('written while an edit of', () {
    const request = 'the request';
    for (final (what, entry) in [
      (request, trackerRequestEntry),
      ('an entry', 0),
    ]) {
      Map<String, Object?> change(String text) => what == request
          ? {'kind': 'edit', 'number': 13, 'body': text}
          : {
              'kind': 'edit_entry',
              'number': 13,
              'entry': 0,
              'at': '2026-11-19 15:52',
              'author': 'owner',
              'text': text,
              'keep': <String>[],
            };

      testWidgets('$what goes, words stay in the field, edited still', (
        tester,
      ) async {
        await pumpTab(tester);
        await tester.enterText(_key('tracker-comment'), 'Half a comment');
        await act(tester, entry, 'edit');
        await tester.enterText(_key('tracker-comment'), 'More pictures.');
        helper.hold('tracker_change');
        await enter(tester);
        await tester.enterText(
          _key('tracker-comment'),
          'More pictures. And sounds.',
        );
        await answered(tester, () async => helper.letGo('tracker_change'));
        expect(changes(), [change('More pictures.')]);
        expect(
          fieldText(tester, 'tracker-comment'),
          'More pictures. And sounds.',
        );
        expect(_key('tracker-field-bar'), findsOneWidget);

        // Sent too, the edit is done, and the comment is back.
        await answered(tester, () => enter(tester));
        expect(changes(), [
          change('More pictures.'),
          change('More pictures. And sounds.'),
        ]);
        expect(_key('tracker-field-bar'), findsNothing);
        expect(fieldText(tester, 'tracker-comment'), 'Half a comment');
      });

      testWidgets('$what goes, the tab left, words wait for it', (
        tester,
      ) async {
        final tab = await pumpTab(tester);
        await act(tester, entry, 'edit');
        await tester.enterText(_key('tracker-comment'), 'More pictures.');
        helper.hold('tracker_change');
        await enter(tester);
        await tester.enterText(
          _key('tracker-comment'),
          'More pictures. And sounds.',
        );
        await leaveTab(tester);
        await answered(tester, () async => helper.letGo('tracker_change'));
        await showTab(tester, tab.book);
        await answered(tester, () async {});
        expect(
          fieldText(tester, 'tracker-comment'),
          'More pictures. And sounds.',
        );
        expect(_key('tracker-field-bar'), findsOneWidget);
      });
    }

    // Enter on the words that went sends nothing again.
    testWidgets('the request goes and taken back, the edit is done', (
      tester,
    ) async {
      await pumpTab(tester);
      await act(tester, trackerRequestEntry, 'edit');
      await tester.enterText(_key('tracker-comment'), 'More pictures.');
      helper.hold('tracker_change');
      await enter(tester);
      await tester.enterText(_key('tracker-comment'), 'More pictures. And');
      await answered(tester, () async => helper.letGo('tracker_change'));
      await tester.enterText(_key('tracker-comment'), 'More pictures.');
      await answered(tester, () => enter(tester));
      expect(changes(), hasLength(1));
      expect(_key('tracker-field-bar'), findsNothing);
    });

    testWidgets('an entry goes, a picture stays, the words with it', (
      tester,
    ) async {
      await pumpTab(tester);
      await act(tester, 0, 'edit');
      await tester.enterText(_key('tracker-comment'), 'More pictures.');
      helper.hold('tracker_change');
      await enter(tester);
      final pasted = await pastePicture(tester);
      await answered(tester, () async => helper.letGo('tracker_change'));
      expect(_key('tracker-field-bar'), findsOneWidget);
      expect(File(pasted).existsSync(), isTrue);
      await answered(tester, () => enter(tester));
      expect(changes().last['images'], [pasted]);
      expect(changes().last['text'], 'More pictures.');
      expect(_key('tracker-field-bar'), findsNothing);
      expect(File(pasted).existsSync(), isFalse);
    });
  });

  testWidgets('a broken header or a second folder leaves the fields alone', (
    tester,
  ) async {
    final words = lookupAppLocalizations(const Locale('en'));
    await pumpTab(tester, answer: task(headerBroken: true, duplicate: true));

    expect(find.text(words.trackerHeaderBroken), findsOneWidget);
    expect(find.text(words.trackerTwoFolders), findsOneWidget);
    expect(tester.widget<TextField>(_key('tracker-task-title')).readOnly, true);
    // Its request is neither answered nor changed.
    final request = feedOf(tester).page!.request!;
    expect(request.canReply, isFalse);
    expect(request.canEdit, isFalse);
    expect(tester.widget<TextField>(_key('tracker-comment')).enabled, false);
  });

  testWidgets('a new revision reloads the feed', (tester) async {
    await pumpTab(tester);
    expect(taskReads(), 1);
    expect(feedText(tester), isNot(contains('Fixed')));

    helper
      ..reply(
        'tracker_task',
        task(
          entries: [
            {'at': '2026-11-19 17:00', 'author': 'session x', 'text': 'Fixed'},
          ],
        ),
      )
      ..reply('tracker_list', _list(revision: 5));
    await tester.runAsync(() async {
      helper.publish(_snapshot(5));
      await pumpEventQueue();
    });
    await tester.pumpAndSettle();

    expect(taskReads(), 2);
    expect(feedText(tester), contains('Fixed'));
  });

  testWidgets('a change of another task does not read the tab\'s again', (
    tester,
  ) async {
    Map<String, Object?> other(String stamp) => {
      ..._item(stamp: stamp),
      'number': 14,
      'folder': '14-other',
    };
    await pumpTab(
      tester,
      list: _list(
        items: [
          _item(stamp: 'a'),
          other('x'),
        ],
      ),
    );
    expect(taskReads(), 1);

    // The neighbour edited: a new revision, the tab's own stamp as it was.
    await listAgain(
      tester,
      5,
      items: [
        _item(stamp: 'a'),
        other('y'),
      ],
    );
    await tester.pumpAndSettle();
    expect(taskReads(), 1, reason: 'a neighbour\'s change read the task');

    // The task itself edited, in an editor too: its stamp is another.
    helper.reply(
      'tracker_task',
      task(
        entries: [
          {'at': '2026-11-19 17:00', 'author': 'session x', 'text': 'Fixed'},
        ],
      ),
    );
    await listAgain(
      tester,
      6,
      items: [
        _item(stamp: 'b'),
        other('y'),
      ],
    );
    await tester.pumpAndSettle();
    expect(taskReads(), 2);
    expect(feedText(tester), contains('Fixed'));
  });

  // An epic's answer carries its tasks' rows (task 322): a round of a task
  // changes the task's stamp, not the epic's, and the epic's tab read it
  // again no more (codex review of task 322, finding 5).
  testWidgets('a change of an epic\'s task reads the epic\'s tab again', (
    tester,
  ) async {
    Map<String, Object?> child(String stamp) => {
      ..._item(stamp: stamp),
      'number': 14,
      'folder': '14-child',
      'epic': 13,
    };
    await pumpTab(
      tester,
      list: _list(
        items: [
          _item(stamp: 'a', isEpic: true),
          child('x'),
        ],
      ),
    );
    expect(taskReads(), 1);

    await listAgain(
      tester,
      5,
      items: [
        _item(stamp: 'a', isEpic: true),
        child('y'),
      ],
    );
    await tester.pumpAndSettle();
    expect(taskReads(), 2, reason: 'its task\'s change left the epic as read');
  });

  testWidgets('a folder renamed or a twin number reads the task again', (
    tester,
  ) async {
    // Renamed in the Finder the folder keeps its file, and the stamp with
    // it; a twin folder leaves this one as it was (codex's review of task
    // 159's backlog, finding 1).
    await pumpTab(
      tester,
      list: _list(items: [_item(stamp: 'a')]),
    );
    expect(taskReads(), 1);

    await listAgain(
      tester,
      5,
      items: [
        {..._item(stamp: 'a'), 'folder': '13-renamed'},
      ],
    );
    await tester.pumpAndSettle();
    expect(taskReads(), 2, reason: 'a renamed folder was not read again');

    await listAgain(
      tester,
      6,
      items: [
        {..._item(stamp: 'a', duplicate: true), 'folder': '13-renamed'},
      ],
    );
    await tester.pumpAndSettle();
    expect(taskReads(), 3, reason: 'a twin number was not read again');
  });

  testWidgets('a reading refused is read again on the next change', (
    tester,
  ) async {
    await pumpTab(
      tester,
      list: _list(items: [_item(stamp: 'a')]),
    );
    expect(taskReads(), 1);

    // The task edited, and the helper refuses its reading once (codex's
    // review of task 159's backlog, finding 3).
    helper.refuse('tracker_task', code: 'busy', message: 'not now');
    await listAgain(tester, 5, items: [_item(stamp: 'b')]);
    await tester.pumpAndSettle();
    expect(taskReads(), 2);

    helper
      ..stopRefusing('tracker_task')
      ..reply(
        'tracker_task',
        task(
          entries: [
            {'at': '2026-11-19 17:00', 'author': 'session x', 'text': 'Fixed'},
          ],
        ),
      );
    // A change of another task's: the stamp of this one as it was.
    await listAgain(
      tester,
      6,
      items: [
        _item(stamp: 'b'),
        {..._item(stamp: 'x'), 'number': 14, 'folder': '14-other'},
      ],
    );
    await tester.pumpAndSettle();
    expect(taskReads(), 3);
    expect(feedText(tester), contains('Fixed'));
  });

  testWidgets('a new revision keeps the comment typed and its picture', (
    tester,
  ) async {
    await pumpTab(tester);
    final pasted = await pastePicture(tester);
    await tester.enterText(_key('tracker-comment'), 'half a thought');

    helper
      ..reply(
        'tracker_task',
        task(
          entries: [
            {'at': '2026-11-19 17:00', 'author': 'session x', 'text': 'Fixed'},
          ],
        ),
      )
      ..reply('tracker_list', _list(revision: 5));
    await answered(tester, () async => helper.publish(_snapshot(5)));

    expect(feedText(tester), contains('Fixed'));
    expect(fieldText(tester, 'tracker-comment'), 'half a thought');
    expect(_key('tracker-pasted'), findsOneWidget);
    expect(File(pasted).existsSync(), isTrue);
  });

  testWidgets('a field in the keys sends its edit when the tab is left', (
    tester,
  ) async {
    await pumpTab(tester);
    await tester.enterText(_key('tracker-task-title'), 'Pictures');
    await tester.runAsync(pumpEventQueue);
    expect(changes(), isEmpty);

    await leaveTab(tester);

    expect(changes(), [
      {'kind': 'edit', 'number': 13, 'title': 'Pictures'},
    ]);
  });

  testWidgets('an edit refused after the tab is left is said by the book', (
    tester,
  ) async {
    final tab = await pumpTab(tester);
    helper.refuse(
      'tracker_change',
      code: 'tracker_write_failed',
      message: 'Could not write.',
    );
    await tester.enterText(_key('tracker-task-title'), 'Pictures');

    await leaveTab(tester);

    expect(changes(), [
      {'kind': 'edit', 'number': 13, 'title': 'Pictures'},
    ]);
    expect(
      tab.book.problem(_project),
      isA<HelperProtocolException>().having(
        (error) => error.code,
        'code',
        'tracker_write_failed',
      ),
    );

    // A change that goes through clears it.
    helper.stopRefusing('tracker_change');
    await tester.runAsync(
      () => tab.book.change(
        _project,
        const TrackerEdit(ref: TrackerNumber(13), title: 'Pictures'),
      ),
    );
    expect(tab.book.problem(_project), isNull);
  });

  testWidgets('a comment typed and its picture wait while the tab is away', (
    tester,
  ) async {
    final tab = await pumpTab(tester);
    final pasted = await pastePicture(tester);
    await tester.enterText(_key('tracker-comment'), 'half a thought');

    await leaveTab(tester);
    expect(File(pasted).existsSync(), isTrue);
    expect(changes(), isEmpty);

    await showTab(tester, tab.book);
    expect(fieldText(tester, 'tracker-comment'), 'half a thought');
    expect(_key('tracker-pasted'), findsOneWidget);

    await tester.tap(_key('tracker-comment'));
    await answered(tester, () => enter(tester));
    expect(changes(), [
      {
        'kind': 'comment',
        'number': 13,
        'text': 'half a thought',
        'images': [pasted],
        'delivered': false,
      },
    ]);
    expect(File(pasted).existsSync(), isFalse);

    // Sent, the comment does not come back with the tab.
    await leaveTab(tester);
    await showTab(tester, tab.book);
    expect(fieldText(tester, 'tracker-comment'), isEmpty);
    expect(_key('tracker-pasted'), findsNothing);
  });

  testWidgets('the feed runs down to the newest entry, the field under it', (
    tester,
  ) async {
    await pumpTab(tester);
    double top(int index) => wordsOf(tester, index).top;

    // The request first, under the heading.
    expect(
      top(trackerRequestEntry),
      greaterThanOrEqualTo(tester.getBottomLeft(_key('tracker-heading')).dy),
    );
    expect(wordsOf(tester, trackerRequestEntry).bottom, lessThan(top(0)));
    expect(top(1), lessThan(top(3)));
    expect(
      wordsOf(tester, 3).bottom,
      lessThan(tester.getTopLeft(_key('tracker-comment')).dy),
    );
  });

  // «внизу 5 пустых строк, как в Беседе» (the owner, 2026-11-28).
  testWidgets("the last entry's actions stand in the first of the five lines "
      'under the feed', (tester) async {
    await pumpTab(tester, answer: task(entries: _entries(30)));
    final mouse = await mouseOf(tester);
    await mouse.moveTo(lineOf(tester, 29));
    await tester.pumpAndSettle();
    final last = wordsOf(tester, 29);
    final actions = tester.getRect(_key('tracker-actions-29'));
    expect(actions.top, moreOrLessEquals(last.bottom, epsilon: 0.01));
    final pitch = pitchOf(tester);
    final feed = tester.getRect(_key('tracker-feed'));
    expect(feed.bottom - last.bottom, closeTo(5 * pitch, pitch));
  });

  testWidgets('a picture stands over its words, the time by its first line', (
    tester,
  ) async {
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 16:10',
            'author': 'session x',
            'text': 'Look:\n\n![](img-1.png)\n\nthe frame',
          },
        ],
      ),
    );
    expect(feedText(tester), contains('Look:'));
    expect(feedText(tester), contains('the frame'));
    final words = wordsOf(tester, 0);
    final picture = tester.getRect(_key('tracker-image-0-img-1.png'));
    expect(picture.bottom, lessThanOrEqualTo(words.top + 0.01));
    // The time takes no line of its own: it stands on the right of the
    // entry's first, the picture's.
    final frame = entryFrames(tester).single;
    expect(frame.aside, isNotNull);
    expect(
      picture.top,
      moreOrLessEquals(words.top - frame.room * pitchOf(tester), epsilon: 0.01),
    );
  });

  testWidgets("notes of a session read in the app's words", (tester) async {
    await pumpTab(
      tester,
      locale: const Locale('ru'),
      answer: task(
        entries: [
          // As the helper sends them: the file's entry keeps its line end.
          for (final text in [
            'taken by app\n',
            'ready for review by app\n',
            'done by app\n',
            "done by app on the owner's word: #48 принимаю\n",
            'released by app\n',
            'added by app\n',
            'file design.md by app\n',
          ])
            {'at': '2026-11-19 15:31', 'author': 'note', 'text': text},
        ],
      )..['files'] = ['design.md'],
    );
    await openAll(tester);
    for (final said in [
      'сессия app взяла задачу',
      'сессия app сдала задачу на проверку',
      'сессия app закрыла задачу',
      // The page's source: the quote is drawn as it is, its marks escaped.
      r'сессия app закрыла задачу по словам владельца: «\#48 принимаю»',
      'сессия app вернула задачу в открытые',
      'задачу завела сессия app',
      'сессия app положила файл [design.md](design.md)',
    ]) {
      expect(feedText(tester), contains(said), reason: said);
    }
    // The plain note of closing reads so too, not only the one quoting.
    expect(
      'сессия app закрыла задачу'.allMatches(feedText(tester)),
      hasLength(2),
    );
  });

  testWidgets('a file a session put shows in the feed and in the heading', (
    tester,
  ) async {
    final answer = task(
      entries: [
        {
          'at': '2026-11-19 15:31',
          'author': 'note',
          'text': 'file img-1.png by app\n',
        },
        {
          'at': '2026-11-19 15:32',
          'author': 'note',
          'text': 'file plan.md by app\n',
        },
      ],
    )..['files'] = ['img-1.png', 'plan.md', 'notes.txt'];
    File('$folder/notes.txt').writeAsStringSync('notes');
    await pumpTab(tester, answer: answer);
    await openAll(tester);

    // The picture under the note's words.
    expect(_key('tracker-image-0-img-1.png'), findsOneWidget);
    // Another file a link in the note's words.
    expect(
      feedText(tester),
      contains('session app put the file [plan.md](plan.md)'),
    );
    // The heading lists every file still, those the feed shows among them:
    // «пропал весь список в шапке. список надо вернуть» (the owner,
    // 2026-11-30).
    expect(_key('tracker-file-notes.txt'), findsOneWidget);
    expect(_key('tracker-file-plan.md'), findsOneWidget);
    expect(_key('tracker-file-img-1.png'), findsOneWidget);
  });

  // Task 605: the sheet of a design is a page, and folded away with the notes
  // of its stage the owner did not see it.
  testWidgets('a page a session put is on show, a ⌘-click opens its tab', (
    tester,
  ) async {
    File('$folder/sheet.html').writeAsStringSync('<p>sheet</p>');
    final opened = <String>[];
    final links =
        ConsoleLinks(
            opener: _Opener([]),
            home: '/nonexistent-home',
            hostNames: const {},
            note: (_) {},
          )
          ..tab = (path, {line, at, from}) {
            opened.add(path);
            return true;
          };
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 15:30',
            'author': 'note',
            'text': 'stage design by app',
          },
          {
            'at': '2026-11-19 15:31',
            'author': 'note',
            'text': 'file design.md by app',
          },
          {
            'at': '2026-11-19 15:32',
            'author': 'note',
            'text': 'file sheet.html by app',
          },
        ],
      )..['files'] = ['design.md', 'sheet.html'],
      links: links,
    );
    const said = 'session app put the file ';
    expect(feedText(tester), contains('$said[sheet.html](sheet.html)'));
    expect(feedText(tester), isNot(contains('design.md')));

    final words = wordsOf(tester, 2);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(
      Offset(
        words.left + (said.length + 2.5) * consoleCell().width,
        words.top + pitchOf(tester) / 2,
      ),
      kind: PointerDeviceKind.mouse,
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, ['$folder/sheet.html']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  group('a file of the folder is deleted', () {
    Map<String, Object?> put() => task(
      entries: [
        {
          'at': '2026-11-19 15:31',
          'author': 'note',
          'text': 'file img-1.png by app\n',
        },
        {
          'at': '2026-11-19 15:32',
          'author': 'note',
          'text': 'file plan.md by app\n',
        },
      ],
    )..['files'] = ['img-1.png', 'notes.txt', 'plan.md'];

    Future<void> confirm(WidgetTester tester) async {
      await tester.runAsync(() async {
        await tester.tap(_key('tracker-entry-delete-confirm'));
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
    }

    Map<String, Object?> deleted(String name) => {
      'kind': 'delete_file',
      'number': 13,
      'name': name,
    };

    // «а как удалить файл из задачи?» (the owner, 2026-11-30): a file
    // the owner put there by hand too.
    testWidgets('by its × in the heading, once asked', (tester) async {
      File('$folder/notes.txt').writeAsStringSync('notes');
      await pumpTab(tester, answer: put());

      await tester.tap(_key('tracker-file-delete-notes.txt'));
      await tester.pumpAndSettle();
      expect(find.text('Delete notes.txt?'), findsOneWidget);
      // Cancel is the default and sends nothing.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);

      await tester.tap(_key('tracker-file-delete-notes.txt'));
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(changes(), [deleted('notes.txt')]);
    });

    testWidgets('by Delete on the note that a session put it', (tester) async {
      await pumpTab(tester, answer: put());

      await openAll(tester);
      await act(tester, 1, 'delete');
      expect(find.text('Delete plan.md?'), findsOneWidget);
      await confirm(tester);
      expect(changes(), [deleted('plan.md')]);
    });

    testWidgets('by the × on the picture a session put', (tester) async {
      await pumpTab(tester, answer: put());

      final mouse = await mouseOf(tester);
      await mouse.moveTo(tester.getCenter(_key('tracker-image-0-img-1.png')));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-image-remove-0-img-1.png'));
      await tester.pumpAndSettle();
      expect(find.text('Delete img-1.png?'), findsOneWidget);
      await confirm(tester);
      expect(changes(), [deleted('img-1.png')]);
    });

    testWidgets('a note of a file gone deletes only itself', (tester) async {
      await pumpTab(tester, answer: put()..['files'] = ['img-1.png']);
      await openAll(tester);

      expect(
        feedText(tester),
        contains('session app put the file plan.md (deleted)'),
      );
      expect(_key('tracker-file-plan.md'), findsNothing);
      await act(tester, 1, 'delete');
      expect(find.text('Delete the comment?'), findsOneWidget);
      await confirm(tester);
      expect(changes().single['kind'], 'delete_entry');
    });

    // Codex review 2026-11-30, finding 16: Cancel is the default, so
    // Return sends nothing.
    testWidgets('Return in the dialog deletes nothing', (tester) async {
      await pumpTab(tester, answer: put());

      await tester.tap(_key('tracker-file-delete-plan.md'));
      await tester.pumpAndSettle();
      expect(find.text('Delete plan.md?'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Delete plan.md?'), findsNothing);
      expect(changes(), isEmpty);
    });

    // Codex review 2026-11-30, finding 8.
    testWidgets('a long name keeps its × in the window', (tester) async {
      final long = '${'a' * 145}.txt';
      await pumpTab(tester, answer: put()..['files'] = [long]);

      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(
        tester.getCenter(_key('tracker-file-delete-$long')).dx,
        lessThan(width),
      );
    });

    // Codex review 2026-11-30, finding 11: the helper refuses a picture
    // the request links, so the heading offers no × for it.
    testWidgets('a picture of the request has no ×', (tester) async {
      await pumpTab(
        tester,
        answer: put()
          ..['body'] = 'See ![](img-1.png)'
          ..['entries'] = <Map<String, Object?>>[],
      );

      expect(_key('tracker-file-img-1.png'), findsOneWidget);
      expect(_key('tracker-file-delete-img-1.png'), findsNothing);
      expect(_key('tracker-file-delete-plan.md'), findsOneWidget);
    });

    // Codex review 2026-11-30, finding 13: a name the helper's decoder
    // refuses gets no ×, which could only fail.
    testWidgets('a name the helper cannot take has no ×', (tester) async {
      await pumpTab(tester, answer: put()..['files'] = ['two\nlines.txt']);

      expect(_key('tracker-file-two\nlines.txt'), findsOneWidget);
      expect(_key('tracker-file-delete-two\nlines.txt'), findsNothing);
    });

    // Codex review 2026-11-30, finding 11: a picture only a reply's quote
    // links is drawn nowhere, so the heading lists it.
    testWidgets('a picture only a quote links stays in the heading', (
      tester,
    ) async {
      await pumpTab(
        tester,
        answer: put()
          ..['entries'] = [
            {
              'at': '2026-11-30 12:00',
              'author': 'owner',
              'text': '> 2026-11-30 11:00 · owner\n> ![](map.png)\n\nNot it.\n',
            },
          ]
          ..['files'] = ['map.png'],
      );

      expect(_key('tracker-file-map.png'), findsOneWidget);
      expect(_key('tracker-file-delete-map.png'), findsOneWidget);
    });

    // Codex review 2026-11-30, finding 12: the helper refuses to change a
    // duplicate's feed, so its picture has no ×.
    testWidgets("a duplicate's picture has no ×", (tester) async {
      await pumpTab(tester, answer: task(duplicate: true));

      final mouse = await mouseOf(tester);
      await mouse.moveTo(tester.getCenter(_key('tracker-image-2-img-1.png')));
      await tester.pumpAndSettle();
      expect(_key('tracker-image-remove-2-img-1.png'), findsNothing);
    });

    // «в комментарии вижу только текст картинки ... но крестик у неё как
    // у картинки. и очень плохо расположен» (the owner, 2026-12-01, task
    // 43): a picture whose size does not read is its name, and its × stands
    // after the name, not over it.
    testWidgets("an unread picture's × stands after its name", (tester) async {
      File('$folder/bad.png').writeAsStringSync('not a picture');
      await pumpTab(
        tester,
        answer: put()
          ..['entries'] = [
            {
              'at': '2026-11-19 15:31',
              'author': 'owner',
              'text': 'See ![](bad.png)\n',
            },
          ]
          ..['files'] = ['bad.png'],
      );

      final remove = _key('tracker-image-remove-0-bad.png');
      expect(remove, findsOneWidget);
      // The entry's, not the files' under the request.
      final name = find.descendant(
        of: find.ancestor(of: remove, matching: find.byType(Row)).first,
        matching: find.text('bad.png'),
      );
      expect(
        tester.getTopLeft(remove).dx,
        greaterThanOrEqualTo(tester.getTopRight(name).dx),
      );
    });

    // Codex review 2026-11-30, finding 9: a note that is not a session's
    // put of this file deletes no file by its picture's ×.
    testWidgets("another note's picture deletes no file", (tester) async {
      File('$folder/map.png').writeAsBytesSync(_png);
      await pumpTab(
        tester,
        answer: put()
          ..['entries'] = [
            {
              'at': '2026-11-19 15:31',
              'author': 'note',
              'text': 'Diagram ![Map](map.png)\n',
            },
          ]
          ..['files'] = ['map.png'],
      );

      final mouse = await mouseOf(tester);
      await mouse.moveTo(tester.getCenter(_key('tracker-image-0-map.png')));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-image-remove-0-map.png'));
      await tester.pumpAndSettle();
      expect(find.text('Delete map.png?'), findsNothing);
      expect(changes(), isEmpty);
    });
  });

  testWidgets("notes of a lead and of the owner read in the app's words", (
    tester,
  ) async {
    await pumpTab(
      tester,
      locale: const Locale('ru'),
      answer: task(
        isEpic: true,
        entries: [
          for (final text in [
            'led by app\n',
            'released by app\n',
            'released by owner\n',
            'session removed by owner\n',
            'mode auto by owner\n',
            'mode interactive by owner\n',
          ])
            {'at': '2026-11-19 15:31', 'author': 'note', 'text': text},
        ],
      ),
    );
    await openAll(tester);
    for (final said in [
      'сессия app ведёт эпик',
      'сессия app отпустила эпик',
      'владелец отпустил сессию',
      // Task 193: the owner deleted the session that held it.
      'владелец удалил сессию, эпик отпущен',
      'владелец переключил режим: самостоятельно',
      'владелец переключил режим: со мной',
    ]) {
      expect(feedText(tester), contains(said), reason: said);
    }
  });

  testWidgets('the owner releasing a task of an epic reads as theirs', (
    tester,
  ) async {
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 15:31',
            'author': 'note',
            'text': 'released by owner\n',
          },
          {
            'at': '2026-11-19 15:32',
            'author': 'note',
            'text': 'released by app\n',
          },
        ],
      ),
    );
    // Their own is on show, the session's folded (task 449).
    expect(feedText(tester), contains('the owner released the session'));
    expect(feedText(tester), isNot(contains('put the task back')));
    await openAll(tester);
    expect(feedText(tester), contains('session app put the task back'));
  });

  testWidgets('a note is known by its whole text, line end aside', (
    tester,
  ) async {
    await pumpTab(
      tester,
      locale: const Locale('ru'),
      answer: task(
        entries: [
          for (final text in [
            'created\n',
            'taken by my app\n',
            'xx taken by app\n',
            'something else\n',
          ])
            {'at': '2026-11-19 15:31', 'author': 'note', 'text': text},
        ],
      ),
    );
    await openAll(tester);
    for (final said in [
      'задача заведена',
      'сессия my app взяла задачу',
      'xx taken by app',
      'something else',
    ]) {
      expect(feedText(tester), contains(said), reason: said);
    }
  });

  // The times as the Conversation writes them: «вчера писать как "вчера"»
  // (the owner, 2026-11-28).
  testWidgets('an entry says its time as the Conversation does', (
    tester,
  ) async {
    await withClock(Clock.fixed(DateTime(2026, 11, 20, 2, 30)), () async {
      await pumpTab(
        tester,
        answer: task(
          entries: [
            {'at': '2026-11-18 10:05', 'author': 'owner', 'text': 'Early'},
            {'at': '2026-11-19 23:58', 'author': 'owner', 'text': 'Late'},
            {'at': '2026-11-20 00:04', 'author': 'session x', 'text': 'On it'},
            {'at': 'some day', 'author': 'session x', 'text': 'Odd'},
          ],
        ),
      );
      final frames = entryFrames(tester);
      for (final (index, said) in [
        (0, 'Nov 18 10:05'),
        (1, 'yest. 23:58'),
        (2, '00:04'),
        // A time that does not read is said as it is.
        (3, 'some day'),
      ]) {
        // By the entry's first line, a cell left for the tick after it.
        expect(frames[index].aside, '$said ');
      }
    });
  });

  testWidgets('the owner\'s entries a session read carry a tick', (
    tester,
  ) async {
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {'at': '2026-11-19 15:52', 'author': 'owner', 'text': 'Read one'},
          {'at': '2026-11-19 16:10', 'author': 'session x', 'text': 'Done'},
          {'at': '2026-11-19 16:40', 'author': 'owner', 'text': 'Unread one'},
        ],
      )..['read'] = 2,
    );

    expect(_key('tracker-read-0'), findsOneWidget);
    // A session's own entry has none: it is not the owner's.
    expect(_key('tracker-read-1'), findsNothing);
    expect(_key('tracker-read-2'), findsNothing);
    // The tick stands in the cell after the time, the last of the entry's
    // first line.
    final cell = consoleCell();
    final feed = tester.getRect(_key('tracker-feed'));
    final columns = (feed.width / cell.width).floor();
    final tick = tester.getRect(_key('tracker-read-0'));
    expect(
      tick.center.dx,
      closeTo(feed.left + (columns - 0.5) * cell.width, 0.5),
    );
    expect(
      tick.center.dy,
      closeTo(wordsOf(tester, 0).top + pitchOf(tester) / 2, 0.5),
    );
  });

  // «агент должен узнавать о том, что сообщение было отредактировано» (the
  // owner's word of 2026-11-20): an entry edited after a session read it
  // waits for the session again.
  testWidgets('an entry edited after a session read it loses its tick', (
    tester,
  ) async {
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {'at': '2026-11-19 15:52', 'author': 'owner', 'text': 'Read one'},
          {
            'at': '2026-11-19 15:58',
            'author': 'owner',
            'text': 'Edited one',
            'edited': true,
          },
        ],
      )..['read'] = 2,
    );

    expect(_key('tracker-read-0'), findsOneWidget);
    expect(_key('tracker-read-1'), findsNothing);
  });

  testWidgets('a tab shown first stands at the newest entry', (tester) async {
    await pumpTab(tester, answer: task(entries: _entries(30)));
    final feed = tester.state<ScrollableState>(
      find.descendant(
        of: _key('tracker-feed'),
        matching: find.byType(Scrollable),
      ),
    );
    expect(feed.position.minScrollExtent, lessThan(feed.position.pixels));
    expect(feed.position.pixels, feed.position.maxScrollExtent);
  });

  // «добавь кнопку быстрого перехода вниз, примерно как в истории»
  // (2026-11-20).
  // «сейчас я заполнил чат одними и теми же картинками и стало очень
  // медленно» (2026-11-20): 325 screenshots of 2426 by 1734, each decoded
  // whole for a tile of a hundred points.
  testWidgets('a picture is decoded at the size it stands at', (tester) async {
    // High enough for both entries over the comment field's three lines.
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    File('$folder/img-1.png').writeAsBytesSync(_pngOf(2426, 1734));
    File('$folder/img-2.png').writeAsBytesSync(_pngOf(2426, 1734));
    File('$folder/img-3.png').writeAsBytesSync(_pngOf(2426, 1734));
    await pumpTab(
      tester,
      answer: task(
        entries: [
          {
            'at': '2026-11-19 15:52',
            'author': 'owner',
            'text': '![](img-1.png) ![](img-2.png)',
          },
          {
            'at': '2026-11-19 15:53',
            'author': 'owner',
            'text': '![](img-3.png)',
          },
        ],
      ),
    );
    final ratio = tester.view.devicePixelRatio;
    // Tiles: pixels enough to fill the tile, far fewer than the file's.
    for (final name in ['img-1.png', 'img-2.png']) {
      final tile = tester.widget<Image>(_key('tracker-image-0-$name'));
      final resized = (tile.image as SmallerFileImage).smaller!;
      expect(resized.width / ratio, greaterThanOrEqualTo(tile.width! - 0.5));
      expect(resized.height / ratio, greaterThanOrEqualTo(tile.height! - 0.5));
      expect(resized.width, lessThan(2426));
    }
    // One alone: pixels enough for the cells it stands in, 600 points
    // across at most, far fewer than the file's.
    final alone = tester.widget<Image>(_key('tracker-image-1-img-3.png'));
    final resized = (alone.image as SmallerFileImage).smaller!;
    expect(resized.width, lessThan(2426));
    // Its size given before it is decoded: the feed does not grow after
    // it opened (2026-11-20).
    expect(alone.width, lessThanOrEqualTo(600));
    expect(alone.height, isNotNull);
    _wholeCells(Size(alone.width!, alone.height!), consoleCell());
    expect(resized.width / ratio, greaterThanOrEqualTo(alone.width! - 0.5));
    expect(resized.height / ratio, greaterThanOrEqualTo(alone.height! - 0.5));
    expect(
      tester.getSize(_key('tracker-image-1-img-3.png')),
      Size(alone.width!, alone.height!),
    );
  });

  // «всё равно есть лаги» (2026-11-20): the window builds anew on each
  // snapshot of the helper, every few seconds, and the tab built its whole
  // feed again with it, two frames of 75 ms each time.
  testWidgets('the window built anew builds no entry of the feed again', (
    tester,
  ) async {
    final tab = await pumpTab(tester, answer: task(entries: _entries(30)));
    final before = pageOf(tester).frames;

    await showTab(tester, tab.book);

    // The page is made once: the same text is laid out no more.
    expect(identical(pageOf(tester).frames, before), isTrue);
  });

  testWidgets('a feed scrolled up has a button down to the newest entry', (
    tester,
  ) async {
    await pumpTab(tester, answer: task(entries: _entries(30)));
    final feed = tester.state<ScrollableState>(
      find.descendant(
        of: _key('tracker-feed'),
        matching: find.byType(Scrollable),
      ),
    );
    // At the bottom there is nowhere down to go.
    expect(_key('tracker-to-end'), findsNothing);

    await tester.drag(_key('tracker-feed'), const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(feed.position.pixels, lessThan(feed.position.maxScrollExtent));
    expect(_key('tracker-to-end'), findsOneWidget);
    expect(find.text('Jump to bottom'), findsOneWidget);

    await tester.tap(_key('tracker-to-end'));
    await tester.pumpAndSettle();
    expect(feed.position.pixels, feed.position.maxScrollExtent);
    expect(_key('tracker-to-end'), findsNothing);
  });

  // «не показывать кнопку "Перейти вниз" на последних пустых строках»
  // (the owner's task 87).
  // The review of task 87: the feed opened again where it was left, in its
  // blank lines, drew the button by the place it was opened at.
  testWidgets('a feed opened again with only its blank lines under the '
      'bottom has no button down', (tester) async {
    final tab = await pumpTab(tester, answer: task(entries: _entries(30)));
    ScrollPosition feed() => tester
        .state<ScrollableState>(
          find.descendant(
            of: _key('tracker-feed'),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final line = mdGridUnder(tester, _key('tracker-feed')).cellSize.height;
    feed().jumpTo(feed().maxScrollExtent - (TrackerFeed.endLines - 2) * line);
    await tester.pumpAndSettle();
    expect(_key('tracker-to-end'), findsNothing);

    await leaveTab(tester);
    await showTab(tester, tab.book);
    await tester.pumpAndSettle();
    expect(
      feed().pixels,
      lessThan(feed().maxScrollExtent),
      reason: 'it opens where it was left, off the end',
    );
    expect(_key('tracker-to-end'), findsNothing);
  });

  testWidgets('a feed with only its blank lines under the bottom has no '
      'button down', (tester) async {
    await pumpTab(tester, answer: task(entries: _entries(30)));
    final feed = tester.state<ScrollableState>(
      find.descendant(
        of: _key('tracker-feed'),
        matching: find.byType(Scrollable),
      ),
    );
    final line = mdGridUnder(tester, _key('tracker-feed')).cellSize.height;
    final end = feed.position.maxScrollExtent;

    // The blank lines under the actions' line, out of sight.
    feed.position.jumpTo(end - (TrackerFeed.endLines - 1) * line);
    await tester.pumpAndSettle();
    expect(_key('tracker-to-end'), findsNothing);

    // The actions' line out of sight too: the way down.
    feed.position.jumpTo(end - TrackerFeed.endLines * line);
    await tester.pumpAndSettle();
    expect(_key('tracker-to-end'), findsOneWidget);
  });

  // «при открытии страницы всегда есть дёргание» (2026-11-20): the first
  // frame stood at the top and the next jumped to the bottom.
  testWidgets('the first frame of a tab stands at its newest entry', (
    tester,
  ) async {
    helper.reply('tracker_list', _list());
    helper.reply('tracker_task', task(entries: _entries(30)));
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final book = TrackerBook(controller);
    addTearDown(book.dispose);
    await tester.runAsync(() async {
      await controller.start();
      await book.watch(_project);
      await pumpEventQueue();
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: TrackerTaskView(
            project: _project,
            ref: TrackerNumber(13),
            book: book,
            links: _links,
            pasteFolder: pastes,
          ),
        ),
      ),
    );
    // Where the feed stood as each frame was drawn: after layout and paint,
    // before the callbacks that come after a frame, a jump among them.
    ({double pixels, double extent, double least})? drawn;
    var watching = true;
    addTearDown(() => watching = false);
    tester.binding.addPersistentFrameCallback((_) {
      if (!watching || drawn != null) return;
      final feed = find.descendant(
        of: find.byKey(const ValueKey('tracker-feed')),
        matching: find.byType(Scrollable),
      );
      if (feed.evaluate().isEmpty) return;
      final position = tester.state<ScrollableState>(feed).position;
      if (!position.hasContentDimensions) return;
      drawn = (
        pixels: position.pixels,
        extent: position.maxScrollExtent,
        least: position.minScrollExtent,
      );
    });
    for (var frame = 0; frame < 50 && drawn == null; frame++) {
      await tester.pump();
    }
    expect(drawn, isNotNull);
    expect(drawn!.least, lessThan(drawn!.pixels));
    expect(drawn!.pixels, drawn!.extent);
  });

  testWidgets('the wheel over a picture scrolls the feed', (tester) async {
    File('$folder/img-1.png').writeAsBytesSync(_pngOf(400, 300));
    final entries = _entries(30);
    entries[28] = {...entries[28], 'text': 'Look: ![](img-1.png)'};
    await pumpTab(tester, answer: task(entries: entries));
    final feed = tester.state<ScrollableState>(
      find.descendant(
        of: _key('tracker-feed'),
        matching: find.byType(Scrollable),
      ),
    );
    final end = feed.position.pixels;
    final picture = tester.getCenter(_key('tracker-image-28-img-1.png'));
    final mouse = await mouseOf(tester);
    await mouse.moveTo(picture);
    await tester.pump();
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: picture,
        kind: PointerDeviceKind.mouse,
        scrollDelta: const Offset(0, -200),
      ),
    );
    await tester.pumpAndSettle();
    expect(feed.position.pixels, lessThan(end - 100));
  });

  testWidgets('a feed scrolled up stays while the pointer crosses entries', (
    tester,
  ) async {
    // Pictures in every entry, as tiles: a picture's × comes with the
    // pointer.
    File('$folder/img-1.png').writeAsBytesSync(_pngOf(400, 300));
    File('$folder/img-2.png').writeAsBytesSync(_pngOf(400, 300));
    await pumpTab(
      tester,
      answer: task(
        entries: [
          for (final entry in _entries(30))
            {
              ...entry,
              'text': '${entry['text']} ![](img-1.png) ![](img-2.png)',
            },
        ],
      ),
    );
    final feed = tester.state<ScrollableState>(
      find.descendant(
        of: _key('tracker-feed'),
        matching: find.byType(Scrollable),
      ),
    );
    final mouse = await mouseOf(tester);
    // On the picture nearest to the middle of the feed.
    final middle = tester.getCenter(_key('tracker-feed'));
    final pictures = find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey<String>(:final value) =>
          value.startsWith('tracker-image-') &&
              !value.startsWith('tracker-image-remove'),
        _ => false,
      },
    );
    final center = [
      for (final picture in pictures.evaluate())
        tester.getCenter(find.byWidget(picture.widget)),
    ].reduce((a, b) => (a - middle).distance <= (b - middle).distance ? a : b);
    await mouse.moveTo(center);
    await tester.pump();
    final crosses = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith(
            'tracker-image-remove',
          ),
    );
    // One picture is under the pointer: its × is shown.
    expect(
      [
        for (var at = 0; at < crosses.evaluate().length; at++)
          tester.widget<Visibility>(_visibilityOf(crosses.at(at))).visible,
      ].where((shown) => shown),
      hasLength(1),
    );
    // The pointer on a picture builds only its ×, not the feed: a feed
    // built again for each entry crossed made the scroll jerk.
    var built = 0;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget.key == const ValueKey('tracker-feed')) built++;
    };
    // A trackpad's pan: the scroll ends only when the fingers lift.
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(center);
    for (var step = 0; step < 10; step++) {
      await pad.panZoomUpdate(center, pan: Offset(0, 40.0 * (step + 1)));
      await tester.pump();
      // The entries slide under the pointer: another is hovered.
      await mouse.moveTo(center + Offset(0, step.isEven ? 1 : -1));
      await tester.pump();
    }
    expect(feed.position.pixels, lessThan(feed.position.maxScrollExtent - 300));
    debugOnRebuildDirtyWidget = null;
    expect(built, 0);
    await pad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(feed.position.pixels, lessThan(feed.position.maxScrollExtent - 300));
  });

  // «давай ленивую ленту» (2026-11-20): a feed builds the entries near the
  // tab alone, and a quote takes it to an entry it has not built.
  testWidgets('a quote takes the feed to its entry, out of sight or not', (
    tester,
  ) async {
    final entries = _entries(30);
    entries[29] = {
      ...entries[29],
      'text': '> 2026-11-19 15:10 · owner\n> entry 0\n\nanswer',
    };
    await pumpTab(tester, answer: task(entries: entries));
    final feed = tester.getRect(_key('tracker-feed'));
    // At the bottom the first entry is far above.
    expect(
      feedOf(tester).wordsOf(0)?.bottom ?? feed.top - 1,
      lessThan(feed.top),
    );

    await clickAt(tester, lineOf(tester, 29));

    final first = wordsOf(tester, 0);
    expect(first.top, greaterThanOrEqualTo(feed.top));
    expect(first.bottom, lessThanOrEqualTo(feed.bottom));
    expect(_key('tracker-to-end'), findsOneWidget);

    // And down again: the newest entry in sight, the button gone.
    await tester.tap(_key('tracker-to-end'));
    await tester.pumpAndSettle();
    expect(wordsOf(tester, 29).bottom, lessThanOrEqualTo(feed.bottom));
    expect(_key('tracker-to-end'), findsNothing);
  });

  // «у комментариев, на которые есть ответы, делай пометку с кол-вом
  // ответов. по правой кнопке возможность перейти к ним» (the owner's word
  // of 2026-11-20 in TODO.md).
  Map<String, String> replyTo(int index, int to, {String words = 'answer'}) => {
    'at': '2026-11-19 15:${(10 + index).toString().padLeft(2, '0')}',
    'author': 'owner',
    'text':
        '> 2026-11-19 15:${(10 + to).toString().padLeft(2, '0')} · owner\n'
        '> entry $to\n\n$words',
  };

  testWidgets('an entry answered says how many replies it has', (tester) async {
    final entries = _entries(5);
    entries[2] = replyTo(2, 0);
    entries[3] = replyTo(3, 0);
    entries[4] = replyTo(4, 1);
    await pumpTab(tester, answer: task(entries: entries));

    expect(feedText(tester), contains('2 replies'));
    expect(feedText(tester), contains('1 reply'));
    final page = feedOf(tester).page!;
    expect(page.entries[0].repliesMark, isNotNull);
    expect(page.entries[1].repliesMark, isNotNull);
    for (final index in [2, 3, 4]) {
      expect(page.entries[index].repliesMark, isNull);
    }
  });

  testWidgets('the Russian feed counts replies in Russian', (tester) async {
    // Longer than the tab: it opens at the bottom, the button up shown.
    final entries = _entries(30);
    for (final index in [3, 4, 5, 6, 7]) {
      entries[index] = replyTo(index, 0);
    }
    entries[2] = replyTo(2, 1);
    await pumpTab(
      tester,
      locale: const Locale('ru'),
      answer: task(entries: entries),
    );
    expect(_key('tracker-to-top'), findsOneWidget);
    expect(feedText(tester), contains('5 ответов'));
    expect(feedText(tester), contains('1 ответ'));
  });

  testWidgets("the count of replies unfolds them, a reply's line goes to it", (
    tester,
  ) async {
    final entries = _entries(30);
    entries[28] = replyTo(28, 0, words: 'first');
    entries[29] = replyTo(29, 0, words: 'second');
    await pumpTab(tester, answer: task(entries: entries));
    await tester.tap(_key('tracker-to-top'));
    await tester.pumpAndSettle();
    List<int> listed() => [
      for (final line in feedOf(tester).page!.entries[0].replyLines) line.reply,
    ];

    // The count is the last line of the entry, folded.
    await clickAt(tester, lineOf(tester, 0, -1));
    expect(listed(), [28, 29]);
    expect(feedText(tester), contains('↳'));
    // Pressed again, it folds them.
    await clickAt(tester, lineOf(tester, 0, -3));
    expect(listed(), isEmpty);

    await clickAt(tester, lineOf(tester, 0, -1));
    await clickAt(tester, lineOf(tester, 0, -1));
    final feed = tester.getRect(_key('tracker-feed'));
    final reply = wordsOf(tester, 29);
    expect(reply.top, greaterThanOrEqualTo(feed.top));
    expect(reply.bottom, lessThanOrEqualTo(feed.bottom));
  });

  testWidgets('replies unfolded stay with their entry when one above goes', (
    tester,
  ) async {
    final entries = _entries(4);
    entries[2] = replyTo(2, 1, words: 'first');
    entries[3] = replyTo(3, 0, words: 'second');
    await pumpTab(tester, answer: task(entries: entries));
    await clickAt(tester, lineOf(tester, 1, -1));
    expect(feedOf(tester).page!.entries[1].replyLines, hasLength(1));

    // Entry 0 deleted: entry 1 is the first now, its replies still listed,
    // and the one that was second does not unfold in its place.
    helper
      ..reply('tracker_task', task(entries: entries.sublist(1)))
      ..reply('tracker_list', _list(revision: 5));
    await answered(tester, () async => helper.publish(_snapshot(5)));

    final page = feedOf(tester).page!;
    expect(page.entries[0].replyLines, hasLength(1));
    expect(page.entries[1].replyLines, isEmpty);
  });

  group('the service notes folded (task 449)', () {
    Map<String, String> note(String text, {int minute = 50}) => {
      'at': '2026-11-19 15:$minute',
      'author': 'note',
      'text': text,
    };
    // Longer than the tab, a stage and its notes last.
    final long = [
      ..._entries(30),
      note('stage build by app'),
      for (var n = 1; n <= 9; n++) note('file f$n.md by app', minute: 50 + n),
    ];
    const row = -33;

    testWidgets('a press on their row opens them, another folds them', (
      tester,
    ) async {
      await pumpTab(
        tester,
        answer: task(entries: [..._entries(1), note('taken by app')]),
      );
      expect(feedText(tester), contains('▸ 1 service entry'));
      expect(feedText(tester), isNot(contains('took the task')));

      // The whole line, right of its words too.
      final words = wordsOf(tester, -4);
      final line = Offset(words.right - 40, words.center.dy);
      final mouse = await mouseOf(tester);
      await mouse.moveTo(line);
      await tester.pump();
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );
      await clickAt(tester, line);
      expect(feedText(tester), contains('▾ 1 service entry'));
      expect(feedText(tester), contains('· session app took the task'));
      // The note under it is no press: it folds nothing.
      await clickAt(tester, lineOf(tester, 1));
      expect(feedText(tester), contains('▾ 1 service entry'));
      await clickAt(tester, lineOf(tester, -4));
      expect(feedText(tester), isNot(contains('took the task')));
    });

    testWidgets('the row pressed stays under the pointer at the end of the '
        'feed', (tester) async {
      await pumpTab(tester, answer: task(entries: long));
      final at = wordsOf(tester, row).top;
      await clickAt(tester, lineOf(tester, row));
      expect(feedOf(tester).page!.entry(31), isNotNull);
      expect(wordsOf(tester, row).top, moreOrLessEquals(at, epsilon: 1));
    });

    testWidgets('so does a count of replies pressed there', (tester) async {
      final entries = _entries(30);
      for (var index = 24; index < 30; index++) {
        entries[index] = replyTo(index, 23);
      }
      await pumpTab(tester, answer: task(entries: entries));
      final at = wordsOf(tester, 23).top;
      await clickAt(tester, lineOf(tester, 23, -1));
      expect(feedOf(tester).page!.entry(23)!.replyLines, hasLength(6));
      expect(wordsOf(tester, 23).top, moreOrLessEquals(at, epsilon: 1));
    });

    testWidgets('what comes after a press is followed to the end again', (
      tester,
    ) async {
      final tab = await pumpTab(
        tester,
        answer: task(entries: [..._entries(30), note('taken by app')]),
      );
      await clickAt(tester, lineOf(tester, row));
      await clickAt(tester, lineOf(tester, row));
      feedOf(tester).toEnd();
      await tester.pumpAndSettle();
      final feed = tester.getRect(_key('tracker-feed'));
      helper
        ..reply(
          'tracker_task',
          task(
            entries: [
              ..._entries(30),
              note('taken by app'),
              for (var n = 0; n < 5; n++)
                {'at': '2026-11-19 15:59', 'author': 'owner', 'text': 'new $n'},
            ],
          ),
        )
        ..reply('tracker_list', _list(revision: 5));
      await answered(tester, () async => helper.publish(_snapshot(5)));
      expect(tab.book.opened(_tabOf13), isEmpty);
      expect(wordsOf(tester, 35).bottom, lessThanOrEqualTo(feed.bottom));
    });

    // The review of 2026-12-23: a tenth note made the row a character longer,
    // and ⌘C took the words beside the ones chosen.
    testWidgets('what is selected stays so as the row above it grows', (
      tester,
    ) async {
      List<Map<String, String>> feed(int notes) => [
        note('stage build by app', minute: 10),
        {
          'at': '2026-11-19 15:30',
          'author': 'session app',
          'text': 'ABCDE is done',
        },
        for (var n = 1; n <= notes; n++) note('file f$n.md by app'),
      ];
      await pumpTab(tester, answer: task(entries: feed(9)));
      expect(feedText(tester), contains('9 service entries'));
      final words = wordsOf(tester, 1);
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize.width;
      final from = Offset(words.left + 1, words.top + 5);
      final mouse = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(from + Offset(cell * 3, 0));
      await mouse.moveTo(from + Offset(cell * 5, 0));
      await tester.pump();

      Future<void> grown(int notes, int revision) async {
        helper
          ..reply('tracker_task', task(entries: feed(notes)))
          ..reply('tracker_list', _list(revision: revision));
        await answered(tester, () async => helper.publish(_snapshot(revision)));
      }

      // While the button is still down, and once it is let go.
      await grown(10, 5);
      expect(feedText(tester), contains('10 service entries'));
      await mouse.moveTo(from + Offset(cell * 4, 0));
      await mouse.moveTo(from + Offset(cell * 5, 0));
      await mouse.up();
      await tester.pumpAndSettle();
      await grown(100, 6);

      final texts = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          texts.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC, platform: 'macos');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.pumpAndSettle();
      expect(texts, ['ABCDE']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a press on the feed's scrollbar opens no row under it", (
      tester,
    ) async {
      final tab = await pumpTab(tester, answer: task(entries: long));
      final feed = tester.getRect(_key('tracker-feed'));
      final line = wordsOf(tester, row);
      final bar = Offset(feed.right - 4, line.center.dy);
      final mouse = await mouseOf(tester);
      // The bar comes in under the pointer, and is there as it moves on.
      await mouse.moveTo(bar - const Offset(0, 2));
      await tester.pumpAndSettle();
      await mouse.moveTo(bar);
      await tester.pumpAndSettle();
      final grid = tester.state<MdGridViewState>(find.byType(MdGridView));
      expect(grid.onScrollbar(bar), isTrue);
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        isNot(SystemMouseCursors.click),
      );
      await clickAt(tester, bar);
      expect(tab.book.opened(_tabOf13), isEmpty);
      // Beside the bar the line opens as ever.
      await clickAt(tester, lineOf(tester, row));
      expect(tab.book.opened(_tabOf13), hasLength(1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('what was open is open as the tab comes back', (tester) async {
      final tab = await pumpTab(tester, answer: task(entries: long));
      await clickAt(tester, lineOf(tester, row));
      expect(tab.book.opened(_tabOf13), hasLength(1));
      final at = wordsOf(tester, row).top;
      await leaveTab(tester);
      await showTab(tester, tab.book);
      expect(feedOf(tester).page!.entry(31), isNotNull);
      // A tab comes back on a whole line.
      final line = pitchOf(tester);
      expect(wordsOf(tester, row).top, moreOrLessEquals(at, epsilon: line));
    });
  });

  testWidgets('the feed scrolls up no further than its first entry', (
    tester,
  ) async {
    // «сейчас наверху прокручивается куда-то в пустоту» (the owner's word
    // of 2026-11-20): laid out from an entry near the top, the feed let
    // its first entry go down the tab, empty above it.
    final entries = _entries(30);
    entries[29] = {
      ...entries[29],
      'text': '> 2026-11-19 15:10 · owner\n> entry 1\n\nanswer',
    };
    await pumpTab(tester, answer: task(entries: entries));
    await clickAt(tester, lineOf(tester, 29));

    await tester.drag(_key('tracker-feed'), const Offset(0, 3000));
    await tester.pumpAndSettle();
    final feed = tester.getRect(_key('tracker-feed'));
    expect(
      wordsOf(tester, trackerRequestEntry).top,
      lessThanOrEqualTo(feed.top + 40),
    );
  });

  testWidgets('a feed scrolled down shows a button to its top', (tester) async {
    await pumpTab(tester, answer: task(entries: _entries(30)));
    // At the bottom of a long feed: up is far.
    expect(_key('tracker-to-top'), findsOneWidget);

    await tester.tap(_key('tracker-to-top'));
    await tester.pumpAndSettle();
    final feed = tester.getRect(_key('tracker-feed'));
    final first = wordsOf(tester, trackerRequestEntry);
    expect(first.top, inInclusiveRange(feed.top, feed.top + 40));
    expect(_key('tracker-to-top'), findsNothing);
    expect(_key('tracker-to-end'), findsOneWidget);
  });

  // A fling up that reached entries not yet built: the feed learnt its
  // height in the middle of the fling, and the scroll's end it told during
  // that layout set the button's notifier there. Flutter refuses a build
  // asked during a frame, and the tab came apart with a striped band at its
  // bottom (the owner's word of 2026-11-21: «там ошибка флаттера. сейчас
  // внизу экрана желтая полосатая полоса»).
  // The feed was moved while the window laid it out: a tab opened came to
  // its place in the middle of its first layout, and the end of that scroll
  // set the buttons' notifiers there. Flutter refuses a build asked during
  // a frame's layout, and the tab came apart with a striped band at its
  // bottom (the owner's word of 2026-11-21: «там ошибка флаттера. сейчас
  // внизу экрана желтая полосатая полоса»).
  testWidgets('a feed moved during a layout breaks nothing', (tester) async {
    await pumpTab(tester, answer: task(entries: _entries(30)));
    expect(_key('tracker-to-top'), findsOneWidget);
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: _key('tracker-feed'),
            matching: find.byType(Scrollable),
          ),
        )
        .position;

    duringLayout = () => position.jumpTo(position.minScrollExtent);
    await tester.binding.setSurfaceSize(const Size(800, 590));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // The button says where the feed stands, told after the frame.
    expect(
      _key('tracker-to-top'),
      position.pixels > position.minScrollExtent + 4
          ? findsOneWidget
          : findsNothing,
    );
  });

  testWidgets('a short feed shows no button to its top', (tester) async {
    await pumpTab(tester, answer: task(entries: _entries(1)));
    expect(_key('tracker-to-top'), findsNothing);
  });

  testWidgets('the feed draws a scrollbar', (tester) async {
    // «в задачу (только в задачу) добавь полосу прокрутки» (the owner,
    // 2026-11-29). It had none from 2026-11-20, «убери полосу прокрутки»,
    // when a lazy feed knew its height only roughly and the bar jumped.
    await pumpTab(tester, answer: task(entries: _entries(30)));
    expect(
      find.descendant(
        of: _key('tracker-feed'),
        matching: find.byType(Scrollbar),
      ),
      findsOneWidget,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('the tab comes back on the entry it was read at', (tester) async {
    final tab = await pumpTab(tester, answer: task(entries: _entries(30)));
    // Short of the top: the request and the files stand over the entries.
    await tester.drag(_key('tracker-feed'), const Offset(0, 450));
    await tester.pumpAndSettle();
    // On a whole line, as a wheel leaves it.
    final scroll = tester
        .state<ScrollableState>(
          find.descendant(
            of: _key('tracker-feed'),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final pitch = pitchOf(tester);
    scroll.jumpTo((scroll.pixels / pitch).roundToDouble() * pitch);
    await tester.pumpAndSettle();
    final feed = tester.getRect(_key('tracker-feed'));
    // The first entry that stands wholly in the feed now.
    final read = [for (var index = 0; index < 30; index++) index]
        .firstWhere((index) => wordsOf(tester, index).top >= feed.top + 20);
    final at = wordsOf(tester, read).top;
    expect(at, inInclusiveRange(feed.top, feed.bottom - 20));

    // Meanwhile two comments come, under all the others.
    await leaveTab(tester);
    helper.reply('tracker_task', task(entries: _entries(32)));
    await showTab(tester, tab.book);

    expect(wordsOf(tester, read).top, moreOrLessEquals(at, epsilon: 1));
    // The new ones stand under the tab, out of sight.
    expect(wordsOf(tester, 31).top, greaterThan(feed.bottom));
  });

  // A picture stands in lines that draw no text: the place was kept by the
  // words under it, and the tab came back with the picture above its top.
  // A long request read halfway, and a first file come meanwhile: the
  // request's place is its own, not counted from the entries, which the
  // files' frame moves (codex review of task 115, finding 5).
  testWidgets('the tab comes back inside the request a file came under', (
    tester,
  ) async {
    final body = [for (var line = 0; line < 80; line++) 'line $line']
        .join('\n\n');
    final tab = await pumpTab(
      tester,
      answer: task()
        ..['body'] = body
        ..['files'] = <String>[],
    );
    expect(feedOf(tester).page!.files, isNull);
    final scroll = tester
        .state<ScrollableState>(
          find.descendant(
            of: _key('tracker-feed'),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final pitch = pitchOf(tester);
    // Some way into the request, on a whole line.
    scroll.jumpTo(
      ((wordsOf(tester, trackerRequestEntry).height / 3) / pitch)
              .roundToDouble() *
          pitch,
    );
    await tester.pumpAndSettle();
    final at = wordsOf(tester, trackerRequestEntry).top;
    expect(at, lessThan(tester.getRect(_key('tracker-feed')).top - 100));

    await leaveTab(tester);
    helper.reply(
      'tracker_task',
      task()
        ..['body'] = body
        ..['files'] = ['plan.md'],
    );
    await showTab(tester, tab.book);

    expect(feedOf(tester).page!.files, isNotNull);
    expect(
      wordsOf(tester, trackerRequestEntry).top,
      moreOrLessEquals(at, epsilon: 1),
    );
  });

  testWidgets('the tab comes back with the picture it was read at', (
    tester,
  ) async {
    File('$folder/img-1.png').writeAsBytesSync(_pngOf(400, 300));
    final entries = _entries(30);
    entries[20] = {...entries[20], 'text': 'Look: ![](img-1.png)'};
    final tab = await pumpTab(tester, answer: task(entries: entries));
    final picture = _key('tracker-image-20-img-1.png');
    final feed = tester.state<ScrollableState>(
      find.descendant(
        of: _key('tracker-feed'),
        matching: find.byType(Scrollable),
      ),
    );
    // The middle of the picture at the feed's top, on a whole line.
    final line = mdGridUnder(tester, _key('tracker-feed')).cellSize.height;
    final top = tester.getRect(_key('tracker-feed')).top;
    final rect = tester.getRect(picture);
    final down = rect.top - top + rect.height / 2;
    feed.position.jumpTo(
      ((feed.position.pixels + down) / line).floorToDouble() * line,
    );
    await tester.pump();
    final at = tester.getRect(picture).top;
    expect(at, lessThan(top));

    await leaveTab(tester);
    await showTab(tester, tab.book);

    expect(tester.getRect(picture).top, moreOrLessEquals(at, epsilon: 1));
  });

  // «Сохранять… при переключении вкладок и перезагрузке» (the owner's
  // task 209): a closed tab's comment waits on the disk, its picture with
  // it, for the tab opened again, in a window started anew too.
  testWidgets('closing the tab keeps its comment and its picture on the '
      'disk', (tester) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    const key = 'job:x';
    final path = trackerTabPath(_project, TrackerNumber(13));
    window.openFileTab(key, path);
    final drafts = TrackerDrafts('${scratch.path}/tracker-drafts');
    final tab = await pumpTab(tester, drafts: drafts);
    final follower = TrackerTabsFollower(book: tab.book, window: window);
    addTearDown(follower.dispose);
    final pasted = await pastePicture(tester);
    await tester.enterText(_key('tracker-comment'), 'half a thought');
    await leaveTab(tester);

    // Another tab opened keeps it.
    window.openFileTab(key, '$_project/TODO.md');
    expect(File(pasted).existsSync(), isTrue);

    window.closeFileTab(key, path);

    expect(File(pasted).existsSync(), isTrue);
    expect(tab.book.draft(path)?.text, 'half a thought');
    expect(changes(), isEmpty);

    // A window started anew reads it from the disk.
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    final again = TrackerBook(controller, drafts: drafts);
    addTearDown(again.dispose);
    expect(again.draft(path)?.text, 'half a thought');
    expect(again.draft(path)?.pictures, [pasted]);

    await showTab(tester, tab.book);
    expect(fieldText(tester, 'tracker-comment'), 'half a thought');
  });

  testWidgets("a file tab follows its folder's rename", (tester) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    const key = 'job:x';
    window
      ..openFileTab(key, '$_project/.saqlume/tracker/14-old/plan.md')
      ..openFileTab(key, '$_project/.saqlume/tracker/14-older/plan.md')
      ..openFileTab(key, '$_project/.saqlume/tracker/14-old/img-1.png');
    final tab = await pumpTab(tester);
    final follower = TrackerTabsFollower(book: tab.book, window: window);
    addTearDown(follower.dispose);

    helper.reply(
      'tracker_list',
      _list(revision: 6, aliases: {'14-old': '14-new'}),
    );
    await tester.runAsync(() async {
      helper.publish(_snapshot(6));
      await pumpEventQueue();
    });

    final tabs = window.layout.fileTabs[key]!;
    expect(tabs.files, [
      '$_project/.saqlume/tracker/14-new/plan.md',
      '$_project/.saqlume/tracker/14-older/plan.md',
      '$_project/.saqlume/tracker/14-new/img-1.png',
    ]);
    expect(tabs.shown, '$_project/.saqlume/tracker/14-new/img-1.png');
  });

  // Task 647: a second remark on the picture goes on it, not on another.
  testWidgets("a draft's remarks follow their picture's folder", (
    tester,
  ) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    final tab = await pumpTab(tester);
    final moved = <String?>[];
    final follower = TrackerTabsFollower(
      book: tab.book,
      window: window,
      onFilesMoved: (to) => moved.addAll([
        to('$_project/.saqlume/tracker/14-old/a.png'),
        to('$_project/.saqlume/tracker/14-older/a.png'),
      ]),
    );
    addTearDown(follower.dispose);
    final other = trackerTabPath(_project, TrackerNumber(14));
    MarkedPicture on(String folder) => MarkedPicture(
      source: '$_project/.saqlume/tracker/$folder/a.png',
      clean: '/clean/$folder.png',
      width: 10,
      height: 10,
      marks: const [
        PlaceMark(number: 1, label: 'Frame 1', rect: Rect.fromLTWH(1, 1, 2, 2)),
      ],
    );
    tab.book.putDraft(
      other,
      TrackerDraft(text: 'Frame 1', marked: [on('14-old'), on('14-older')]),
    );

    // And the remark being written in its tab.
    window.openFileTab('job:x', '$_project/.saqlume/tracker/14-old/a.png');
    final mode = window.markModes.of(
      'job:x',
      '$_project/.saqlume/tracker/14-old/a.png',
    );

    helper.reply(
      'tracker_list',
      _list(revision: 6, aliases: {'14-old': '14-new'}),
    );
    await tester.runAsync(() async {
      helper.publish(_snapshot(6));
      await pumpEventQueue();
    });

    expect(
      [for (final one in tab.book.draft(other)!.marked) one.source],
      [
        '$_project/.saqlume/tracker/14-new/a.png',
        '$_project/.saqlume/tracker/14-older/a.png',
      ],
    );
    expect(moved, ['$_project/.saqlume/tracker/14-new/a.png', null]);
    final now = window.layout.fileTabs['job:x']!.files.single;
    expect(now, '$_project/.saqlume/tracker/14-new/a.png');
    expect(window.markModes.of('job:x', now), same(mode));
  });

  testWidgets("a deleted item's tabs close, a let-out task's files follow it", (
    tester,
  ) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    const key = 'job:x';
    final tab = await pumpTab(tester);
    final follower = TrackerTabsFollower(book: tab.book, window: window);
    addTearDown(follower.dispose);
    Map<String, Object?> task(int number, String folder) => {
      ..._item(),
      'number': number,
      'folder': folder,
      'title': 'Task $number',
    };
    Future<void> listed(int revision, List<Map<String, Object?>> items) async {
      helper.reply('tracker_list', _list(revision: revision, items: items));
      await tester.runAsync(() async {
        helper.publish(_snapshot(revision));
        await pumpEventQueue();
      });
    }

    final epic = {
      ...task(1, '1-epic'),
      'is_epic': true,
      'status': null,
      'title': 'Epic 1',
    };

    await listed(6, [
      _item(),
      epic,
      task(14, '1-epic/14-out'),
      task(15, '1-epic/15-gone'),
    ]);
    window
      ..openFileTab(key, '$_project/TODO.md')
      ..openFileTab(key, trackerTabPath(_project, TrackerNumber(13)))
      ..openFileTab(key, '$_project/.saqlume/tracker/13-feed/plan.md')
      ..openFileTab(key, '$_project/.saqlume/tracker/1-epic/plan.md')
      ..openFileTab(key, '$_project/.saqlume/tracker/1-epic/14-out/plan.md')
      ..openFileTab(key, '$_project/.saqlume/tracker/1-epic/15-gone/plan.md');

    // 13 deleted, and 15 out of an epic that stays.
    await listed(7, [epic, task(14, '1-epic/14-out')]);
    expect(window.layout.fileTabs[key]!.files, [
      '$_project/TODO.md',
      '$_project/.saqlume/tracker/1-epic/plan.md',
      '$_project/.saqlume/tracker/1-epic/14-out/plan.md',
    ]);

    // The epic deleted alone: 14 out of it, with no link left where it was.
    await listed(8, [task(14, '14-out')]);
    expect(window.layout.fileTabs[key]!.files, [
      '$_project/TODO.md',
      '$_project/.saqlume/tracker/14-out/plan.md',
    ]);
  });

  testWidgets("a tracker tab is named by its task's title", (tester) async {
    final tab = await pumpTab(tester);
    final path = trackerTabPath(_project, TrackerNumber(13));
    final en = lookupAppLocalizations(const Locale('en'));
    expect(trackerTabLabel(en, tab.book, path), '#13 The feed with pictures');
    expect(trackerTabLabel(en, null, path), '#13');
    expect(trackerTabFiles(tab.book, path), (
      folder: '$_project/.saqlume/tracker/13-feed',
      file: '$_project/.saqlume/tracker/13-feed/task.md',
    ));
  });

  test('a tracker tab is told by its path', () {
    expect(trackerTabPath(_project, TrackerNumber(13)), 'tracker:$_project#13');
    expect(trackerTabOf('tracker:$_project#13'), (
      project: _project,
      ref: const TrackerNumber(13),
    ));
    // A routine's tab by its key (task 426); a project path holding `@` or
    // `#` is read whole.
    expect(
      trackerTabPath(_project, const TrackerRoutineKey('mail')),
      'tracker:$_project@mail',
    );
    expect(trackerTabOf('tracker:$_project@mail'), (
      project: _project,
      ref: const TrackerRoutineKey('mail'),
    ));
    expect(trackerTabOf('tracker:/a@b/c#d@mail'), (
      project: '/a@b/c#d',
      ref: const TrackerRoutineKey('mail'),
    ));
    expect(trackerTabOf('tracker:$_project@Mail'), isNull);
    expect(trackerTabOf('$_project/TODO.md'), isNull);
    expect(trackerTabOf('tracker:$_project#x'), isNull);
  });

  test('new tabs parse and label', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final ru = lookupAppLocalizations(const Locale('ru'));

    final task = trackerNewTabPath(_project, 'd1');
    final inEpic = trackerNewTabPath(_project, 'd2', epic: 8);
    final epic = trackerNewTabPath(_project, 'd3', isEpic: true);
    expect(task, 'tracker-new:$_project#d1');
    expect(inEpic, 'tracker-new:$_project#d2@8');
    expect(epic, 'tracker-new:$_project#d3@epic');
    // The + of the Periodic block opens a periodic task's (task 323).
    final routine = trackerNewTabPath(
      _project,
      'd7',
      routine: RoutineKind.periodic,
    );
    expect(routine, 'tracker-new:$_project#d7@routine');
    expect(trackerNewTabOf(routine), (
      project: _project,
      id: 'd7',
      epic: null,
      isEpic: false,
      routine: RoutineKind.periodic,
    ));
    // The + of the other two blocks opens a routine's of their kind (task 522).
    for (final kind in [RoutineKind.manual, RoutineKind.once]) {
      final path = trackerNewTabPath(_project, 'd9', routine: kind);
      expect(path, 'tracker-new:$_project#d9@routine-${kind.name}');
      expect(trackerNewTabOf(path)?.routine, kind);
    }
    // A build before task 393 wrote a routine's tab as a periodic task's:
    // the tab it left open is still the routine's.
    expect(trackerNewTabOf('tracker-new:$_project#d8@periodic'), (
      project: _project,
      id: 'd8',
      epic: null,
      isEpic: false,
      routine: RoutineKind.periodic,
    ));
    expect(trackerNewTabOf(task), (
      project: _project,
      id: 'd1',
      epic: null,
      isEpic: false,
      routine: null,
    ));
    expect(trackerNewTabOf(inEpic), (
      project: _project,
      id: 'd2',
      epic: 8,
      isEpic: false,
      routine: null,
    ));
    expect(trackerNewTabOf(epic), (
      project: _project,
      id: 'd3',
      epic: null,
      isEpic: true,
      routine: null,
    ));
    // A project with a # of its own is cut at the last.
    expect(trackerNewTabOf(trackerNewTabPath('/a#b', 'd4'))?.project, '/a#b');
    // An @ in the project is the project's.
    expect(trackerNewTabOf(trackerNewTabPath('/me@host/app', 'd5', epic: 8)), (
      project: '/me@host/app',
      id: 'd5',
      epic: 8,
      isEpic: false,
      routine: null,
    ));
    expect(trackerNewTabOf(trackerNewTabPath('/a@b#c', 'd6')), (
      project: '/a@b#c',
      id: 'd6',
      epic: null,
      isEpic: false,
      routine: null,
    ));
    for (final broken in [
      'tracker-new:$_project#',
      'tracker-new:#d1',
      'tracker-new:$_project',
      'tracker-new:$_project#d1@',
      'tracker-new:$_project#d1@x',
      'tracker-new:$_project#d1@-8',
      'tracker-new:$_project#d1@periodics',
      'tracker-new:$_project#d1@routines',
      'tracker-new:$_project#d1@routine-daily',
      'tracker:$_project#13',
      'tracker-archive:$_project',
    ]) {
      expect(trackerNewTabOf(broken), isNull, reason: broken);
    }
    expect(trackerTabOf(task), isNull);

    for (final tab in [
      task,
      inEpic,
      epic,
      routine,
      trackerTabPath(_project, TrackerNumber(1)),
    ]) {
      expect(isTrackerTab(tab), isTrue, reason: tab);
    }
    expect(isTrackerTab('$_project/TODO.md'), isFalse);
    // The archive's and deferred tasks' tabs are gone (task 82).
    expect(isTrackerTab('tracker-archive:$_project'), isFalse);
    expect(isTrackerTab('tracker-deferred:$_project'), isFalse);

    expect(trackerTabLabel(en, null, task), 'New task');
    expect(trackerTabLabel(en, null, inEpic), 'New task in #8');
    expect(trackerTabLabel(en, null, epic), 'New epic');
    expect(trackerTabLabel(ru, null, task), 'Новая задача');
    expect(trackerTabLabel(ru, null, inEpic), 'Новая задача в #8');
    expect(trackerTabLabel(ru, null, epic), 'Новый эпик');
    expect(trackerTabLabel(en, null, routine), 'New routine');
    expect(trackerTabLabel(ru, null, routine), 'Новый сценарий');
  });

  testWidgets("a tab of an archived task stays open, its folder's files "
      'close', (tester) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    const key = 'job:x';
    final path = trackerTabPath(_project, TrackerNumber(13));
    archiveOf({
      'v1': const [],
      'v2': [_archivedRow(13, 'The feed with pictures', '13-feed')],
    });
    final tab = await pumpTab(tester, list: _list(archive: 'v1'));
    final follower = TrackerTabsFollower(book: tab.book, window: window);
    addTearDown(follower.dispose);
    window
      ..openFileTab(key, path)
      ..openFileTab(key, '$_project/.saqlume/tracker/13-feed/plan.md');

    await listAgain(tester, 2, items: const [], archive: 'v2');

    expect(tab.book.archive(_project)?.complete, isTrue);
    expect(window.layout.fileTabs[key]!.files, [path]);
  });

  // The reviewer's point 5 of the archive's plan: the list is without the
  // number already, and the index of its version is not read yet.
  testWidgets('a tab waits for the archive before closing', (tester) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    const key = 'job:x';
    final path = trackerTabPath(_project, TrackerNumber(13));
    // The index read first has no 13 either: it is of another version.
    archiveOf({'v1': const [], 'v2': const []});
    final tab = await pumpTab(tester, list: _list(archive: 'v1'));
    final follower = TrackerTabsFollower(book: tab.book, window: window);
    addTearDown(follower.dispose);
    window.openFileTab(key, path);
    List<String> files() => window.layout.fileTabs[key]?.files ?? const [];

    helper.hold('tracker_archive');
    await listAgain(tester, 2, items: const [], archive: 'v2');
    expect(tab.book.archive(_project)?.version, 'v1');
    expect(files(), [path]);

    // The index refused: what is not read is not known.
    helper
      ..refuse(
        'tracker_archive',
        code: 'tracker_archive_broken',
        message: 'The archive index cannot be read.',
      )
      ..letGo('tracker_archive');
    await tester.runAsync(pumpEventQueue);
    expect(tab.book.archiveProblem(_project), isNotNull);
    expect(files(), [path]);

    // Read whole at the list's version, and 13 is in neither.
    helper.stopRefusing('tracker_archive');
    await listAgain(tester, 3, items: const [], archive: 'v2');
    expect(tab.book.archive(_project)?.complete, isTrue);
    expect(files(), isEmpty);
  });

  // The design's «Набранный и не отправленный текст остаётся»: an archive
  // no longer read may hold the number, and the tab its comment.
  testWidgets('a tab stays when the archive is no longer read', (tester) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    const key = 'job:x';
    final path = trackerTabPath(_project, TrackerNumber(13));
    archiveOf({'v1': const []});
    final tab = await pumpTab(tester, list: _list(archive: 'v1'));
    final follower = TrackerTabsFollower(book: tab.book, window: window);
    addTearDown(follower.dispose);
    window.openFileTab(key, path);

    await listAgain(tester, 2, items: const []);

    expect(tab.book.list(_project)!.archiveVersion, isNull);
    expect(window.layout.fileTabs[key]!.files, [path]);
  });

  testWidgets('with no archive ever, a tab closes as its number goes', (
    tester,
  ) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    const key = 'job:x';
    final path = trackerTabPath(_project, TrackerNumber(13));
    final tab = await pumpTab(tester);
    final follower = TrackerTabsFollower(book: tab.book, window: window);
    addTearDown(follower.dispose);
    window
      ..openFileTab(key, path)
      ..openFileTab(key, '$_project/TODO.md');

    await listAgain(tester, 2, items: const []);

    expect(window.layout.fileTabs[key]!.files, ['$_project/TODO.md']);
  });

  testWidgets("a forgotten number's tab closes", (tester) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    const key = 'job:x';
    final path = trackerTabPath(_project, TrackerNumber(13));
    archiveOf({
      'v1': const [],
      'v2': [_archivedRow(13, 'The feed with pictures', '13-feed')],
      'v3': const [],
    });
    final tab = await pumpTab(tester, list: _list(archive: 'v1'));
    final follower = TrackerTabsFollower(book: tab.book, window: window);
    addTearDown(follower.dispose);
    window
      ..openFileTab(key, path)
      ..openFileTab(key, '$_project/TODO.md');
    await listAgain(tester, 2, items: const [], archive: 'v2');
    expect(window.layout.fileTabs[key]!.files, [path, '$_project/TODO.md']);

    // Forgotten: out of the index, which the list names anew.
    await listAgain(tester, 3, items: const [], archive: 'v3');

    expect(window.layout.fileTabs[key]!.files, ['$_project/TODO.md']);
  });

  testWidgets('the label of an archived tab keeps its title', (tester) async {
    final en = lookupAppLocalizations(const Locale('en'));
    final path = trackerTabPath(_project, TrackerNumber(13));
    archiveOf({
      'v1': const [],
      'v2': [_archivedRow(13, 'The feed with pictures', '13-feed')],
    });
    final tab = await pumpTab(tester, list: _list(archive: 'v1'));
    expect(trackerTabLabel(en, tab.book, path), '#13 The feed with pictures');

    await listAgain(tester, 2, items: const [], archive: 'v2');

    expect(tab.book.list(_project)!.items, isEmpty);
    expect(trackerTabLabel(en, tab.book, path), '#13 The feed with pictures');
    expect(trackerTabLabel(en, null, path), '#13');
  });

  // «Ссылка #12 на задачу из архива — ссылка, как на живую; пришёл
  // указатель позже беседы — ссылки дорисовываются» (the archive's design).
  testWidgets('a link to an archived number is a link', (tester) async {
    archiveOf({
      'v1': [_archivedRow(12, 'Heading', '12-head')],
    });
    helper.hold('tracker_archive');
    final opened = <int>[];
    await pumpTab(
      tester,
      list: _list(archive: 'v1'),
      answer: task(
        entries: [
          {'at': '2026-11-19 16:10', 'author': 'session x', 'text': 'see #12'},
        ],
      ),
      onOpenTask: opened.add,
    );
    expect(feedLink(tester, 12), isNull);
    final words = wordsOf(tester, 0);
    final at = Offset(
      words.left + 5.5 * consoleCell().width,
      words.top + pitchOf(tester) / 2,
    );
    Future<void> commandClick() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 500));
    }

    await commandClick();
    expect(opened, isEmpty);

    helper.letGo('tracker_archive');
    await tester.runAsync(pumpEventQueue);
    await tester.pumpAndSettle();

    // The same grid draws the number a link: a ⌘-click opens its tab
    // (codex's review of task 159, finding 3).
    expect(feedLink(tester, 12), 'saqlume-task:12');
    await commandClick();
    expect(opened, [12]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // «Задача из архива» of the archive's design: the same tab, read only,
  // under a banner that brings it back or deletes it from the archive.
  group('an archived item', () {
    /// The archive's row of 13, [status] and closed on 30.11.2026, an
    /// epic's when [isEpic].
    Map<String, Object?> row13({String status = 'done', bool isEpic = false}) =>
        {
          ..._archivedRow(13, 'The feed with pictures', '13-feed'),
          'kind': isEpic ? 'epic' : 'task',
          'status': status,
        };

    /// Task 14 and 15 of archived epic 13.
    final tasksOf13 = [
      {
        ..._archivedRow(14, 'First of the epic', '13-feed/14-first'),
        'epic': 13,
      },
      {
        ..._archivedRow(15, 'Second of the epic', '13-feed/15-second'),
        'epic': 13,
        'status': 'dropped',
      },
    ];

    /// What the helper answers of archived 13: its snapshot, or its row
    /// alone when [lost].
    Map<String, Object?> archivedAnswer({
      String status = 'done',
      bool isEpic = false,
      bool lost = false,
      List<Map<String, Object?>> tasks = const [],
      String? type,
      Map<String, Object?> rowKeys = const {},
      Map<String, Object?> itemKeys = const {},
      Map<String, Object?> answerKeys = const {},
    }) {
      final row = {...row13(status: status, isEpic: isEpic), ...rowKeys};
      if (lost) return {'archived': true, 'row': row, 'lost': true};
      return {
        ...task(isEpic: isEpic),
        'item': {
          ..._item(isEpic: isEpic, type: type),
          'status': isEpic ? null : status,
          'closed': '2026-11-30T14:02:11+05:00',
          ...itemKeys,
        },
        'archived': true,
        'row': row,
        'tasks': tasks,
        ...answerKeys,
      };
    }

    /// The tab of 13, which the list has not and the index at v1 has.
    Future<({List<String> opened, TrackerBook book})> pumpArchived(
      WidgetTester tester, {
      Locale locale = const Locale('en'),
      String status = 'done',
      bool isEpic = false,
      bool lost = false,
      List<Map<String, Object?>> tasks = const [],
      ValueChanged<int>? onOpenTask,
      bool epicTalk = true,
      String? type,
      Map<String, Object?> rowKeys = const {},
      Map<String, Object?> itemKeys = const {},
      Map<String, Object?>? workflow,
      List<Map<String, Object?>> items = const [],
      Map<CompactBlockKind, DrawerColour>? blocks,
      Map<String, Object?> answerKeys = const {},
    }) async {
      archiveOf({
        'v1': [
          {...row13(status: status, isEpic: isEpic), ...rowKeys},
          ...tasks,
        ],
      });
      helper.reply(
        'tracker_archived_task',
        archivedAnswer(
          status: status,
          isEpic: isEpic,
          lost: lost,
          tasks: tasks,
          type: type,
          rowKeys: rowKeys,
          itemKeys: itemKeys,
          answerKeys: answerKeys,
        ),
      );
      final tab = await pumpTab(
        tester,
        locale: locale,
        list: _list(items: items, archive: 'v1', workflow: workflow),
        onOpenTask: onOpenTask,
        epicTalk: epicTalk,
        blocks: blocks,
      );
      // A change answered with the list as it was: 13 stays archived.
      helper.reply(
        'tracker_change',
        _list(revision: 2, items: items, archive: 'v1'),
      );
      return tab;
    }

    int archivedReads() => helper.requests
        .where((request) => request.type == 'tracker_archived_task')
        .length;

    /// The words the window puts on the clipboard, from now on.
    List<String> copied(WidgetTester tester) {
      final messenger = tester.binding.defaultBinaryMessenger;
      final texts = <String>[];
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          texts.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      return texts;
    }

    // «закрытая задача цвета архива, полоса эпика остаётся его цвета» (the
    // owner's task 360, 2026-12-15).
    for (final archived in [true, false]) {
      testWidgets('a closed task ${archived ? 'archived' : 'in the list'} '
          "wears the Archive's colour under its epic at work, whose band "
          'keeps its own', (tester) async {
        final epic = {
          ..._item(isEpic: true),
          'number': 7,
          'folder': '7-billing',
          'title': 'Billing',
          'status': null,
          'session': 'lead',
        };
        const blocks = {
          CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.yellow),
          CompactBlockKind.trackerArchive: DrawerColour.hue(SectionHue.pink),
        };
        if (archived) {
          await pumpArchived(
            tester,
            rowKeys: {'epic': 7},
            itemKeys: {'epic': 7},
            items: [epic],
            blocks: blocks,
          );
        } else {
          final row = {..._item(status: 'done'), 'epic': 7};
          await pumpTab(
            tester,
            list: _list(items: [epic, row]),
            answer: {...task(), 'item': row},
            blocks: blocks,
          );
        }
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        const pink = SectionPaint(hue: SectionHue.pink, step: 0, byOwner: true);
        const yellow = SectionPaint(
          hue: SectionHue.yellow,
          step: 0,
          byOwner: true,
        );
        final theme = Theme.of(tester.element(_key('tracker-heading')));
        expect(
          tester.widget<Text>(find.text('#13').first).style!.color,
          pink.words(theme.brightness),
        );
        expect(
          (tester.widget<Container>(_key('tracker-heading-plate')).decoration!
                  as BoxDecoration)
              .color,
          heldPlateGround(theme, pink.colour(theme.brightness), 1),
        );
        expect(
          tester
              .widget<ColoredBox>(
                find.descendant(
                  of: _key('tracker-heading-rule'),
                  matching: find.byType(ColoredBox),
                ),
              )
              .color,
          pink.colour(theme.brightness),
        );
        expect(
          tester
              .widget<HeldSection>(
                find.ancestor(
                  of: _key('tracker-heading-epic-band'),
                  matching: find.byType(HeldSection),
                ),
              )
              .paint,
          yellow,
        );
      });
    }

    /// The cycle task 13 went by, as its archive row keeps it (task 82),
    /// and where it stood in it.
    const keptCycle = [
      {'id': 'plan', 'name': 'Plan', 'gate': true},
      {'id': 'build', 'name': 'Build'},
      {'id': 'check', 'name': 'Check', 'gate': true},
    ];
    const keptStages = <String, Object?>{
      'stage': 'check',
      'entered': ['plan', 'build', 'check'],
      'skipped': <String>[],
    };

    /// Today's workflow: no «Plan» and no «Check» in it.
    const today = <String, Object?>{
      'origin': 'standard',
      'problems': <Object?>[],
      'cycles': {
        'task': [
          {'id': 'research', 'name': 'Research'},
          {'id': 'build', 'name': 'Build'},
        ],
        'epic': [
          {'id': 'plan', 'name': 'Plan', 'gate': true},
        ],
      },
    };

    testWidgets('an archived task draws its stages as its row keeps them', (
      tester,
    ) async {
      await pumpArchived(
        tester,
        rowKeys: {'cycle': keptCycle},
        itemKeys: keptStages,
      );
      for (final id in ['plan', 'build', 'check']) {
        expect(_key('tracker-stage-$id'), findsOneWidget, reason: id);
      }
    });

    testWidgets("an archived task's stages ignore today's workflow", (
      tester,
    ) async {
      await pumpArchived(
        tester,
        rowKeys: {'cycle': keptCycle},
        itemKeys: keptStages,
        workflow: today,
      );
      // «Check» is in no cycle of today's: the row's cycle is drawn.
      for (final id in ['plan', 'build', 'check']) {
        expect(_key('tracker-stage-$id'), findsOneWidget, reason: id);
      }
      expect(_key('tracker-stage-research'), findsNothing);
    });

    testWidgets('an archived task with an empty cycle draws no strip', (
      tester,
    ) async {
      await pumpArchived(
        tester,
        rowKeys: {'cycle': <Object?>[]},
        itemKeys: keptStages,
        workflow: today,
      );
      for (final id in ['plan', 'build', 'check', 'research']) {
        expect(_key('tracker-stage-$id'), findsNothing, reason: id);
      }
    });

    testWidgets("an archived task's sign takes no press", (tester) async {
      await pumpArchived(tester, type: 'bug');
      expect(_key('tracker-task-type-bug'), findsOneWidget);
      await tester.tap(_key('tracker-task-type-bug'));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);
    });

    // «у закрытой задачи (выполнена, снята, в архиве) строку режима
    // не показывать» (task 160).
    testWidgets('an archived task has no mode', (tester) async {
      await pumpArchived(tester);
      expect(_key('tracker-heading-mode'), findsNothing);
      expect(find.textContaining('Mode:'), findsNothing);
    });

    // Its kind where «Type ▾» stands, with no menu (task 160): on the bar,
    // its name in the tip with nothing to press (task 261).
    testWidgets('an archived task names its kind and offers none', (
      tester,
    ) async {
      final words = lookupAppLocalizations(const Locale('en'));
      await pumpArchived(tester, type: 'bug');
      expect(
        tipOf(tester, 'tracker-tab-type'),
        words.trackerTypeOfTaskShown(words.trackerTaskType('bug')),
      );
      expect(
        find.descendant(
          of: _key('tracker-tab-type'),
          matching: find.byIcon(Icons.expand_more),
        ),
        findsNothing,
      );
      // On the bar, as a live task's.
      expect(
        tester.getCenter(_key('tracker-tab-type')).dy,
        closeTo(tester.getCenter(_key('tracker-task-folder-name')).dy, 1),
      );
      await tester.tap(_key('tracker-tab-type'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(_key('tracker-tab-type-to-feature'), findsNothing);
    });

    // «Архивная и чужая задача только показывает: без ▾, «+»,
    // переключателя и кнопок» (the design of task 261).
    testWidgets("an archived task's bar only shows", (tester) async {
      await pumpArchived(tester, type: 'bug');
      expect(_key('tracker-task-bar'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('tracker-task-bar'),
          matching: find.byIcon(Icons.expand_more),
        ),
        findsNothing,
      );
      expect(_key('tracker-task-tags-edit'), findsNothing);
      expect(_key('tracker-tab-mode'), findsNothing);
      final folder = tester.getSize(_key('tracker-task-folder-name'));
      await tester.tap(_key('tracker-task-folder-name'), warnIfMissed: false);
      await tester.pumpAndSettle();
      // A press does not open the field of the name, nor the frame of an
      // edit around it (the review of task 261, finding 2).
      expect(_key('tracker-task-folder'), findsNothing);
      expect(tester.getSize(_key('tracker-task-folder-name')), folder);
      expect(
        find.ancestor(
          of: _key('tracker-task-folder-name'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration! as BoxDecoration).border != null,
          ),
        ),
        findsNothing,
      );
      expect(changes(), isEmpty);
    });

    testWidgets('an archived task is read only', (tester) async {
      await pumpArchived(tester);

      expect(archivedReads(), 1);
      expect(taskReads(), 0);
      expect(feedText(tester), contains('As it is'));
      expect(_key('tracker-comment'), findsNothing);
      expect(
        tester.widget<TextField>(_key('tracker-task-title')).readOnly,
        isTrue,
      );
      // No field of the folder's name: it only shows.
      expect(_key('tracker-task-folder'), findsNothing);
      await tester.tap(_key('tracker-task-folder-name'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(_key('tracker-task-folder'), findsNothing);
      // No word under an entry, not even delete, and no × on a picture;
      // none under the request either.
      final mouse = await mouseOf(tester);
      await mouse.moveTo(lineOf(tester, 0));
      await tester.pumpAndSettle();
      expect(_key('tracker-actions-0'), findsNothing);
      await mouse.moveTo(lineOf(tester, trackerRequestEntry));
      await tester.pumpAndSettle();
      expect(_key('tracker-actions--1'), findsNothing);
      expect(_key('tracker-image-remove-2-img-1.png'), findsNothing);
    });

    // An archived epic's answer lists its tasks as the archive has them,
    // and a row's cycle is filled in later: a new version of the archive
    // reads it again, another revision does not (codex's review of task
    // 159's backlog, finding 2).
    testWidgets('an archived tab is read again by a new archive', (
      tester,
    ) async {
      await pumpArchived(tester);
      expect(archivedReads(), 1);

      await listAgain(tester, 5, items: const [], archive: 'v1');
      await tester.pumpAndSettle();
      expect(archivedReads(), 1, reason: 'the same archive read it again');

      archiveOf({
        'v2': [row13()],
      });
      await listAgain(tester, 6, items: const [], archive: 'v2');
      await tester.pumpAndSettle();
      expect(archivedReads(), 2, reason: 'a new archive did not read it');
    });

    // An archived task of an epic not closed stands under it in its block
    // (task 168): its tag narrows that block's filter, not the Archive's.
    testWidgets("an archived task's tag narrows its epic's block", (
      tester,
    ) async {
      final tab = await pumpArchived(
        tester,
        items: [
          {
            ..._item(isEpic: true),
            'number': 12,
            'folder': '12-epic',
            'status': null,
          },
        ],
        rowKeys: {'epic': 12, 'path': '12-epic/13-feed'},
        itemKeys: {
          'tags': ['ui'],
        },
      );
      await tester.tap(_key('tracker-task-tag-ui'));
      await tester.pumpAndSettle();
      expect(tab.book.tags(_project), {'ui'});
      expect(tab.book.tags(_project, shelf: TrackerShelf.archive), isEmpty);
    });

    // Its epic is the archive's to keep (task 82).
    testWidgets('an archived task has no epic row', (tester) async {
      await pumpArchived(tester);
      expect(_key('tracker-tab-epic'), findsNothing);
      expect(_key('tracker-task-type-feature'), findsNothing);
    });

    // The day short, its month a word, as the mock has it: «сделана
    // 30 нояб.» (the design of task 261); the year when it is not this one.
    testWidgets('the banner says done and the date', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 11, 12)), () async {
        await pumpArchived(tester, locale: const Locale('ru'));
        expect(find.text('В архиве · сделана 30 нояб.'), findsOneWidget);
        expect(find.text('Вернуть в открытые'), findsOneWidget);
        expect(find.text('Удалить из архива'), findsOneWidget);
      });
    });

    testWidgets('the banner says dropped in English', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 11, 12)), () async {
        await pumpArchived(tester, status: 'dropped');
        expect(find.text('Archived · dropped Nov 30'), findsOneWidget);
        expect(find.text('Reopen'), findsOneWidget);
        expect(find.text('Delete from archive'), findsOneWidget);
      });
    });

    testWidgets('the banner says the year of a day in another', (tester) async {
      await withClock(Clock.fixed(DateTime(2027, 1, 5, 12)), () async {
        await pumpArchived(tester, locale: const Locale('ru'));
        expect(
          find.text('В архиве · сделана 30 нояб. 2026\u202fг.'),
          findsOneWidget,
        );
      });
    });

    testWidgets('reopen sends TrackerReopen', (tester) async {
      await pumpArchived(tester);

      await answered(tester, () => tester.tap(_key('tracker-archived-reopen')));

      expect(changes(), [
        {'kind': 'reopen', 'number': 13, 'delivered': false},
      ]);

      // Back in the list: the tab is a task's again on its own.
      await listAgain(tester, 3, items: [_item()], archive: 'v1');
      await tester.pumpAndSettle();
      expect(taskReads(), 1);
      expect(_key('tracker-archived-banner'), findsNothing);
      expect(_key('tracker-comment'), findsOneWidget);
    });

    testWidgets('delete from archive asks first', (tester) async {
      await pumpArchived(tester);

      await tester.tap(_key('tracker-archived-forget'));
      await tester.pumpAndSettle();
      expect(find.text('Delete #13 from the archive?'), findsOneWidget);
      expect(find.text('It stays in the git history.'), findsOneWidget);
      expect(changes(), isEmpty);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);

      await tester.tap(_key('tracker-archived-forget'));
      await tester.pumpAndSettle();
      await answered(tester, () => tester.tap(_key('tracker-forget-confirm')));
      expect(changes(), [
        {'kind': 'forget', 'number': 13},
      ]);
    });

    testWidgets('an archived epic asks epic alone or with tasks and counts '
        'them', (tester) async {
      await pumpArchived(tester, isEpic: true, tasks: tasksOf13);

      await tester.tap(_key('tracker-archived-forget'));
      await tester.pumpAndSettle();
      expect(find.text('Delete #13 from the archive?'), findsOneWidget);
      expect(
        find.textContaining('Tasks of the epic in the archive: 2.'),
        findsOneWidget,
      );
      expect(_key('tracker-forget-confirm'), findsNothing);
      await answered(tester, () => tester.tap(_key('tracker-forget-epic-all')));
      expect(changes(), [
        {'kind': 'forget', 'number': 13, 'with_tasks': true},
      ]);

      await tester.tap(_key('tracker-archived-forget'));
      await tester.pumpAndSettle();
      await answered(
        tester,
        () => tester.tap(_key('tracker-forget-epic-only')),
      );
      expect(changes().last, {'kind': 'forget', 'number': 13});
    });

    testWidgets('an archived epic lists its tasks, each opening its tab', (
      tester,
    ) async {
      final opened = <int>[];
      await pumpArchived(
        tester,
        isEpic: true,
        tasks: tasksOf13,
        onOpenTask: opened.add,
        epicTalk: false,
      );

      expect(find.textContaining('Archived · closed Nov 30'), findsOneWidget);
      // Its tasks alone, those done, under the row that folds them; one
      // dropped is in the Archive alone (task 539).
      expect(find.byType(TrackerFeed), findsNothing);
      expect(find.text('Done · 1'), findsOneWidget);
      expect(_key('held-15-plate'), findsNothing);
      await tester.tap(_key('held-14-plate'));
      await tester.pumpAndSettle();
      expect(opened, [14]);
    });

    testWidgets('a lost snapshot says so and keeps delete', (tester) async {
      await pumpArchived(tester, lost: true);

      expect(
        find.text(
          "The task's snapshot is lost: its commit is not in the tracker's "
          'history.',
        ),
        findsOneWidget,
      );
      expect(_key('tracker-archived-forget'), findsOneWidget);
      expect(_key('tracker-archived-reopen'), findsNothing);
      expect(find.byType(TrackerFeed), findsNothing);
      expect(_key('tracker-heading'), findsNothing);
      expect(_key('tracker-comment'), findsNothing);

      await tester.tap(_key('tracker-archived-forget'));
      await tester.pumpAndSettle();
      await answered(tester, () => tester.tap(_key('tracker-forget-confirm')));
      expect(changes(), [
        {'kind': 'forget', 'number': 13},
      ]);
    });

    // The reviewer's point 3 of the archive's plan.
    testWidgets('an unsent comment survives archiving with copy and discard', (
      tester,
    ) async {
      archiveOf({
        'v1': const [],
        'v2': [row13()],
      });
      helper.reply('tracker_archived_task', archivedAnswer());
      final tab = await pumpTab(tester, list: _list(archive: 'v1'));
      final path = trackerTabPath(_project, TrackerNumber(13));
      await tester.enterText(_key('tracker-comment'), 'half a thought');
      await tester.pumpAndSettle();

      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(_key('tracker-archived-banner'), findsOneWidget);
      expect(_key('tracker-comment'), findsNothing);
      expect(
        find.text('Not sent: the task went to the archive.'),
        findsOneWidget,
      );
      expect(find.text('half a thought'), findsOneWidget);

      final texts = copied(tester);
      await tester.tap(_key('tracker-unsent-copy'));
      await tester.pumpAndSettle();
      expect(texts, ['half a thought']);
      expect(tab.book.draft(path)?.text, 'half a thought');

      await tester.tap(_key('tracker-unsent-discard'));
      await tester.pumpAndSettle();
      expect(tab.book.draft(path), isNull);
      expect(_key('tracker-unsent'), findsNothing);
    });

    testWidgets('a send refused as archived keeps the text', (tester) async {
      archiveOf({
        'v1': const [],
        'v2': [row13()],
      });
      helper.reply('tracker_archived_task', archivedAnswer());
      final tab = await pumpTab(tester, list: _list(archive: 'v1'));
      await tester.enterText(_key('tracker-comment'), 'too late');
      helper.refuse(
        'tracker_change',
        code: 'tracker_archived',
        message: 'Task 13 is in the archive.',
      );
      await answered(tester, () => enter(tester));
      expect(fieldText(tester, 'tracker-comment'), 'too late');

      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(
        find.text('Not sent: the task went to the archive.'),
        findsOneWidget,
      );
      expect(find.text('too late'), findsOneWidget);
      expect(
        tab.book.draft(trackerTabPath(_project, TrackerNumber(13)))?.text,
        'too late',
      );
    });

    // The controller's word on «ни там ни там»: the tab waits while the
    // list or the archive is read, and says so once both are.
    testWidgets('a number in neither the list nor the archive says so', (
      tester,
    ) async {
      archiveOf({'v1': const [], 'v2': const []});
      await pumpTab(tester, list: _list(archive: 'v1'));
      await tester.enterText(_key('tracker-comment'), 'kept');
      await tester.pumpAndSettle();

      helper.hold('tracker_archive');
      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.pumpAndSettle();
      expect(_key('tracker-nowhere'), findsNothing);

      helper.letGo('tracker_archive');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(
        find.text('#13 is neither in the list nor in the archive.'),
        findsOneWidget,
      );
      expect(find.text('Not sent.'), findsOneWidget);
      expect(find.text('kept'), findsOneWidget);
      expect(_key('tracker-unsent-discard'), findsOneWidget);
    });

    testWidgets('an archive that cannot be read is said with the number', (
      tester,
    ) async {
      archiveOf({'v1': const []});
      await pumpTab(tester, list: _list(archive: 'v1'));
      helper.refuse(
        'tracker_archive',
        code: 'tracker_archive_broken',
        message: 'The archive index cannot be read.',
      );

      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(
        find.text('#13 is neither in the list nor in the archive.'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          "Cannot read the archive: the tracker's archive, the file "
          'archive.jsonl, does not read',
        ),
        findsOneWidget,
      );
    });

    // The review of task 12: an edit begun before the item went to the
    // archive is the owner's words, not to be thrown away.
    testWidgets('an entry edited as the task goes to the archive stays '
        'unsent, its pasted picture with it', (tester) async {
      archiveOf({
        'v1': const [],
        'v2': [row13()],
      });
      helper.reply('tracker_archived_task', archivedAnswer());
      final tab = await pumpTab(tester, list: _list(archive: 'v1'));
      final path = trackerTabPath(_project, TrackerNumber(13));
      await tester.enterText(_key('tracker-comment'), 'a draft');
      await tester.pump();
      await act(tester, 0, 'edit');
      await tester.enterText(_key('tracker-comment'), 'As it was');
      final pasted = await pastePicture(tester);
      await tester.pumpAndSettle();

      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(_key('tracker-archived-banner'), findsOneWidget);
      expect(_key('tracker-comment'), findsNothing);
      expect(find.text('a draft\n\nAs it was'), findsOneWidget);
      expect(File(pasted).existsSync(), isTrue);
      expect(tab.book.draft(path)?.pictures, [pasted]);
      expect(changes(), isEmpty);

      final texts = copied(tester);
      await tester.tap(_key('tracker-unsent-copy'));
      await tester.pumpAndSettle();
      expect(texts, ['a draft\n\nAs it was']);
      expect(File(pasted).existsSync(), isTrue);

      await tester.tap(_key('tracker-unsent-discard'));
      await tester.pumpAndSettle();
      expect(tab.book.draft(path), isNull);
      expect(_key('tracker-unsent'), findsNothing);
      expect(File(pasted).existsSync(), isFalse);
    });

    testWidgets('a title typed as the task goes to the archive stays unsent, '
        "the page shows the snapshot's", (tester) async {
      archiveOf({
        'v1': const [],
        'v2': [row13()],
      });
      helper.reply('tracker_archived_task', archivedAnswer());
      final tab = await pumpTab(tester, list: _list(archive: 'v1'));
      await tester.enterText(_key('tracker-task-title'), 'Half a title');
      await tester.pump();

      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(_key('tracker-archived-banner'), findsOneWidget);
      expect(fieldText(tester, 'tracker-task-title'), 'The feed with pictures');
      expect(find.text('Half a title'), findsOneWidget);
      expect(
        tab.book.draft(trackerTabPath(_project, TrackerNumber(13)))?.text,
        'Half a title',
      );
      expect(changes(), isEmpty);
    });

    // The review of task 12: the number gone from the list, the tab takes
    // nothing, while the archive is read and while the snapshot is.
    testWidgets('between leaving the list and the snapshot the feed offers '
        'nothing', (tester) async {
      archiveOf({
        'v1': const [],
        'v2': [row13()],
      });
      helper.reply('tracker_archived_task', archivedAnswer());
      await pumpTab(tester, list: _list(archive: 'v1'));
      await tester.enterText(_key('tracker-task-title'), 'Pictures');
      await answered(
        tester,
        () => tester.testTextInput.receiveAction(TextInputAction.done),
      );
      expect(_key('tracker-rename-offer'), findsOneWidget);

      Future<void> offersNothing(String when) async {
        final mouse = await mouseOf(tester);
        await mouse.moveTo(lineOf(tester, 0));
        await tester.pumpAndSettle();
        expect(_key('tracker-actions-0'), findsNothing, reason: when);
        expect(
          _key('tracker-image-remove-2-img-1.png'),
          findsNothing,
          reason: when,
        );
        expect(_key('tracker-rename-offer'), findsNothing, reason: when);
        expect(_key('tracker-comment'), findsNothing, reason: when);
        expect(
          tester.widget<TextField>(_key('tracker-task-title')).readOnly,
          isTrue,
          reason: when,
        );
        expect(_key('tracker-task-folder'), findsNothing, reason: when);
      }

      helper.hold('tracker_archive');
      helper.hold('tracker_archived_task');
      // The title's edit answered with revision 2.
      await listAgain(tester, 3, items: const [], archive: 'v2');
      await tester.pumpAndSettle();
      await offersNothing('the archive read');

      helper.letGo('tracker_archive');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(archivedReads(), 1);
      await offersNothing('the snapshot read');

      helper.letGo('tracker_archived_task');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(_key('tracker-archived-banner'), findsOneWidget);
      await offersNothing('the snapshot shown');
    });

    // Reopened, the item is live before its task is read: the banner stays
    // over the snapshot until then, but offers nothing, as a second
    // «Reopen» would only be refused.
    testWidgets('the banner offers nothing once the item is live', (
      tester,
    ) async {
      await pumpArchived(tester);
      await answered(tester, () => tester.tap(_key('tracker-archived-reopen')));

      helper.hold('tracker_task');
      await listAgain(tester, 3, items: [_item()], archive: 'v1');
      await tester.pumpAndSettle();
      expect(_key('tracker-archived-banner'), findsOneWidget);
      expect(_key('tracker-archived-reopen'), findsNothing);
      expect(_key('tracker-archived-forget'), findsNothing);

      helper.letGo('tracker_task');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(_key('tracker-archived-banner'), findsNothing);
    });

    // Codex's review of the archive, 2026-12-01, finding 15: a file waiting
    // under the field stays in the draft as the task goes to the archive,
    // the unsent block names it, and «Discard» lets it go, the file itself
    // left where it is.
    testWidgets('a file waiting with the comment stays unsent as the task '
        'goes to the archive', (tester) async {
      archiveOf({
        'v1': const [],
        'v2': [row13()],
      });
      helper.reply('tracker_archived_task', archivedAnswer());
      final tab = await pumpTab(tester, list: _list(archive: 'v1'));
      final path = trackerTabPath(_project, TrackerNumber(13));
      final notes = '${scratch.path}/important.txt';
      File(notes).writeAsStringSync('unpublished attachment');
      clipboard(tester, text: 'important.txt', files: [notes]);
      await tester.tap(_key('tracker-comment'));
      await commandV(tester);
      expect(tab.book.draft(path)?.files, [notes]);

      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(_key('tracker-archived-banner'), findsOneWidget);
      expect(tab.book.draft(path)?.files, [notes]);
      expect(_key('tracker-unsent-file-0'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('tracker-unsent'),
          matching: find.text('important.txt'),
        ),
        findsOneWidget,
      );

      await tester.tap(_key('tracker-unsent-discard'));
      await tester.pumpAndSettle();
      expect(tab.book.draft(path), isNull);
      expect(_key('tracker-unsent'), findsNothing);
      expect(File(notes).existsSync(), isTrue);
    });

    // Codex's review of the archive, 2026-12-01, finding 16: in a window of
    // 800×600 the last of the tasks of an archived epic is reached by
    // scrolling their list, and nothing overflows.
    testWidgets('the last task of a large archived epic is reached by '
        'scrolling', (tester) async {
      final opened = <int>[];
      final tasks = [
        for (var number = 14; number <= 413; number++)
          {
            ..._archivedRow(number, 'Child $number', '13-feed/$number-child'),
            'epic': 13,
          },
      ];
      await pumpArchived(
        tester,
        isEpic: true,
        tasks: tasks,
        onOpenTask: opened.add,
        epicTalk: false,
      );
      expect(tester.takeException(), isNull);
      expect(_key('held-413-plate').hitTestable(), findsNothing);

      await tester.scrollUntilVisible(
        _key('held-413-plate'),
        2000,
        scrollable: find.descendant(
          of: find.byType(TrackerEpicTasks),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(_key('held-413-plate'));
      await tester.pumpAndSettle();
      expect(opened, [413]);
    });

    // The same finding: a long unsent comment scrolls in its block, and
    // «Copy» and «Discard» stay in the window under it.
    testWidgets('a long unsent comment scrolls and keeps its words to press', (
      tester,
    ) async {
      archiveOf({
        'v1': const [],
        'v2': [row13()],
      });
      helper.reply('tracker_archived_task', archivedAnswer());
      await pumpTab(tester, list: _list(archive: 'v1'));
      await tester.enterText(
        _key('tracker-comment'),
        [for (var line = 0; line < 100; line++) 'line $line'].join('\n'),
      );
      await tester.pumpAndSettle();

      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(_key('tracker-archived-banner'), findsOneWidget);
      expect(_key('tracker-unsent-copy').hitTestable(), findsOneWidget);
      expect(_key('tracker-unsent-discard').hitTestable(), findsOneWidget);
      expect(find.byType(TrackerFeed), findsOneWidget);
    });

    // Both at once, an epic of 80 tasks and 100 lines unsent: still in the
    // window.
    testWidgets('a large archived epic with a long unsent comment fits', (
      tester,
    ) async {
      final tasks = [
        for (var number = 14; number <= 93; number++)
          {
            ..._archivedRow(number, 'Child $number', '13-feed/$number-child'),
            'epic': 13,
          },
      ];
      archiveOf({
        'v1': const [],
        'v2': [row13(isEpic: true), ...tasks],
      });
      helper.reply(
        'tracker_archived_task',
        archivedAnswer(isEpic: true, tasks: tasks),
      );
      await pumpTab(
        tester,
        list: _list(items: [_item(isEpic: true)], archive: 'v1'),
        answer: task(isEpic: true),
      );
      await tester.enterText(
        _key('tracker-comment'),
        [for (var line = 0; line < 100; line++) 'line $line'].join('\n'),
      );
      await tester.pumpAndSettle();

      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(_key('tracker-unsent-discard').hitTestable(), findsOneWidget);
      // The feed keeps its share of the tab.
      expect(tester.getSize(find.byType(TrackerFeed)).height, greaterThan(0));

      await tester.tap(_key('tracker-epic-tab-tasks'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_key('tracker-epic-tasks'), findsOneWidget);
      expect(_key('tracker-unsent-discard').hitTestable(), findsOneWidget);
    });

    // Codex's review of the archive, 2026-12-01, finding 20: the tags'
    // field open as the task goes to the archive closes, and the tags typed
    // in it stay with the rest unsent.
    testWidgets('tags being typed as the task goes to the archive stay '
        'unsent, their field closed', (tester) async {
      archiveOf({
        'v1': const [],
        'v2': [row13()],
      });
      helper.reply('tracker_archived_task', archivedAnswer());
      final tab = await pumpTab(tester, list: _list(archive: 'v1'));
      await tester.tap(_key('tracker-task-tags-edit'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('tracker-task-tags'), 'new tag');

      await listAgain(tester, 2, items: const [], archive: 'v2');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(_key('tracker-archived-banner'), findsOneWidget);
      expect(_key('tracker-task-tags'), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot('tracker-task-tags'),
      );
      expect(
        tab.book.draft(trackerTabPath(_project, TrackerNumber(13)))?.text,
        'new tag',
      );
      expect(find.text('new tag'), findsOneWidget);
      expect(changes(), isEmpty);
    });

    testWidgets('reopen pressed twice sends one TrackerReopen', (tester) async {
      await pumpArchived(tester);
      helper.hold('tracker_change');

      await tester.tap(_key('tracker-archived-reopen'));
      await tester.pump();
      await tester.tap(_key('tracker-archived-reopen'));
      await tester.pump();
      helper.letGo('tracker_change');
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(changes(), [
        {'kind': 'reopen', 'number': 13, 'delivered': false},
      ]);
    });

    // Task 320: «у закрытой — тот же список, только для чтения; журнал
    // открывается, если ещё на диске, иначе строка говорит об этом».
    testWidgets('a closed periodic task shows its runs as its open tab did, '
        'with no button to change it', (tester) async {
      final log = '${scratch.path}/mail-2.log';
      File(log).writeAsStringSync('one letter\n');
      // Of the routines' archive the list holds whole (task 426).
      final row = {
        'key': 'mail',
        'title': 'Mail',
        'status': 'done',
        'created': '2026-11-19T15:40:00+05:00',
        'closed': '2026-11-30T14:02:11+05:00',
      };
      helper.reply('tracker_archived_routine', {
        ...task(entries: const []),
        'item': {
          ..._item(),
          'number': 0,
          'key': 'mail',
          'folder': 'routines/mail',
          'title': 'Mail',
          'status': null,
          'closed': '2026-11-30T14:02:11+05:00',
          'is_routine': true,
          'routine': {
            'status': 'done',
            'rule': 'every 30m',
            'runner': 'command',
            'command': 'tool/mail.sh',
            'limit': 600,
            'runs': 2,
          },
        },
        'archived': true,
        'row': row,
        'runs': [
          {
            'id': 'mail-1',
            'started': '2026-12-14T08:30:00+05:00',
            'ended': '2026-12-14T08:31:00+05:00',
            'by': 'schedule',
            'outcome': 'nothing',
            'log': 'mail-1',
          },
          {
            'id': 'mail-2',
            'started': '2026-12-14T09:00:00+05:00',
            'ended': '2026-12-14T09:03:00+05:00',
            'by': 'owner',
            'outcome': 'found',
            'report': 'one letter',
            'log': 'mail-2',
            'log_path': log,
          },
        ],
      });
      final (:opened, book: _) = await pumpTab(
        tester,
        ref: const TrackerRoutineKey('mail'),
        list: {
          ..._list(items: const []),
          'routine_archive': [row],
        },
      );
      expect(helper.requests.last.payload, {
        'project': _project,
        'routine': 'mail',
      }, reason: 'read from the routines\' archive by its key');
      expect(_key('tracker-archived-banner'), findsOneWidget);

      final rows = tester
          .widgetList<PlainPress>(
            find.descendant(
              of: _key('tracker-periodic-runs'),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is PlainPress &&
                    '${widget.key}'.contains('tracker-periodic-run-mail-'),
              ),
            ),
          )
          .map((row) => '${row.key}')
          .toList();
      expect(rows, [
        "[<'tracker-periodic-run-mail-2'>]",
        "[<'tracker-periodic-run-mail-1'>]",
      ]);
      expect(
        find.descendant(
          of: _key('tracker-periodic-run-mail-2'),
          matching: find.textContaining('3 min · run now · found: one letter'),
        ),
        findsOneWidget,
      );
      // The log gone says so and takes no press.
      expect(_key('tracker-periodic-run-log-gone-mail-1'), findsOneWidget);
      expect(
        tester
            .widget<PlainPress>(_key('tracker-periodic-run-mail-1'))
            .onPressed,
        isNull,
      );
      await tester.tap(_key('tracker-periodic-run-mail-2'));
      await tester.pumpAndSettle();
      expect(opened, [log]);

      // Read only: no run, allow, pause, resume nor close, and its rule
      // opens no settings.
      for (final button in [
        'run-now',
        'allow',
        'pause',
        'pause-run',
        'go-on',
        'resume',
        'close',
      ]) {
        expect(_key('tracker-periodic-$button'), findsNothing, reason: button);
      }
      expect(
        tester.widget<TrackerBarButton>(_key('tracker-periodic-rule')).onTap,
        isNull,
      );
      expect(changes(), isEmpty);
      // «Reopen» brings it back from the routines' archive by its key
      // (task 426); no session holds a routine to hear of it.
      await answered(tester, () => tester.tap(_key('tracker-archived-reopen')));
      expect(changes(), [
        {'kind': 'reopen', 'routine': 'mail'},
      ]);
    });
  });

  group('stages', () {
    final words = lookupAppLocalizations(const Locale('en'));
    const workflow = <String, Object?>{
      'origin': 'standard',
      'problems': <Object?>[],
      'cycles': {
        'task': [
          {
            'id': 'requirements',
            'name': 'Requirements',
            'gate': true,
            'optional': true,
          },
          {'id': 'research', 'name': 'Research'},
          {
            'id': 'design',
            'name': 'Design',
            'gate': true,
            'accept': 'accept design',
          },
          {'id': 'build', 'name': 'Build'},
          {
            'id': 'acceptance',
            'name': 'Acceptance',
            'gate': true,
            'accept': 'accept task',
          },
        ],
        'epic': [
          {'id': 'plan', 'name': 'Plan', 'gate': true},
        ],
        'release': [
          {'id': 'changes', 'name': 'Changes'},
          {'id': 'publish', 'name': 'Publishing'},
        ],
      },
    };

    /// Task 13 on review at [stage], the list knowing the workflow.
    Map<String, Object?> staged({
      String stage = 'build',
      String status = 'review',
      bool marked = true,
    }) => {
      ..._item(),
      'status': status,
      'stage': stage,
      'entered': ['design', 'build'],
      'skipped': ['requirements'],
      'marked': marked,
      'wait_since': 4,
    };

    Future<void> pumpStaged(
      WidgetTester tester, {
      Map<String, Object?>? item,
      Brightness? brightness,
    }) async {
      final row = item ?? staged();
      await pumpTab(
        tester,
        brightness: brightness,
        list: _list(items: [row], workflow: workflow),
        answer: {
          ...task(),
          'item': row,
          'skip_reasons': {'requirements': 'nothing to ask'},
        },
      );
    }

    /// The name on the pill of stage [key] (task 261: pills, as the
    /// Conversation's, in place of the console's strip).
    Text stageText(WidgetTester tester, String key) => tester.widget<Text>(
      find
          .descendant(
            of: _key('tracker-stage-$key'),
            matching: find.byType(Text),
          )
          .last,
    );

    /// Picks [type] in the heading's «Type ▾».
    Future<void> chooseType(WidgetTester tester, String type) async {
      await tester.tap(_key('tracker-tab-type'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-tab-type-to-$type'));
      await tester.pumpAndSettle();
    }

    // Review of task 104, finding 5: a choice turns the sign and the strip
    // at once, before the helper answers, and a second one turns it on from
    // there; a refusal shows the kind read again. The kind is chosen in
    // «Type ▾», as the epic, the release and the mode are (task 160).
    testWidgets('a kind chosen turns the sign and its stages at once', (
      tester,
    ) async {
      final typed = {
        ...workflow,
        'cycles': {
          ...workflow['cycles']! as Map<String, Object?>,
          'task': [
            for (final stage
                in (workflow['cycles']! as Map<String, Object?>)['task']!
                    as List<Object?>)
              if ((stage! as Map<String, Object?>)['id'] == 'research')
                {
                  ...stage as Map<String, Object?>,
                  'except': ['bug'],
                }
              else
                stage,
          ],
        },
      };
      final row = {...staged(), 'type': 'feature'};
      await pumpTab(
        tester,
        list: _list(items: [row], workflow: typed),
        answer: {...task(), 'item': row},
      );
      expect(_key('tracker-stage-research'), findsOneWidget);

      helper.refuse(
        'tracker_change',
        code: 'tracker_write_failed',
        message: 'Could not write.',
      );
      await tester.tap(_key('tracker-tab-type'));
      await tester.pumpAndSettle();
      await answered(tester, () => tester.tap(_key('tracker-tab-type-to-bug')));
      expect(
        find.text(_en.trackerRefused('tracker_write_failed')),
        findsOneWidget,
      );
      expect(_key('tracker-task-type-feature'), findsOneWidget);
      expect(
        tipOf(tester, 'tracker-tab-type'),
        words.trackerBarChoose(
          words.trackerTypeOfTaskShown(words.trackerTaskType('feature')),
        ),
      );
      expect(_key('tracker-stage-research'), findsOneWidget);

      helper.stopRefusing('tracker_change');
      helper.hold('tracker_change');
      await chooseType(tester, 'bug');
      expect(_key('tracker-task-type-bug'), findsOneWidget);
      expect(
        tipOf(tester, 'tracker-tab-type'),
        words.trackerBarChoose(
          words.trackerTypeOfTaskShown(words.trackerTaskType('bug')),
        ),
      );
      expect(_key('tracker-stage-research'), findsNothing);
      await chooseType(tester, 'debt');
      expect(_key('tracker-task-type-debt'), findsOneWidget);
      expect(
        tipOf(tester, 'tracker-tab-type'),
        words.trackerBarChoose(
          words.trackerTypeOfTaskShown(words.trackerTaskType('debt')),
        ),
      );
      expect(_key('tracker-stage-research'), findsOneWidget);
      expect(changes().skip(1), [
        {'kind': 'set_type', 'number': 13, 'type': 'bug'},
        {'kind': 'set_type', 'number': 13, 'type': 'debt'},
      ]);
      await answered(tester, () async => helper.letGo('tracker_change'));
    });

    // «цвет значков задачи не соответствует тому, что в панели», «это
    // должны быть цвета из палитры» (the owner's task 126, 2026-12-05): in
    // either theme a bug's sign in the palette's red as is. The number, the
    // title and the stages in the colours of the item's block, as the
    // Conversation draws a task it holds (task 261): the sky of task 115
    // went with the console's grid.
    for (final brightness in Brightness.values) {
      testWidgets("the heading wears its block's colours in the "
          '${brightness.name} theme', (tester) async {
        await pumpStaged(
          tester,
          item: {...staged(), 'type': 'bug'},
          brightness: brightness,
        );
        final context = tester.element(_key('tracker-heading'));
        final theme = Theme.of(context);
        expect(theme.brightness, brightness);
        expect(
          tester
              .widget<AgentMark>(
                find.descendant(
                  of: _key('tracker-task-type-bug'),
                  matching: find.byType(AgentMark),
                ),
              )
              .color,
          sectionHueColour(SectionHue.red, brightness),
        );
        final pills = tester.widget<TrackerStagePills>(
          find.descendant(
            of: _key('tracker-task-stages'),
            matching: find.byType(TrackerStagePills),
          ),
        );
        final paint = pills.paint;
        final colour = paint.colour(brightness);
        expect(
          tester.widget<Text>(find.text('#13')).style!.color,
          paint.words(brightness),
        );
        expect(
          tester.widget<TextField>(_key('tracker-task-title')).style!.color,
          loudIn(theme, theme.textTheme.bodySmall, colour)!.color,
        );
        // On the plate's own ground, a task of no epic.
        expect(pills.plate, tintedGround(theme, colour));
        expect(
          (tester.widget<Container>(_key('tracker-heading-plate')).decoration!
                  as BoxDecoration)
              .color,
          tintedGround(theme, colour),
        );
      });
    }

    /// «первой строкой над "Задачей" поместить задачу трекера с её
    /// состоянием и этапом» (the owner's task 80, 2026-12-04): what the
    /// summary over a session's Conversation names of a task it holds; its
    /// kind and the panel's pill since task 82 («!» убрать, цвета состояния
    /// сделать такими же как в панели, включая фон», the owner, 2026-12-04).
    testWidgets('a held tab says its kind, state and stage for the summary', (
      tester,
    ) async {
      final path = trackerTabPath(_project, TrackerNumber(13));
      final en = lookupAppLocalizations(const Locale('en'));
      final ru = lookupAppLocalizations(const Locale('ru'));
      expect(trackerTabHeld(en, null, path), isNull);
      // The plate's colour the header hands the pill: a grey state leans
      // to it (task 265).
      const plate = Color(0xFF3A9E8F);
      ({TrackerItem item, bool accepted, String? stage}) pillOf(
        Widget Function(Color tint) pill,
      ) => switch (pill(plate)) {
        // Solid on its plate, as the top of the Conversation draws it
        // (task 237).
        TrackerHeldPill(
          :final item,
          :final accepted,
          :final stage,
          onPlate: true,
          tint: plate,
        ) =>
          (item: item, accepted: accepted, stage: stage),
        final pill => throw StateError('not a held pill on a plate: $pill'),
      };

      final working = await pumpTab(
        tester,
        list: _list(
          items: [
            {...staged(status: 'working'), 'type': 'bug'},
          ],
          workflow: workflow,
        ),
      );
      final work = trackerTabHeld(en, working.book, path)!;
      expect(work.kind, HeldKind.task);
      expect(work.type, TrackerTypeKey.bug);
      expect(work.number, 13);
      expect(work.title, 'The feed with pictures');
      expect(work.ref, '#13');
      // At work and no more: the compact view leaves its pill out.
      expect(work.calling, isFalse);
      expect(work.plainWork, isTrue);
      expect(work.block, trackerItemBlock(working.book, path));
      expect(work.block, isNotNull);
      expect(work.progress, isNull);
      expect(work.state, 'in progress');
      expect(pillOf(work.pill).item.status, TrackerStatus.working);
      expect(pillOf(work.pill).accepted, isFalse);
      // No stage in the pill, the stages under the line say it: «плашка -
      // вариант 1» (the owner's task 115, 2026-12-05).
      expect(pillOf(work.pill).stage, isNull);
      expect(trackerTabHeld(ru, working.book, path)?.state, 'в работе');
      // Its stages as its page's heading says them: «в Беседе под Задачей
      // помести информацию про этапы, как они сейчас показываются
      // в Задаче» (the owner's task 115, 2026-12-05); drawn by the header,
      // in its block's colour, since task 237.
      final stages = work.stages!;
      expect(
        stages.cycle,
        working.book.list(_project)!.workflow!.cycleOf(stages.item),
      );
      expect(stages.cycle, isNotEmpty);
      expect(stages.item.status, TrackerStatus.working);
      final read = stages.read((_) => const SizedBox()) as TrackerHeldStages;
      expect(read.cycle, stages.cycle);
      expect(read.item, same(stages.item));
      expect(
        trackerTabHeld(
          en,
          working.book,
          trackerTabPath(_project, TrackerNumber(99)),
        ),
        isNull,
      );

      final review = await pumpTab(
        tester,
        list: _list(
          items: [staged(stage: 'acceptance')],
          workflow: workflow,
        ),
      );
      final waits = trackerTabHeld(en, review.book, path)!;
      // A task with no kind yet: its sign is the feature's, dimmed.
      expect(waits.type, isNull);
      expect(waits.state, 'review');
      expect(pillOf(waits.pill).stage, isNull);
      expect(pillOf(waits.pill).accepted, isFalse);
      // On review it waits for the owner: its stage calls.
      expect(waits.calling, isTrue);
      expect(waits.plainWork, isFalse);

      // Accepted on its last stage, it waits for its session: its pill says
      // so, as the panel's row does.
      final accepted = await pumpTab(
        tester,
        list: _list(
          items: [
            {...staged(stage: 'acceptance'), 'accepted': 'acceptance'},
          ],
          workflow: workflow,
        ),
      );
      final done = trackerTabHeld(en, accepted.book, path)!;
      expect(done.state, 'accepted');
      expect(pillOf(done.pill).accepted, isTrue);
      expect(done.calling, isFalse);
      expect(done.plainWork, isFalse);

      // An epic has no kind; its pill is an epic's.
      final epic = await pumpTab(
        tester,
        list: _list(
          items: [
            {..._item(isEpic: true), 'status': null, 'session': 'claude a1'},
          ],
        ),
      );
      final held = trackerTabHeld(en, epic.book, path)!;
      expect(held.kind, HeldKind.epic);
      expect(held.type, isNull);
      expect(held.calling, isFalse);
      // Led and not waiting: its band says no state.
      expect(held.plainWork, isTrue);
      expect(held.state, 'in progress');
      expect(pillOf(held.pill).item.isEpic, isTrue);
      expect(pillOf(held.pill).stage, isNull);
      expect(held.stages, isNull, reason: 'no workflow, no stages');

      // An epic at a gate waits for the owner, as its pill and row say.
      final gate = await pumpTab(
        tester,
        list: _list(
          items: [
            {
              ..._item(isEpic: true),
              'status': null,
              'session': 'claude a1',
              'stage': 'plan',
              'at_gate': 'plan',
            },
          ],
          workflow: workflow,
        ),
      );
      expect(trackerTabHeld(en, gate.book, path)?.state, 'waits for you');
      expect(trackerTabHeld(en, gate.book, path)?.calling, isTrue);
      expect(trackerTabHeld(en, gate.book, path)?.plainWork, isFalse);
      expect(trackerTabHeld(ru, gate.book, path)?.state, 'ждёт тебя');
      expect(pillOf(trackerTabHeld(en, gate.book, path)!.pill).stage, isNull);

      // A broken task's kind is its own still.
      final broken = await pumpTab(
        tester,
        list: _list(items: [_item(headerBroken: true, type: 'debt')]),
      );
      expect(trackerTabHeld(en, broken.book, path)?.type, TrackerTypeKey.debt);

      // A task of a state this build does not know: no state, as its row
      // has no pill.
      final unknown = await pumpTab(
        tester,
        list: _list(
          items: [
            {..._item(), 'status': 'pondering'},
          ],
        ),
      );
      expect(trackerTabHeld(en, unknown.book, path)?.state, '');
    });

    testWidgets("the state is the panel's pill with its colour, tint and "
        'stage', (tester) async {
      final en = lookupAppLocalizations(const Locale('en'));
      final theme = ThemeData(brightness: Brightness.dark);
      Future<TrackerPill?> drawn(Widget pill) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            locale: const Locale('en'),
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(child: Center(child: pill)),
          ),
        );
        final found = find.byType(TrackerPill);
        return found.evaluate().isEmpty
            ? null
            : tester.widget<TrackerPill>(found);
      }

      void same(TrackerPill? pill, TrackerPill row) {
        if (pill == null) fail('no pill');
        expect(pill.words, row.words);
        expect(pill.colour, row.colour);
        expect(pill.outlined, row.outlined);
        expect(pill.dim, row.dim);
        expect(pill.stage, row.stage);
      }

      final review = TrackerItem.fromJson(staged(stage: 'acceptance'));
      same(
        await drawn(
          TrackerHeldPill(item: review, accepted: false, stage: 'Acceptance'),
        ),
        TrackerPill.status(
          theme,
          en,
          TrackerStatus.review,
          stage: 'Acceptance',
        ),
      );
      same(
        await drawn(
          TrackerHeldPill(item: review, accepted: true, stage: 'Acceptance'),
        ),
        TrackerPill.status(
          theme,
          en,
          TrackerStatus.review,
          stage: 'Acceptance',
          accepted: true,
        ),
      );
      final epic = TrackerItem.fromJson({
        ..._item(isEpic: true),
        'status': null,
        'session': 'claude a1',
        'stage': 'plan',
        'at_gate': 'plan',
      });
      same(
        await drawn(
          TrackerHeldPill(item: epic, accepted: false, stage: 'Plan'),
        ),
        TrackerPill.epic(theme, en, epic, stage: 'Plan'),
      );
      // A state this build does not know: no pill.
      await drawn(
        TrackerHeldPill(
          item: TrackerItem.fromJson({..._item(), 'status': 'pondering'}),
          accepted: false,
        ),
      );
      expect(find.byType(TrackerPill), findsNothing);
    });

    // «подсказка о причине пропуска нужна - если в сводке указана задача,
    // то она открыта. найди выход» (the owner's task 115, 2026-12-05). The
    // card of a stage reads the task as it opens (task 322): the stages
    // read nothing till then, and the reason comes with the read.
    testWidgets("a held task's stages read why a stage was skipped as its "
        'card opens', (tester) async {
      final row = staged(status: 'working');
      final tab = await pumpTab(
        tester,
        list: _list(items: [row], workflow: workflow),
        answer: {
          ...task(),
          'item': row,
          'skip_reasons': {'requirements': 'nothing to ask'},
        },
      );
      final words = lookupAppLocalizations(const Locale('en'));
      final held = trackerTabHeld(
        words,
        tab.book,
        trackerTabPath(_project, TrackerNumber(13)),
      )!;
      final stages = held.stages!;
      final before = taskReads();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Center(
              child: stages.read(
                (reasons) => TrackerStagePills(
                  cycle: stages.cycle,
                  item: stages.item,
                  paint: defaultSectionPaint,
                  plate: Colors.black,
                  keyPrefix: 'held-13-stage',
                  reasons: reasons,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(_key('held-13-stage-requirements-cross'), findsOneWidget);
      expect(_key('held-13-stage-design-tick'), findsOneWidget);
      expect(taskReads(), before);

      // A pointer crossing the stages reads nothing.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(_key('held-13-stage-requirements')));
      await tester.pump(const Duration(milliseconds: 100));
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 400));
      expect(taskReads(), before);

      // Resting on it, the card opens and reads the task.
      await mouse.moveTo(tester.getCenter(_key('held-13-stage-requirements')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(taskReads(), before + 1);
      expect(
        find.descendant(
          of: _key('tracker-stage-card'),
          matching: find.text('nothing to ask'),
        ),
        findsOneWidget,
      );
      expect(
        _stageTip(words.trackerStageSkippedTip('nothing to ask')),
        findsOneWidget,
      );

      // Opened again with no stamp changed, it does not read again.
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(milliseconds: 400));
      await mouse.moveTo(tester.getCenter(_key('held-13-stage-design')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
      expect(taskReads(), before + 1);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
    });

    // Task 237, finding 2 of its review: each view drew the stages in
    // another place, so each turn of it built them anew and read the task
    // again, its reasons missing till the answer came.
    testWidgets("a turn of the header's view does not read a held task "
        'again', (tester) async {
      final row = staged(status: 'working');
      final tab = await pumpTab(
        tester,
        list: _list(items: [row], workflow: workflow),
        answer: {
          ...task(),
          'item': row,
          'skip_reasons': {'requirements': 'nothing to ask'},
        },
      );
      final words = lookupAppLocalizations(const Locale('en'));
      final held = trackerTabHeld(
        words,
        tab.book,
        trackerTabPath(_project, TrackerNumber(13)),
      )!;
      final HeldTask plate = (
        kind: held.kind,
        type: held.type,
        workflow: held.workflow,
        number: held.number,
        ref: held.ref,
        fields: held.fields,
        title: held.title,
        state: held.state,
        pill: held.pill,
        lineState: held.lineState,
        calling: held.calling,
        plainWork: held.plainWork,
        block: held.block,
        open: () {},
        onAddress: (_) {},
        routine: false,
        routineKind: RoutineKind.periodic,
        stages: held.stages,
        progress: held.progress,
      );
      final stages = GlobalKey();
      Future<void> show(HeldView view) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: HeldTaskPlate((task: plate, stages: stages), view: view),
            ),
          ),
        );
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
      }

      // Since task 322 the task is read as a card of a stage opens: no
      // view reads it as it is drawn.
      final before = taskReads();
      await show(HeldView.full);
      expect(taskReads(), before);
      for (final view in [HeldView.compact, HeldView.full]) {
        await show(view);
        expect(taskReads(), before, reason: '$view');
      }
    });

    // Task 390: a session's plate of its task says the review the app runs
    // of it in a word under its title, as the task's row does; in the
    // compact view in its one line, after the stage now (task 500).
    testWidgets('a held task says the review the app runs of it', (
      tester,
    ) async {
      final row = {
        ...staged(status: 'working'),
        'review_run': {
          'id': 'r1',
          'phase': 'waiting',
          'stage': 'build',
          'brief': 2,
          'since': '2026-12-17T15:40:00+05:00',
        },
      };
      final tab = await pumpTab(
        tester,
        list: _list(items: [row], workflow: workflow),
        answer: {...task(), 'item': row},
      );
      final words = lookupAppLocalizations(const Locale('en'));
      final held = trackerTabHeld(
        words,
        tab.book,
        trackerTabPath(_project, TrackerNumber(13)),
      )!;
      final HeldTask plate = (
        kind: held.kind,
        type: held.type,
        workflow: held.workflow,
        number: held.number,
        ref: held.ref,
        fields: held.fields,
        title: held.title,
        state: held.state,
        pill: held.pill,
        lineState: held.lineState,
        calling: held.calling,
        plainWork: held.plainWork,
        block: held.block,
        open: () {},
        onAddress: (_) {},
        routine: false,
        routineKind: RoutineKind.periodic,
        stages: held.stages,
        progress: held.progress,
      );
      final stages = GlobalKey();
      for (final view in [HeldView.full, HeldView.compact]) {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: HeldTaskPlate((task: plate, stages: stages), view: view),
            ),
          ),
        );
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        final error = Theme.of(tester.element(_key('held-13-plate')))
            .colorScheme
            .error;
        if (view == HeldView.full) {
          final line = tester.widget<Text>(_key('held-13-review'));
          expect(line.data, words.trackerReviewRowNobody);
          expect(line.style?.color, error);
        } else {
          expect(_key('held-13-review'), findsNothing);
          final said = tester.widget<Text>(_key('held-13-cell-now')).textSpan!;
          expect(
            said.toPlainText(),
            startsWith('Build · ${words.trackerReviewRowNobody}'),
          );
          TextStyle? style;
          said.visitChildren((span) {
            if (span case TextSpan(:final text?)
                when text == words.trackerReviewRowNobody) {
              style = span.style;
            }
            return true;
          });
          expect(style?.color, error);
        }
      }
    });

    // Skipped, gone back to, and skipped again for another reason, while
    // the summary stays: the new reason is read (codex review of task 115,
    // finding 8).
    testWidgets("a held task's stage skipped again says the new reason", (
      tester,
    ) async {
      final row = staged(status: 'working');
      final tab = await pumpTab(
        tester,
        list: _list(items: [row], workflow: workflow),
        answer: {
          ...task(),
          'item': row,
          'skip_reasons': {'requirements': 'nothing to ask'},
        },
      );
      final words = lookupAppLocalizations(const Locale('en'));
      Widget pills(Map<String, String> reasons, TrackerItem item) =>
          TrackerStagePills(
            cycle: tab.book.list(_project)!.workflow!.cycleOf(item)!,
            item: item,
            paint: defaultSectionPaint,
            plate: Colors.black,
            keyPrefix: 'held-13-stage',
            reasons: reasons,
          );
      final stages = trackerTabHeld(
        words,
        tab.book,
        trackerTabPath(_project, TrackerNumber(13)),
      )!.stages!;
      final first = stages.read(
        (reasons) => pills(reasons, stages.item),
      ) as TrackerHeldStages;
      Future<void> show(Map<String, Object?> item) async {
        final read = TrackerItem.fromJson(item);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: TrackerHeldStages(
                book: first.book,
                project: first.project,
                cycle: first.cycle,
                item: read,
                builder: (reasons) => pills(reasons, read),
              ),
            ),
          ),
        );
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
      }

      await show(row);
      expect(
        find.byTooltip(words.trackerStageSkippedTip('nothing to ask')),
        findsOneWidget,
      );
      // Back on it: none skipped.
      await show({...row, 'skipped': <String>[], 'stage': 'requirements'});
      // Skipped again, for another reason.
      helper.reply('tracker_task', {
        ...task(),
        'item': row,
        'skip_reasons': {'requirements': 'asked already'},
      });
      await show(row);
      expect(
        find.byTooltip(words.trackerStageSkippedTip('asked already')),
        findsOneWidget,
      );
    });

    // The stages as pills, as the Conversation's full view draws them
    // (task 261), why a stage was skipped over it as the task says; they
    // stood as words on the console's grid till then.
    testWidgets('the heading draws the stages: passed, skipped with its '
        'reason, not passed, the current', (tester) async {
      await pumpStaged(tester);
      final words = lookupAppLocalizations(const Locale('en'));

      expect(_key('tracker-task-stages'), findsOneWidget);
      for (final (key, name) in [
        ('requirements', 'Requirements'),
        ('research', 'Research'),
        ('design', 'Design'),
        ('build', 'Build'),
        ('acceptance', 'Acceptance'),
      ]) {
        expect(
          find.descendant(
            of: _key('tracker-stage-$key'),
            matching: find.textContaining(name, findRichText: true),
          ),
          findsWidgets,
          reason: key,
        );
      }
      expect(
        stageText(tester, 'requirements').style!.decoration,
        TextDecoration.lineThrough,
      );
      expect(
        _stageTip(words.trackerStageSkippedTip('nothing to ask')),
        findsOneWidget,
      );
      expect(_stageTip(words.trackerStageMissedTip), findsOneWidget);
      // «сделай галочку у пройденных этапов» (the owner, 2026-12-03).
      expect(_key('tracker-stage-design-tick'), findsOneWidget);
      expect(_key('tracker-stage-requirements-cross'), findsOneWidget);
      for (final key in ['requirements', 'research', 'build', 'acceptance']) {
        expect(
          _key('tracker-stage-$key-tick'),
          findsNothing,
          reason: '$key is not passed',
        );
      }
      expect(
        tester.getTopLeft(_key('tracker-stage-requirements')).dx,
        lessThan(tester.getTopLeft(_key('tracker-stage-acceptance')).dx),
        reason: 'one line, in the order of the cycle',
      );
      expect(
        tester.getTopLeft(_key('tracker-stage-requirements')).dy,
        tester.getTopLeft(_key('tracker-stage-acceptance')).dy,
      );
      // Right under the title, over the bar, the pill with no stage:
      // «этапы перемести к названию …, а плашке - только состояние» (the
      // owner's task 115, 2026-12-05).
      final name = tester.getRect(_key('tracker-heading-name'));
      final strip = tester.getRect(_key('tracker-task-stages'));
      expect(strip.top, greaterThan(name.bottom));
      expect(
        tester.getTopLeft(_key('tracker-task-bar')).dy,
        greaterThan(strip.bottom),
      );
      expect(
        tester
            .widget<TrackerPill>(
              find.descendant(
                of: _key('tracker-heading-state'),
                matching: find.byType(TrackerPill),
              ),
            )
            .stage,
        isNull,
      );
    });

    // «галочку выполнения этапа сделать зелёной (из палитры), а отменённым
    // этапам добавь красный (из палитры) крестик» (the owner's task 89): the
    // signs in the palette's green and red, the names as they were.
    for (final brightness in Brightness.values) {
      testWidgets('a passed stage is ticked in the green of the palette, a '
          'skipped one crossed in its red (${brightness.name})', (
        tester,
      ) async {
        await pumpStaged(tester, brightness: brightness);
        expect(
          Theme.of(tester.element(_key('tracker-task-stages'))).brightness,
          brightness,
        );

        final tick = tester.widget<Text>(_key('tracker-stage-design-tick'));
        expect(tick.data, '✓');
        expect(
          tick.style!.color,
          sectionHueColour(SectionHue.green, brightness),
        );
        final cross = tester.widget<Text>(
          _key('tracker-stage-requirements-cross'),
        );
        expect(cross.data, '✗');
        expect(
          cross.style!.color,
          sectionHueColour(SectionHue.red, brightness),
        );
        // On its stage's pill, before its name.
        expect(
          tester.getTopRight(_key('tracker-stage-requirements-cross')).dx,
          lessThanOrEqualTo(
            tester
                .getTopLeft(
                  find
                      .descendant(
                        of: _key('tracker-stage-requirements'),
                        matching: find.byType(Text),
                      )
                      .last,
                )
                .dx,
          ),
          reason: 'the cross stands before the name',
        );
        for (final key in ['research', 'design', 'build', 'acceptance']) {
          expect(
            _key('tracker-stage-$key-cross'),
            findsNothing,
            reason: '$key is not skipped',
          );
        }

        // The names keep their look: the passed one in the pills' words,
        // the skipped one struck out.
        final passed = stageText(tester, 'design').style!;
        final skipped = stageText(tester, 'requirements').style!;
        expect(passed.color, isNot(tick.style!.color));
        expect(skipped.decoration, TextDecoration.lineThrough);
      });
    }

    // «в выполненных задач этап приёмки выделен жирным, будто он до сих пор
    // выполняется ... я бы рассчитывал, что он будет отмечен выполненным -
    // т.е. с галочкой» (the owner's task 122); a dropped task's stage quiet,
    // as the owner chose.
    Map<String, Object?> closed(String status) => {
      ...staged(stage: 'acceptance', status: status),
      'entered': ['design', 'build', 'acceptance'],
      'closed': '2026-12-05 15:00',
    };

    testWidgets('a done task ticks the stage it closed on, not bold', (
      tester,
    ) async {
      await pumpStaged(tester, item: closed('done'));
      final passed = stageText(tester, 'build').style!;
      final done = stageText(tester, 'acceptance').style!;
      expect(_key('tracker-stage-acceptance-tick'), findsOneWidget);
      expect(done.fontWeight, isNot(FontWeight.bold));
      expect(done.color, passed.color);
    });

    // A task is done by its status: the desk archives it so whether or not
    // it has a closing stamp.
    testWidgets('a done task with no closing stamp ticks its stage too', (
      tester,
    ) async {
      await pumpStaged(tester, item: {...closed('done'), 'closed': null});
      expect(_key('tracker-stage-acceptance-tick'), findsOneWidget);
      expect(
        stageText(tester, 'acceptance').style!.fontWeight,
        isNot(FontWeight.bold),
      );
    });

    testWidgets('a dropped task leaves the stage it stopped on quiet', (
      tester,
    ) async {
      await pumpStaged(tester, item: closed('dropped'));
      final dropped = stageText(tester, 'acceptance').style!;
      expect(_key('tracker-stage-acceptance-tick'), findsNothing);
      expect(_key('tracker-stage-build-tick'), findsOneWidget);
      expect(dropped.fontWeight, isNot(FontWeight.bold));
      expect(
        dropped.decoration ?? TextDecoration.none,
        TextDecoration.none,
        reason: 'as a stage ahead: neither struck out nor underlined',
      );
    });

    // An epic has no status: closed, it carries `closed` alone.
    testWidgets('a closed epic ticks the stage it closed on, not bold', (
      tester,
    ) async {
      await pumpStaged(
        tester,
        item: {
          ..._item(isEpic: true),
          'status': null,
          'stage': 'plan',
          'entered': ['plan'],
          'marked': true,
          'closed': '2026-12-05 15:00',
        },
      );
      expect(_key('tracker-stage-plan-tick'), findsOneWidget);
      expect(
        stageText(tester, 'plan').style!.fontWeight,
        isNot(FontWeight.bold),
      );
    });

    // A release, like an epic, carries `closed` alone.
    testWidgets('a closed release ticks the stage it closed on, not bold', (
      tester,
    ) async {
      await pumpStaged(
        tester,
        item: {
          ..._item(),
          'is_release': true,
          'status': null,
          'stage': 'publish',
          'entered': ['changes', 'publish'],
          'marked': true,
          'closed': '2026-12-05 15:00',
        },
      );
      expect(_key('tracker-stage-changes-tick'), findsOneWidget);
      expect(_key('tracker-stage-publish-tick'), findsOneWidget);
      expect(
        stageText(tester, 'publish').style!.fontWeight,
        isNot(FontWeight.bold),
      );
    });

    testWidgets('a line too long for the tab goes on below, each stage '
        'whole, and nothing scrolls', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpStaged(tester);

      double top(String key) => tester.getTopLeft(_key(key)).dy;
      expect(
        top('tracker-stage-acceptance'),
        greaterThan(top('tracker-stage-requirements')),
        reason: 'the line wraps',
      );
      expect(
        top('tracker-stage-design-tick'),
        greaterThanOrEqualTo(top('tracker-stage-design')),
        reason: 'the tick goes with its stage',
      );
      expect(
        find.descendant(
          of: _key('tracker-task-stages'),
          matching: find.byType(Scrollable),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    // Review of task 89, finding 1: a stage's name longer than the tab
    // overflowed its line once the cross stood before it, and the current
    // stage's after its arrow did before that.
    testWidgets('a stage\'s name longer than the tab is cut on its line, '
        'its sign kept', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final long = 'Requirements ' * 5;
      final longer = 'Build ' * 12;
      final cycles = workflow['cycles']! as Map<String, Object?>;
      await pumpTab(
        tester,
        list: _list(
          items: [staged()],
          workflow: {
            ...workflow,
            'cycles': {
              ...cycles,
              'task': [
                for (final stage in cycles['task']! as List<Object?>)
                  switch ((stage! as Map<String, Object?>)['id']) {
                    'requirements' => {
                      ...stage as Map<String, Object?>,
                      'name': long,
                    },
                    'build' => {
                      ...stage as Map<String, Object?>,
                      'name': longer,
                    },
                    _ => stage,
                  },
              ],
            },
          },
        ),
        answer: {
          ...task(),
          'item': staged(),
          'skip_reasons': {'requirements': 'nothing to ask'},
        },
      );
      expect(tester.takeException(), isNull);
      final right = tester.getTopRight(_key('tracker-task-stages')).dx;
      for (final id in ['requirements', 'build']) {
        expect(
          tester.getTopRight(_key('tracker-stage-$id')).dx,
          lessThanOrEqualTo(right),
          reason: '$id stays in the tab',
        );
      }
      expect(_key('tracker-stage-requirements-cross'), findsOneWidget);
    });

    testWidgets('a key the file no longer has stands first, quiet', (
      tester,
    ) async {
      await pumpStaged(tester, item: staged(stage: 'old-build'));
      final words = lookupAppLocalizations(const Locale('en'));
      expect(stageText(tester, 'old-build').data, 'old-build');
      expect(_stageTip(words.trackerStageGone('old-build')), findsOneWidget);
      expect(
        tester.getTopLeft(_key('tracker-stage-old-build')).dx,
        lessThan(tester.getTopLeft(_key('tracker-stage-requirements')).dx),
      );
      expect(
        stageText(tester, 'old-build').style!.color,
        stageText(tester, 'acceptance').style!.color,
      );
      // A task is accepted there as the helper takes it, or returned to any
      // stage of the cycle (review of task 104, finding 1).
      expect(_key('tracker-tab-stage-accept-stage'), findsOneWidget);
      expect(_key('tracker-tab-stage-return'), findsOneWidget);
    });

    testWidgets('accepted on its last stage, the tab says it waits for its '
        'session, with no second accept', (tester) async {
      await pumpStaged(
        tester,
        item: {
          ...staged(stage: 'acceptance'),
          'accepted': 'acceptance',
        },
      );
      final words = lookupAppLocalizations(const Locale('en'));
      expect(
        find.descendant(
          of: _key('tracker-tab-stage-line'),
          matching: find.text(words.trackerStageAcceptedLast),
        ),
        findsOneWidget,
      );
      expect(_key('tracker-tab-stage-accept'), findsNothing);
      expect(_key('tracker-tab-stage-return'), findsOneWidget);
    });

    testWidgets('at a gate, a quiet line under the buttons says the '
        'owner may write the phrase instead (tasks 170 and 256)', (
      tester,
    ) async {
      await pumpStaged(tester, item: staged(stage: 'design'));
      final words = lookupAppLocalizations(const Locale('en'));
      final byWord = _key('tracker-tab-stage-accept-by-word');
      expect(
        find.descendant(
          of: byWord,
          matching: find.text('or write “accept design”'),
        ),
        findsOneWidget,
      );
      final button = _key('tracker-tab-stage-accept-stage');
      expect(tester.getTopLeft(byWord).dx, tester.getTopLeft(button).dx);
      expect(
        tester.getTopLeft(byWord).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(button).dy),
      );
      // The words before the buttons stay on their line.
      final waits = find.descendant(
        of: _key('tracker-tab-stage-line'),
        matching: find.text(words.trackerStageWaits('Design')),
      );
      expect(tester.getTopLeft(waits).dy, tester.getTopLeft(button).dy);
    });

    testWidgets('the tab offers the buttons the card does, carrying the '
        'stage and the wait of the task it shows', (tester) async {
      await pumpStaged(tester);
      // The helper refuses neither: the task stays where it was.
      helper.reply(
        'tracker_change',
        _list(revision: 2, items: [staged()], workflow: workflow),
      );
      expect(_key('tracker-tab-stage-accept'), findsNothing);
      // Build is no gate: the helper reads no words there (task 170).
      expect(_key('tracker-tab-stage-accept-by-word'), findsNothing);
      await tester.tap(_key('tracker-tab-stage-accept-stage'));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'accept_stage',
        'number': 13,
        'stage': 'build',
        'since': 4,
      });

      await tester.tap(_key('tracker-tab-stage-return'));
      await tester.pumpAndSettle();
      expect(
        find.text('Acceptance'),
        findsOneWidget,
        reason: 'the strip alone, not the menu',
      );
      await tester.tap(find.text('Design').last);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'return_to_stage',
        'number': 13,
        'stage': 'design',
      });
    });

    // The design's «Ворота»: the owner's words go with the return, first
    // in the feed.
    testWidgets('a return takes the words of the comment field with it and '
        'leaves the field empty once it went', (tester) async {
      await pumpStaged(tester);
      helper.reply(
        'tracker_change',
        _list(revision: 2, items: [staged()], workflow: workflow),
      );
      await tester.enterText(_key('tracker-comment'), '  Draw it again  ');
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-tab-stage-return'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Design').last);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'return_to_stage',
        'number': 13,
        'stage': 'design',
        'text': 'Draw it again',
      });
      expect(fieldText(tester, 'tracker-comment'), isEmpty);

      // Refused, the words stay in the field.
      helper.refuse(
        'tracker_change',
        code: 'tracker_stage_stale',
        message: 'The task has moved on.',
      );
      await tester.enterText(_key('tracker-comment'), 'Once more');
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-tab-stage-return'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Build').last);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(fieldText(tester, 'tracker-comment'), 'Once more');
      expect(
        find.text(_en.trackerRefused('tracker_stage_stale')),
        findsOneWidget,
      );
    });

    // The owner's task 647: the pictures were left behind in the field.
    testWidgets('a return takes the pictures of the comment field too', (
      tester,
    ) async {
      await pumpStaged(tester);
      helper.reply(
        'tracker_change',
        _list(revision: 2, items: [staged()], workflow: workflow),
      );
      final picture = '$pastes/shot.png';
      final book = tester
          .widget<TrackerTaskView>(find.byType(TrackerTaskView))
          .book;
      Future<void> design() async {
        Directory(pastes).createSync(recursive: true);
        File(picture).writeAsBytesSync(_png);
        book.keepDraft(
          trackerTabPath(_project, const TrackerNumber(13)),
          text: '',
          pictures: [picture],
        );
        await tester.pumpAndSettle();
        await tester.tap(_key('tracker-tab-stage-return'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Design').last);
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
      }

      await design();
      expect(changes().single, {
        'kind': 'return_to_stage',
        'number': 13,
        'stage': 'design',
        'images': [picture],
      });
      expect(_key('tracker-pasted-0'), findsNothing);
      expect(File(picture).existsSync(), isFalse);

      // Refused, it waits in the field.
      helper.refuse(
        'tracker_change',
        code: 'tracker_stage_stale',
        message: 'The task has moved on.',
      );
      await design();
      expect(_key('tracker-pasted-0'), findsOneWidget);
      expect(File(picture).existsSync(), isTrue);
    });

    // A reply's words and an entry's edited words are theirs: a return
    // takes neither, and the field and its bar stay as they were.
    for (final (action, bar) in [
      ('reply', 'Reply to ❯'),
      ('edit', 'Editing'),
    ]) {
      testWidgets('a return leaves the words of an entry\'s $action', (
        tester,
      ) async {
        await pumpStaged(tester);
        helper.reply(
          'tracker_change',
          _list(revision: 2, items: [staged()], workflow: workflow),
        );
        await act(tester, 0, action);
        await tester.enterText(_key('tracker-comment'), 'Not for the return');
        await tester.pumpAndSettle();
        expect(find.text(bar), findsOneWidget);

        await tester.tap(_key('tracker-tab-stage-return'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Design').last);
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(changes().last, {
          'kind': 'return_to_stage',
          'number': 13,
          'stage': 'design',
        });
        expect(fieldText(tester, 'tracker-comment'), 'Not for the return');
        expect(find.text(bar), findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }

    testWidgets('a stage key of no key\'s shape is no stage', (tester) async {
      await pumpStaged(tester, item: staged(stage: 'Old Build'));
      expect(_key('tracker-task-stages'), findsOneWidget);
      expect(_key('tracker-stage-Old Build'), findsNothing);
      expect(
        stageText(tester, 'build').style!.fontWeight,
        isNot(FontWeight.bold),
        reason: 'no stage is current',
      );
      expect(_key('tracker-tab-stage-return'), findsNothing);
    });

    testWidgets('a task from before the stages has no strip and no buttons', (
      tester,
    ) async {
      await pumpTab(tester, list: _list(workflow: workflow));
      expect(_key('tracker-task-stages'), findsNothing);
      expect(_key('tracker-tab-stage-return'), findsNothing);
      expect(_key('tracker-tab-stage-accept'), findsNothing);
    });

    testWidgets('one working has its strip and no buttons', (tester) async {
      await pumpStaged(tester, item: staged(status: 'working'));
      expect(_key('tracker-task-stages'), findsOneWidget);
      expect(_key('tracker-tab-stage-return'), findsNothing);
    });
  });

  group('releases', () {
    final words = lookupAppLocalizations(const Locale('en'));
    Map<String, Object?> workflow({bool on = true}) => {
      'origin': 'standard',
      'problems': <Object?>[],
      'cycles': {
        'task': [
          {'id': 'build', 'name': 'Build'},
          {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
        ],
        'epic': <Object?>[],
        'release': [
          {'id': 'changes', 'name': 'Changes'},
          {'id': 'acceptance', 'name': 'Acceptance', 'gate': true},
          {'id': 'publish', 'name': 'Publishing'},
        ],
      },
      'releases': on,
    };

    /// Release [number], open, at its first stage.
    Map<String, Object?> release(
      int number,
      String title, {
      bool next = false,
      String? folder,
    }) => {
      ..._item(),
      'number': number,
      'folder': folder ?? '$number-v',
      'is_release': true,
      'title': title,
      'status': null,
      'marked': true,
      'stage': 'changes',
      'entered': ['changes'],
      'next': next,
    };

    /// Task [number] of release [inRelease], [status] at [stage].
    Map<String, Object?> member(
      int number,
      String title,
      String status,
      int inRelease, {
      String stage = 'build',
    }) => {
      ..._item(),
      'number': number,
      'folder': '$number-t',
      'title': title,
      'status': status,
      'release': inRelease,
      'marked': true,
      'stage': stage,
      'entered': [stage],
    };

    /// The archive's row of release [number], closed on [closed].
    Map<String, Object?> shipped(
      int number,
      String title, {
      String closed = '2026-11-30T14:02:11+05:00',
    }) => {
      ..._archivedRow(number, title, '$number-v'),
      'kind': 'release',
      'status': 'closed',
      'release': null,
      'closed': closed,
    };

    /// The tab of release 13 «0.6» with task 14 at work and 15 done in it,
    /// and release 16 «0.7» open beside it.
    Future<void> pumpRelease(
      WidgetTester tester, {
      Map<String, Object?>? item,
      bool on = true,
      String body = 'What is new.',
      Map<String, Object?> login = const {},
    }) async {
      final items = [
        item ?? release(13, '0.6'),
        {...member(14, 'Login', 'working', 13), ...login},
        member(15, 'Logout', 'done', 13, stage: 'acceptance'),
        release(16, '0.7'),
      ];
      final list = _list(
        items: items,
        workflow: workflow(on: on),
      );
      await pumpTab(
        tester,
        list: list,
        answer: {...task(), 'item': item ?? release(13, '0.6'), 'body': body},
      );
      helper.reply('tracker_change', {...list, 'revision': 2});
    }

    // Task 290: under the owner's words that meant to accept release 13 at
    // its gate before publishing and did not, «Accept» accepts as the one at
    // the gate does, with the composition the owner sees; with a task of it
    // not done there is none, as at the gate. The quiet line at the gate
    // names the phrase with the release's number.
    for (final undone in [false, true]) {
      testWidgets('the owner\'s near words on a release at its gate'
          '${undone ? ', a task not done' : ''}', (tester) async {
        final flow = {
          ...workflow(),
          'cycles': {
            ...(workflow()['cycles']! as Map<String, Object?>),
            'release': [
              {'id': 'changes', 'name': 'Changes'},
              {
                'id': 'acceptance',
                'name': 'Acceptance',
                'gate': true,
                'accept': 'accept release',
              },
              {'id': 'publish', 'name': 'Publishing'},
            ],
          },
        };
        final atGate = {
          ...release(13, '0.6'),
          'stage': 'acceptance',
          'at_gate': 'acceptance',
          'wait_since': 4,
          'entered': ['changes', 'acceptance'],
        };
        final list = _list(
          items: [
            atGate,
            member(14, 'Login', undone ? 'working' : 'done', 13),
            member(15, 'Logout', 'done', 13, stage: 'acceptance'),
          ],
          workflow: flow,
        );
        await pumpTab(
          tester,
          list: list,
          answer: {
            ...task(
              entries: [
                {
                  'at': '2026-12-13 21:40',
                  'author': 'note',
                  'text': 'at gate acceptance by lead\ncomposition: #14, #15',
                },
                {
                  'at': '2026-12-13 21:45',
                  'author': 'owner',
                  'text': 'accept release, close it',
                },
              ],
            ),
            'item': atGate,
            'near_accepts': [
              {'entry': 1, 'stage': 'acceptance', 'item': 13},
            ],
          },
        );
        helper.reply('tracker_change', {...list, 'revision': 2});
        final line = find.text(
          words.trackerStageAcceptByPhrase('#13 accept release'),
        );
        final press = _key('tracker-accept-near-13-1');
        if (undone) {
          // Held back at the gate too: no press, no line.
          expect(press, findsNothing);
          expect(line, findsNothing);
          return;
        }
        expect(line, findsOneWidget);
        await tester.tap(press);
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(changes(), [
          {
            'kind': 'accept_stage',
            'number': 13,
            'stage': 'acceptance',
            'since': 4,
            'composition': [14, 15],
          },
        ]);
      });
    }

    /// The tab of task 13 at work, beside the next release 20 and release
    /// 21 [title], open; the index at v1 has [rows] when given.
    Future<void> pumpTask(
      WidgetTester tester, {
      Map<String, Object?> extra = const {},
      bool on = true,
      List<Map<String, Object?>>? rows,
      String title = '0.7',
    }) async {
      if (rows != null) archiveOf({'v1': rows});
      final row = {..._item(), 'status': 'working', ...extra};
      final list = _list(
        items: [
          row,
          release(20, 'release', next: true, folder: '20-release'),
          release(21, title),
        ],
        workflow: workflow(on: on),
        archive: rows == null ? null : 'v1',
      );
      await pumpTab(tester, list: list, answer: {...task(), 'item': row});
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      helper.reply('tracker_change', {...list, 'revision': 2});
    }

    Future<void> press(WidgetTester tester, String key) async {
      await tester.tap(_key(key));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
    }

    testWidgets('a task of a release the owner accepted on its last stage '
        'says accepted on its pill, not that it waits', (tester) async {
      final list = _list(
        items: [
          release(13, '0.6'),
          {
            ...member(14, 'Login', 'review', 13, stage: 'acceptance'),
            'accepted': 'acceptance',
          },
          member(15, 'Logout', 'review', 13, stage: 'acceptance'),
        ],
        workflow: workflow(),
      );
      await pumpTab(
        tester,
        list: list,
        answer: {...task(), 'item': release(13, '0.6')},
      );
      expect(
        find.descendant(
          of: _key('tracker-release-pill-14'),
          matching: find.text(words.trackerAcceptedPill),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('tracker-release-pill-15'),
          matching: find.text(words.trackerStatusPill('review')),
        ),
        findsOneWidget,
      );
    });

    // Task 564: the console's font is the owner's to enlarge, and the tab
    // may be as narrow as the centre: the presses stay whole, under the
    // title.
    testWidgets('a release\'s tab in little room puts the pill and the '
        'presses under the title', (tester) async {
      tester.view.physicalSize = const Size(480, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpRelease(tester);
      expect(tester.takeException(), isNull);
      final title = tester.getRect(_key('tracker-release-task-14'));
      final pill = tester.getRect(_key('tracker-release-pill-14'));
      final out = tester.getRect(_key('tracker-release-take-out-14'));
      expect(pill.top, greaterThanOrEqualTo(title.bottom));
      expect(out.right, lessThanOrEqualTo(480));
      expect(title.width, greaterThan(100), reason: 'the title has room');
    });

    // Task 420: a task in another release too says so beside it.
    testWidgets('a release\'s tab names the other releases of a task', (
      tester,
    ) async {
      await pumpRelease(
        tester,
        login: {
          'also_in': [16],
        },
      );
      expect(
        tester.widget<Text>(_key('tracker-release-also-14')).data,
        words.trackerReleaseAlsoIn('0.7'),
      );
      expect(_key('tracker-release-also-15'), findsNothing);
    });

    testWidgets('a release\'s tab: its name, its tasks with their pills, '
        'each taken out or moved to another open release', (tester) async {
      await pumpRelease(tester);
      expect(fieldText(tester, 'tracker-release-title'), '0.6');
      expect(_key('tracker-task-title'), findsNothing);
      expect(
        tester.widget<Text>(_key('tracker-release-task-14')).data,
        '#14 Login',
      );
      expect(
        tester.widget<Text>(_key('tracker-release-task-15')).data,
        '#15 Logout',
      );
      expect(
        find.descendant(
          of: _key('tracker-release-pill-14'),
          matching: find.text(words.trackerStatusPill('working')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('tracker-release-pill-14'),
          matching: find.text(' · Build'),
        ),
        findsOneWidget,
      );

      await press(tester, 'tracker-release-take-out-14');
      // Out of this release, not of the others it is in (task 420).
      expect(changes().last, {
        'kind': 'move_to_release',
        'number': 14,
        'release': null,
        'from': 13,
      });

      await press(tester, 'tracker-release-move-15');
      expect(_key('tracker-release-move-15-to-13'), findsNothing);
      expect(
        find.descendant(
          of: _key('tracker-release-move-15-to-16'),
          matching: find.text('0.7'),
        ),
        findsOneWidget,
      );
      await press(tester, 'tracker-release-move-15-to-16');
      expect(changes().last, {
        'kind': 'move_to_release',
        'number': 15,
        'release': 16,
        'from': 13,
      });
    });

    // A release named by mistake (final review, finding 1): the owner
    // types its title on its tab, as an epic's.
    testWidgets('an open release\'s title is typed on its tab and sent as '
        'the owner\'s title of the release', (tester) async {
      await pumpRelease(tester);
      await tester.enterText(_key('tracker-release-title'), ' 0.6.1 ');
      await answered(
        tester,
        () => tester.testTextInput.receiveAction(TextInputAction.done),
      );
      expect(changes(), [
        {'kind': 'retitle_release', 'number': 13, 'title': '0.6.1'},
      ]);
    });

    testWidgets('the next release\'s field is empty under its name; with '
        'releases off the name is text', (tester) async {
      await pumpRelease(
        tester,
        item: release(13, 'release', next: true, folder: '13-release'),
      );
      expect(fieldText(tester, 'tracker-release-title'), '');
      expect(
        find.descendant(
          of: _key('tracker-release-title'),
          matching: find.text(words.trackerReleaseNext),
        ),
        findsOneWidget,
        reason: 'its name is the hint',
      );
      // Left empty, nothing goes.
      await tester.enterText(_key('tracker-release-title'), ' ');
      await answered(
        tester,
        () => tester.testTextInput.receiveAction(TextInputAction.done),
      );
      expect(changes(), isEmpty);
    });

    testWidgets('with releases off an open release\'s name is text', (
      tester,
    ) async {
      await pumpRelease(tester, on: false);
      expect(tester.widget<Text>(_key('tracker-release-name')).data, '0.6');
      expect(_key('tracker-release-title'), findsNothing);
    });

    testWidgets('at its acceptance the tab holds back accept stage for a task '
        'not done and offers to move it', (tester) async {
      await pumpRelease(
        tester,
        item: {
          ...release(13, '0.6'),
          'stage': 'acceptance',
          'entered': ['changes', 'acceptance'],
          'at_gate': 'acceptance',
          'wait_since': 5,
        },
      );
      expect(_key('tracker-tab-stage-accept-stage'), findsNothing);
      await press(tester, 'tracker-tab-release-move');
      expect(changes().last, {
        'kind': 'move_to_release',
        'number': 14,
        'release': 'next',
        'from': 13,
      });
    });

    testWidgets('a task\'s «Release ▾» lists the open releases and sends the '
        'number of the one chosen', (tester) async {
      await pumpTask(tester);
      // The rocket alone for the next one, the release named in the tip
      // (task 261).
      expect(
        tipOf(tester, 'tracker-tab-release'),
        words.trackerBarChoose(words.trackerBarReleaseNext),
      );
      await press(tester, 'tracker-tab-release');
      expect(_key('tracker-tab-release-to-20'), findsOneWidget);
      expect(_key('tracker-tab-release-to-21'), findsOneWidget);
      expect(_key('tracker-tab-release-take-out'), findsNothing);
      await press(tester, 'tracker-tab-release-to-21');
      expect(changes().last, {
        'kind': 'move_to_release',
        'number': 13,
        'release': 21,
      });
    });

    // Task 420: a task goes into a second release beside its first, as a
    // change shipped in several packages does.
    testWidgets('«Add to release ▸» lists the open releases the task is not '
        'in and sends add', (tester) async {
      await pumpTask(tester, extra: {'release': 20});
      await press(tester, 'tracker-tab-release');
      expect(_key('tracker-tab-release-to-21'), findsOneWidget);
      await press(tester, 'tracker-tab-release-add');
      expect(_key('tracker-tab-release-add-20'), findsNothing);
      await press(tester, 'tracker-tab-release-add-21');
      expect(changes().last, {
        'kind': 'move_to_release',
        'number': 13,
        'release': 21,
        'add': true,
      });
    });

    testWidgets('a task in two releases names both, ticks them, moves to '
        'none and takes out of each by from', (tester) async {
      await pumpTask(
        tester,
        extra: {
          'release': 20,
          'also_in': [21],
        },
      );
      // The bar's rocket names both, its tip too.
      expect(
        tipOf(tester, 'tracker-tab-release'),
        words.trackerBarChoose(
          words.trackerBarRelease('${words.trackerReleaseNextInList}, 0.7'),
        ),
      );
      expect(
        find.descendant(
          of: _key('tracker-tab-release'),
          matching: find.text('${words.trackerReleaseNextInList}, 0.7'),
        ),
        findsOneWidget,
      );
      await press(tester, 'tracker-tab-release');
      for (final release in [20, 21]) {
        expect(_key('tracker-tab-release-to-$release'), findsNothing);
        final ticked = tester.widget<MenuItemButton>(
          _key('tracker-tab-release-in-$release'),
        );
        expect(ticked.onPressed, isNull);
        expect(
          find.descendant(
            of: _key('tracker-tab-release-in-$release'),
            matching: find.text('✓'),
          ),
          findsOneWidget,
        );
      }
      expect(_key('tracker-tab-release-take-out'), findsNothing);
      // Every open release holds it: none to add it to.
      expect(_key('tracker-tab-release-add'), findsNothing);
      expect(find.text(words.trackerReleaseTakeOutOf('0.7')), findsOneWidget);
      await press(tester, 'tracker-tab-release-take-out-21');
      expect(changes().last, {
        'kind': 'move_to_release',
        'number': 13,
        'release': null,
        'from': 21,
      });
    });

    testWidgets('«New release…» of a task in two releases puts it there '
        'beside them', (tester) async {
      await pumpTask(
        tester,
        extra: {
          'release': 20,
          'also_in': [21],
        },
      );
      helper.replyBy('tracker_change', (payload) {
        final change = payload['change']! as Map;
        return {
          ..._list(revision: 3, workflow: workflow()),
          if (change['kind'] == 'new_release') 'made': 22,
        };
      });
      await press(tester, 'tracker-tab-release');
      await press(tester, 'tracker-tab-release-new');
      await tester.enterText(_key('tracker-release-name-field'), '0.8');
      await tester.tap(find.text(words.trackerNewCreate));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(changes(), [
        {'kind': 'new_release', 'title': '0.8'},
        {'kind': 'move_to_release', 'number': 13, 'release': 22, 'add': true},
      ]);
    });

    testWidgets('a done task of the archive takes «Release ▾»: into an open '
        'release beside its closed one', (tester) async {
      archiveOf({
        'v1': [
          {..._archivedRow(13, 'A task', '13-task'), 'release': 8},
          shipped(8, '0.5'),
        ],
      });
      helper.reply('tracker_archived_task', {
        ...task(),
        'item': {
          ..._item(),
          'status': 'done',
          'closed': '2026-11-30T14:02:11+05:00',
          'release': 8,
        },
        'archived': true,
        'row': {..._archivedRow(13, 'A task', '13-task'), 'release': 8},
        'tasks': const <Object?>[],
      });
      final list = _list(
        items: [
          release(20, 'release', next: true, folder: '20-release'),
          release(21, '0.7'),
        ],
        archive: 'v1',
        workflow: workflow(),
      );
      await pumpTab(tester, list: list);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      helper.reply('tracker_change', {...list, 'revision': 2});

      await press(tester, 'tracker-tab-release');
      expect(_key('tracker-tab-release-in-8'), findsOneWidget);
      expect(_key('tracker-tab-release-to-20'), findsNothing);
      // A closed release keeps its task: none to take it out of.
      expect(_key('tracker-tab-release-take-out-8'), findsNothing);
      await press(tester, 'tracker-tab-release-add');
      await press(tester, 'tracker-tab-release-add-21');
      expect(changes().last, {
        'kind': 'move_to_release',
        'number': 13,
        'release': 21,
        'add': true,
      });
      // «Found in» the helper does not change in the archive: no menu, and
      // none shown while it is not set (review 1 of 420, finding 4).
      expect(_key('tracker-tab-found-in'), findsNothing);
    });

    testWidgets('«New release…» asks the name, makes the release, then moves '
        'the task into the number it got; refused, nothing is moved', (
      tester,
    ) async {
      await pumpTask(tester);
      helper.replyBy('tracker_change', (payload) {
        final change = payload['change']! as Map;
        return {
          ..._list(revision: 3, workflow: workflow()),
          if (change['kind'] == 'new_release') 'made': 22,
        };
      });
      await press(tester, 'tracker-tab-release');
      await press(tester, 'tracker-tab-release-new');
      await tester.enterText(_key('tracker-release-name-field'), ' 0.5.1 ');
      await tester.tap(find.text(words.trackerNewCreate));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(changes(), [
        {'kind': 'new_release', 'title': '0.5.1'},
        {'kind': 'move_to_release', 'number': 13, 'release': 22},
      ]);

      helper.refuse(
        'tracker_change',
        code: 'tracker_releases_off',
        message: 'Releases are off.',
      );
      await press(tester, 'tracker-tab-release');
      await press(tester, 'tracker-tab-release-new');
      await tester.enterText(_key('tracker-release-name-field'), '0.5.2');
      await tester.tap(find.text(words.trackerNewCreate));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(changes().skip(2), [
        {'kind': 'new_release', 'title': '0.5.2'},
      ]);
      expect(
        find.text(_en.trackerRefused('tracker_releases_off')),
        findsOneWidget,
      );
    });

    testWidgets('a task\'s «Found in release ▾» lists the closed releases '
        'alone, the newest first', (tester) async {
      await pumpTask(
        tester,
        rows: [
          shipped(5, '0.4', closed: '2026-11-01T10:00:00+05:00'),
          _archivedRow(7, 'A task shipped', '7-task'),
          shipped(8, '0.5', closed: '2026-11-20T10:00:00+05:00'),
        ],
      );
      expect(
        tipOf(tester, 'tracker-tab-found-in'),
        words.trackerBarChoose(words.trackerBarFoundInNone),
      );
      await press(tester, 'tracker-tab-found-in');
      for (final number in [7, 20, 21]) {
        expect(_key('tracker-tab-found-in-$number'), findsNothing);
      }
      expect(
        tester.getTopLeft(_key('tracker-tab-found-in-8')).dy,
        lessThan(tester.getTopLeft(_key('tracker-tab-found-in-5')).dy),
      );
      await press(tester, 'tracker-tab-found-in-8');
      expect(changes().last, {
        'kind': 'set_found_in',
        'number': 13,
        'release': 8,
      });
    });

    testWidgets('a closed release\'s tab is read only: its composition as it '
        'shipped, no button', (tester) async {
      final row = shipped(13, '0.6');
      archiveOf({
        'v1': [row],
      });
      helper.reply('tracker_archived_task', {
        ...task(),
        'item': {
          ...release(13, '0.6'),
          'closed': '2026-11-30T14:02:11+05:00',
          'stage': 'publish',
        },
        'body':
            'What is new.\n\n## Composition\n\n'
            '- #14 @abcdef1 Login\n- #15 Logout\n',
        'archived': true,
        'row': row,
      });
      final opened = <int>[];
      await pumpTab(
        tester,
        list: _list(items: const [], archive: 'v1', workflow: workflow()),
        onOpenTask: opened.add,
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(find.textContaining('Archived · closed'), findsOneWidget);
      expect(tester.widget<Text>(_key('tracker-release-name')).data, '0.6');
      expect(
        tester.widget<Text>(_key('tracker-release-task-14')).data,
        '#14 Login',
      );
      expect(
        tester.widget<Text>(_key('tracker-release-task-15')).data,
        '#15 Logout',
      );
      // Its request first in the feed, without the composition listed
      // apart, and nothing to do with it.
      expect(feedText(tester), startsWith('What is new.'));
      expect(feedText(tester), isNot(contains('Composition')));
      final request = feedOf(tester).page!.request!;
      expect(request.canReply, isFalse);
      expect(request.canEdit, isFalse);
      for (final key in [
        'tracker-release-take-out-14',
        'tracker-release-move-14',
        'tracker-archived-reopen',
        'tracker-archived-forget',
        'tracker-comment',
        'tracker-tab-stage-line',
      ]) {
        expect(_key(key), findsNothing, reason: key);
      }
      await tester.tap(_key('tracker-release-task-14'));
      expect(opened, [14]);
    });

    testWidgets('a request that carries its composition is not changed', (
      tester,
    ) async {
      await pumpRelease(
        tester,
        body: 'What is new.\n\n## Composition\n\n- #14 Login\n',
      );
      expect(feedText(tester), startsWith('What is new.'));
      // Answered, not changed: the change would drop the list.
      final request = feedOf(tester).page!.request!;
      expect(request.canReply, isTrue);
      expect(request.canEdit, isFalse);
    });

    // The bar of a narrow tab keeps its words inside it: the names of a
    // release cut with an ellipsis, the group wrapped whole (the review of
    // task 261, finding 1).
    for (final (release, found) in [
      ('Release 0.7', 'hotfix 0.5.1'),
      (
        'December release of the heading of a task and the conversation',
        'hotfix 0.5.1 of the logout that took the whole of the night',
      ),
    ]) {
      testWidgets('a narrow tab holds a bug of «$release» found in «$found»', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(340, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpTask(
          tester,
          title: release,
          extra: {'type': 'bug', 'release': 21, 'found_in': 8},
          rows: [shipped(8, found)],
        );
        expect(tester.takeException(), isNull);
        final bar = tester.getRect(_key('tracker-task-bar'));
        final named = [
          for (final key in ['tracker-tab-release', 'tracker-tab-found-in'])
            tester.getRect(_key(key)),
        ];
        for (final button in named) {
          expect(button.right, lessThanOrEqualTo(bar.right + 0.01));
        }
        // The kind on the line of its group, not left behind.
        final kind = tester.getCenter(_key('tracker-tab-type')).dy;
        expect(kind, greaterThan(named.first.top));
        expect(kind, lessThan(named.last.bottom));
        // Each named in full in its tip.
        expect(
          tipOf(tester, 'tracker-tab-release'),
          words.trackerBarChoose(words.trackerBarRelease(release)),
        );
        expect(
          tipOf(tester, 'tracker-tab-found-in'),
          words.trackerBarChoose(words.trackerBarFoundIn(found)),
        );
      });
    }

    testWidgets('releases off: no release item on a task', (tester) async {
      await pumpTask(tester, on: false, extra: {'release': 21, 'found_in': 5});
      expect(_key('tracker-tab-release'), findsNothing);
      expect(_key('tracker-tab-found-in'), findsNothing);
    });

    testWidgets('releases off: a release\'s tasks shown, none to press', (
      tester,
    ) async {
      await pumpRelease(tester, on: false);
      expect(_key('tracker-release-task-14'), findsOneWidget);
      expect(_key('tracker-release-take-out-14'), findsNothing);
      expect(_key('tracker-release-move-14'), findsNothing);
    });
  });

  group('the kind of a task and deferring it (task 76)', () {
    final words = lookupAppLocalizations(const Locale('en'));

    // «Тип задачи меняется выпадающим списком … значок типа остаётся на
    // своём месте и меняется вместе с выбором. В пунктах списка у каждого
    // типа свой значок» (task 160). On the bar since task 261: the kind's
    // sign and ▾, its name in the tip, a tick by it in the menu.
    testWidgets("«Type ▾» on the bar lists the kinds with their signs, the "
        "task's own ticked and not to be chosen; the sign by the title takes "
        "no press", (tester) async {
      final row = {..._item(), 'type': 'bug'};
      await pumpTab(
        tester,
        list: _list(items: [row]),
        answer: {...task(), 'item': row},
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(
        tipOf(tester, 'tracker-tab-type'),
        words.trackerBarChoose(
          words.trackerTypeOfTaskShown(words.trackerTaskType('bug')),
        ),
      );
      expect(
        find.descendant(
          of: _key('tracker-tab-type'),
          matching: find.byIcon(Icons.expand_more),
        ),
        findsOneWidget,
      );
      // On the bar, after the folder and the tags, before the epic.
      final type = tester.getRect(_key('tracker-tab-type'));
      final epic = tester.getRect(_key('tracker-tab-epic'));
      expect(
        type.left,
        greaterThan(tester.getRect(_key('tracker-task-tags-edit')).right),
      );
      expect(epic.left, greaterThanOrEqualTo(type.right));
      expect(type.center.dy, closeTo(epic.center.dy, 0.01));

      await tester.tap(_key('tracker-task-type-bug'));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty, reason: 'the sign takes no press');
      expect(_key('tracker-tab-type-to-bug'), findsNothing);

      await tester.tap(_key('tracker-tab-type'));
      await tester.pumpAndSettle();
      final brightness = Theme.of(tester.element(_key('tracker-tab-type')))
          .brightness;
      for (final (type, hue) in [
        ('feature', SectionHue.sky),
        ('bug', SectionHue.red),
        ('debt', SectionHue.yellow),
      ]) {
        final item = _key('tracker-tab-type-to-$type');
        expect(
          find.descendant(
            of: item,
            matching: find.text(words.trackerTaskType(type)),
          ),
          findsOneWidget,
          reason: type,
        );
        final sign = tester.widget<AgentMark>(
          find.descendant(of: item, matching: find.byType(AgentMark)),
        );
        expect(
          sign.sign,
          trackerTypeSign(null, TrackerTypeKey.fromWire(type)!),
          reason: type,
        );
        expect(sign.color, sectionHueColour(hue, brightness), reason: type);
        expect(
          find.descendant(of: item, matching: find.byType(SignBeside)),
          findsOneWidget,
          reason: type,
        );
        expect(
          find.descendant(of: item, matching: find.byIcon(Icons.check)),
          type == 'bug' ? findsOneWidget : findsNothing,
          reason: type,
        );
        expect(
          tester.widget<MenuItemButton>(item).onPressed == null,
          type == 'bug',
          reason: type,
        );
      }
    });

    testWidgets('a deferred task goes back into the plan from its heading', (
      tester,
    ) async {
      await pumpTab(
        tester,
        answer: {
          ...task(),
          'item': _item(status: 'deferred'),
        },
      );
      expect(
        _headingPill(tester).words,
        trackerPillWords(words, TrackerStatus.deferred, accepted: false),
      );
      expect(find.text(words.trackerPutInPlan), findsNothing);

      await tester.tap(_key('tracker-task-status'));
      await tester.pumpAndSettle();
      expect(find.text(words.trackerPutInPlan), findsOneWidget);
      await answered(tester, () async {
        await tester.tap(_key('tracker-task-plan'));
      });
      expect(
        [
          for (final change in changes()) {...change}..remove('delivered'),
        ],
        [
          {'kind': 'set_status', 'number': 13, 'status': 'open'},
        ],
      );
    });

    testWidgets('a deferred task closes or drops from its status word, out '
        'of the plan: its row is in no panel to give a card', (tester) async {
      await pumpTab(
        tester,
        answer: {
          ...task(),
          'item': _item(status: 'deferred'),
        },
      );

      await tester.tap(_key('tracker-task-status'));
      await tester.pumpAndSettle();
      expect(_key('tracker-task-plan'), findsOneWidget);
      expect(_key('tracker-task-status-done'), findsOneWidget);
      expect(_key('tracker-task-status-dropped'), findsOneWidget);
      expect(_key('tracker-task-status-returned'), findsNothing);

      await answered(tester, () async {
        await tester.tap(_key('tracker-task-status-dropped'));
      });
      expect(
        [
          for (final change in changes()) {...change}..remove('delivered'),
        ],
        [
          {'kind': 'set_status', 'number': 13, 'status': 'dropped'},
        ],
      );
    });

    // «цвет таба влияет на обе разделительные полосы (над шапкой и под
    // шапкой)» (the owner's task 115, 2026-12-05): the line under the
    // heading wears its tab's colour, as the one under the tabs does; the
    // tab's is its block's (task 238, requirement 12).
    testWidgets("the line under the heading wears its tab's colour, its "
        "block's", (tester) async {
      Color rule() => tester
          .widget<ColoredBox>(
            find.descendant(
              of: _key('tracker-heading-rule'),
              matching: find.byType(ColoredBox),
            ),
          )
          .color;
      await pumpTab(tester);
      final brightness = Theme.of(tester.element(_key('tracker-heading-rule')))
          .brightness;
      expect(rule(), defaultSectionPaint.colour(brightness), reason: 'grey');
      // On review, it stands in In progress.
      await pumpTab(
        tester,
        blocks: {
          CompactBlockKind.trackerWorking: const DrawerColour.hue(
            SectionHue.red,
          ),
          CompactBlockKind.trackerBacklog: const DrawerColour.hue(
            SectionHue.green,
          ),
        },
      );
      expect(rule(), sectionHueColour(SectionHue.red, brightness));
    });

    // «покажи режим работы» (the owner's task 115, 2026-12-05); «сделай
    // такой же выбор, как и в них, а кнопку ... убери» (the same day). On
    // the bar since task 261, two segments, a person and a robot, the mode
    // it works in filled in its block's words.
    for (final mode in TrackerMode.values) {
      testWidgets('its heading says its mode of work and sets it as its '
          'epic: ${mode.name}', (tester) async {
        final row = {..._item(), 'mode': mode.name};
        await pumpTab(
          tester,
          list: _list(items: [row]),
          answer: {...task(), 'item': row},
        );
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: _key('tracker-heading-mode'),
            matching: _key('tracker-tab-mode'),
          ),
          findsOneWidget,
        );
        // On the bar, after the epic.
        expect(
          tester.getTopLeft(_key('tracker-tab-mode')).dx,
          greaterThan(tester.getTopRight(_key('tracker-tab-epic')).dx),
        );
        expect(
          tipOf(tester, 'tracker-tab-mode-interactive'),
          words.trackerWorkWithMe,
        );
        expect(
          tipOf(tester, 'tracker-tab-mode-auto'),
          words.trackerWorkOnItsOwn,
        );
        Color? fill(TrackerMode of) => tester
            .widget<Container>(
              find
                  .descendant(
                    of: _key('tracker-tab-mode-${of.name}'),
                    matching: find.byType(Container),
                  )
                  .first,
            )
            .color;
        final other = mode == TrackerMode.auto
            ? TrackerMode.interactive
            : TrackerMode.auto;
        expect(fill(mode), isNotNull, reason: 'the mode it works in');
        expect(fill(other), isNull);
        // A press on the one it works in sends nothing.
        await tester.tap(_key('tracker-tab-mode-${mode.name}'));
        await tester.pumpAndSettle();
        expect(changes(), isEmpty);
        helper.reply('tracker_change', _list(items: [row], revision: 2));
        await tester.tap(_key('tracker-tab-mode-${other.name}'));
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(changes().last, {
          'kind': 'set_mode',
          'number': 13,
          'mode': other.name,
          'delivered': false,
        });
      });
    }

    // The epic on its own, the task's header with the owner: the helper
    // says the mode it works in, the epic's, in the task's row and answer
    // (`workingMode`), and the tab says that, not a mode of its own (codex's
    // review of task 160, finding 2): a quiet sign with no segments, «Режим
    // эпика: …» in its tip (task 261).
    testWidgets("a task of an epic says its mode, the epic's, and does not "
        'set it', (tester) async {
      final epic = {
        ..._item(isEpic: true),
        'number': 7,
        'folder': '7-billing',
        'title': 'Billing',
        'mode': 'auto',
      };
      final row = {..._item(), 'epic': 7, 'mode': 'auto'};
      await pumpTab(
        tester,
        list: _list(items: [epic, row]),
        answer: {...task(), 'item': row},
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(
        tipOf(tester, 'tracker-tab-mode'),
        words.trackerBarEpicMode('auto'),
      );
      expect(_key('tracker-tab-mode-auto'), findsNothing);
      expect(_key('tracker-tab-mode-interactive'), findsNothing);
      await tester.tap(_key('tracker-tab-mode'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);
    });

    // «у закрытой задачи (выполнена, снята, в архиве) строку режима
    // не показывать … Кнопки карточки в той же строке у закрытой задачи
    // остаются как есть» (task 160).
    for (final status in ['done', 'dropped']) {
      testWidgets('a task $status has no mode, its card\'s buttons stay', (
        tester,
      ) async {
        final row = {..._item(), 'status': status};
        await pumpTab(
          tester,
          list: _list(items: [row]),
          answer: {...task(), 'item': row},
          cards: _OneButton(),
        );
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
        expect(_key('tracker-heading-mode'), findsNothing);
        expect(_key('tracker-tab-mode'), findsNothing);
        expect(find.textContaining('Mode:'), findsNothing);
        expect(
          find.descendant(
            of: _key('tracker-heading-work'),
            matching: _key('page-button'),
          ),
          findsOneWidget,
        );
        // At the right of the bar.
        expect(
          tester.getTopRight(_key('tracker-heading-work')).dx,
          closeTo(tester.getTopRight(_key('tracker-task-bar')).dx, 0.01),
        );
      });
    }

    testWidgets('a closed task with no buttons has no work line', (
      tester,
    ) async {
      final row = {..._item(), 'status': 'done'};
      await pumpTab(
        tester,
        list: _list(items: [row]),
        answer: {...task(), 'item': row},
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(_key('tracker-heading-work'), findsNothing);
    });

    // «во вкладку задачи добавь все недостающие кнопки из карточки Задачи»
    // (the owner's task 115, 2026-12-05): the card's «Set the status».
    testWidgets('a task not deferred offers its card\'s statuses from its '
        'pill, «Into the plan» none', (tester) async {
      await pumpTab(tester);
      await tester.tap(_key('tracker-task-status'));
      await tester.pumpAndSettle();
      expect(_key('tracker-task-plan'), findsNothing);
      for (final status in trackerOwnersStatusesFrom(TrackerStatus.review)) {
        expect(
          _key('tracker-task-status-${status.name}'),
          findsOneWidget,
          reason: status.name,
        );
      }
      expect(_key('tracker-task-status-review'), findsNothing);
      await answered(tester, () async {
        await tester.tap(_key('tracker-task-status-deferred'));
      });
      expect(
        [
          for (final change in changes()) {...change}..remove('delivered'),
        ],
        [
          {'kind': 'set_status', 'number': 13, 'status': 'deferred'},
        ],
      );
    });

    testWidgets('the tab shows one kind sign before the title, in the '
        "heading mark's place; it takes no press, «Type ▾» sets the kind "
        '(task 160)', (tester) async {
      await pumpTab(
        tester,
        answer: {
          ...task(),
          'item': _item(type: 'bug'),
        },
      );
      expect(_key('tracker-task-type-bug'), findsOneWidget);
      for (final other in ['feature', 'debt', 'none']) {
        expect(_key('tracker-task-type-$other'), findsNothing, reason: other);
      }
      expect(_key('tracker-heading-mark'), findsNothing);
      final sign = tester.getRect(_key('tracker-task-type-bug'));
      final title = tester.getRect(_key('tracker-task-title'));
      expect(sign.right, lessThanOrEqualTo(title.left));
      expect(sign.center.dy, inInclusiveRange(title.top, title.bottom));
      // A bug's sign in the palette's red, as the panel has it: «цвет
      // значков задачи не соответствует тому, что в панели», «это должны
      // быть цвета из палитры» (the owner's task 126, 2026-12-05).
      final brightness = Theme.of(tester.element(_key('tracker-task-type-bug')))
          .brightness;
      final ink = tester
          .widget<AgentMark>(
            find.descendant(
              of: _key('tracker-task-type-bug'),
              matching: find.byType(AgentMark),
            ),
          )
          .color;
      expect(ink, sectionHueColour(SectionHue.red, brightness));
      expect(ink, isNot(tester.widget<Text>(find.text('#13')).style!.color));

      await answered(tester, () async {
        await tester.tap(_key('tracker-task-type-bug'));
      });
      expect(changes(), isEmpty);
    });

    testWidgets("in a narrow tab nothing overflows, a deferred task's words "
        'in the heading too', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpTab(
        tester,
        answer: {
          ...task(),
          'item': _item(type: 'bug', status: 'deferred'),
        },
      );
      expect(_key('tracker-task-status'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('read only, the sign takes no press', (tester) async {
      await pumpTab(
        tester,
        answer: {
          ...task(),
          'item': {..._item(duplicate: true, type: 'feature')},
        },
      );
      expect(_key('tracker-task-type-feature'), findsOneWidget);
      await tester.tap(_key('tracker-task-type-feature'));
      await tester.pumpAndSettle();
      expect(changes(), isEmpty);
    });

    testWidgets('an epic shows no kind sign', (tester) async {
      await pumpTab(tester, answer: task(isEpic: true));
      for (final type in ['feature', 'bug', 'debt', 'none']) {
        expect(_key('tracker-task-type-$type'), findsNothing, reason: type);
      }
      // No diamond either, as its line in the summary has none (task 115).
      expect(_key('tracker-heading-mark'), findsNothing);
    });
  });

  // «Эпик задачи» of `docs/records/2026-12-04-tracker-blocks-and-filters-design.md`:
  // the tab gets the card's «Epic ▾», as it got the kind's sign.
  group("a task's epic in its tab (task 82)", () {
    final words = lookupAppLocalizations(const Locale('en'));
    Map<String, Object?> epic(int number, String title) => {
      'number': number,
      'folder': '$number-epic',
      'is_epic': true,
      'epic': null,
      'title': title,
      'status': null,
      'order': number * 1024,
      'created': '2026-11-19T15:40:00+05:00',
      'closed': null,
      'entries': 0,
      'images': 0,
      'header_broken': false,
      'duplicate': false,
    };

    Future<void> pumpTask(
      WidgetTester tester, {
      String status = 'review',
    }) async {
      final row = {..._item(type: 'feature'), 'status': status};
      final list = _list(items: [row, epic(7, 'Feeds'), epic(9, 'World')]);
      await pumpTab(tester, list: list, answer: {...task(), 'item': row});
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      helper.reply('tracker_change', {...list, 'revision': 2});
    }

    Future<void> press(WidgetTester tester, String key) async {
      await tester.tap(_key(key));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
    }

    testWidgets("the tab's epic row moves a task into an epic", (tester) async {
      await pumpTask(tester);
      // A grey diamond with no number on the bar, «outside epics» in the
      // tip (task 261).
      expect(
        tipOf(tester, 'tracker-tab-epic'),
        words.trackerBarChoose(words.trackerBarEpicNone),
      );
      expect(
        find.descendant(
          of: _key('tracker-tab-epic'),
          matching: find.byType(Text),
        ),
        findsNothing,
      );

      await press(tester, 'tracker-tab-epic');
      expect(_key('tracker-tab-epic-to-7'), findsOneWidget);
      expect(_key('tracker-tab-epic-to-9'), findsOneWidget);
      await press(tester, 'tracker-tab-epic-to-9');
      expect(changes().last, {'kind': 'place', 'number': 13, 'epic': 9});
    });

    testWidgets('a deferred task has the epic row in its tab', (tester) async {
      await pumpTask(tester, status: 'deferred');
      expect(_key('tracker-tab-epic'), findsOneWidget);
    });
  });

  // A task waiting on others (task 135).

  testWidgets('a woken task is looked at once, and only in sight', (
    tester,
  ) async {
    final covered = ValueNotifier(1);
    addTearDown(covered.dispose);
    final woken = {
      ..._item(status: 'open'),
      'woke': '2026-12-06T10:00:00+05:00',
    };
    await pumpTab(
      tester,
      list: _list(items: [woken]),
      answer: {...task(), 'item': woken},
      covered: covered,
    );
    List<Map<String, Object?>> looks() =>
        changes().where((change) => change['kind'] == 'looked_at').toList();
    expect(looks(), isEmpty, reason: 'under a file opened over it');

    covered.value = 0;
    await tester.pumpAndSettle();
    await tester.runAsync(pumpEventQueue);
    expect(looks(), [
      {'kind': 'looked_at', 'number': 13},
    ]);

    covered.value = 1;
    await tester.pumpAndSettle();
    covered.value = 0;
    await tester.pumpAndSettle();
    await tester.runAsync(pumpEventQueue);
    expect(looks(), hasLength(1), reason: 'the same woke, once');
  });

  testWidgets('the waits line opens the task waited on', (tester) async {
    final waiting = {
      ..._item(status: 'waiting'),
      'waits': [10, 12],
    };
    final opened = <int>[];
    await pumpTab(
      tester,
      list: _list(items: [waiting]),
      answer: {...task(), 'item': waiting},
      onOpenTask: opened.add,
    );

    // Neither the list nor the archive has it: its number alone, framed
    // in the line of the plate it stands on, over it as a plate's.
    for (final n in [10, 12]) {
      final plate = tester.widget<Container>(_key('tracker-task-waits-$n'));
      expect(
        (plate.foregroundDecoration as BoxDecoration?)?.border,
        isNotNull,
        reason: '#$n',
      );
      expect(
        find.descendant(
          of: _key('tracker-task-waits-$n'),
          matching: find.text('#$n'),
        ),
        findsOneWidget,
      );
    }

    await tester.tap(find.byKey(const ValueKey('tracker-task-waits-12')));
    await tester.pumpAndSettle();

    expect(opened, [12]);
  });

  // Task 261: what a task waits on as the Conversation's plates of the line,
  // a step deeper than the task's plate, the line round each over what it
  // holds; one closed as a chip; the task's own pill says it waits, the
  // numbers in the row under it.
  group('the heading draws as the Conversation does (task 261)', () {
    const flow = <String, Object?>{
      'origin': 'standard',
      'problems': <Object?>[],
      'cycles': {
        'task': [
          {'id': 'plan', 'name': 'Plan'},
          {'id': 'build', 'name': 'Build'},
        ],
        'epic': [
          {'id': 'plan', 'name': 'Plan'},
        ],
        'release': <Object?>[],
      },
    };
    Map<String, Object?> other(
      int number,
      String status, {
      int? epic,
      String? stage,
    }) => {
      ..._item(status: status),
      'number': number,
      'folder': '$number-other',
      'title': 'Other $number',
      'epic': epic,
      'stage': ?stage,
      if (stage != null) 'entered': ['plan', stage],
    };

    testWidgets('«Waits on» stands as plates of the line, each opening its '
        'task', (tester) async {
      final waiting = {
        ..._item(status: 'waiting'),
        'waits': [20, 21, 22],
      };
      final opened = <int>[];
      await pumpTab(
        tester,
        list: _list(
          workflow: flow,
          items: [
            waiting,
            other(20, 'working', stage: 'build'),
            other(21, 'open'),
            other(22, 'done'),
          ],
        ),
        answer: {...task(), 'item': waiting},
        onOpenTask: opened.add,
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      // At work, its stage now; open, its state where the stage stands.
      expect(
        find.descendant(
          of: _key('tracker-task-waits-20'),
          matching: _key('held-20-line-stage'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('tracker-task-waits-21'),
          matching: _key('held-21-line-state'),
        ),
        findsOneWidget,
      );
      // On the task's plate a step deeper: the line round it under what it
      // holds (the owner turned it back from over them on the trial,
      // 2026-12-11 16:11), as large as it is.
      for (final n in [20, 21]) {
        final plate = tester.widget<DecoratedBox>(_key('held-$n-line-plate'));
        expect(plate.position, DecorationPosition.background);
        expect(
          (plate.decoration as BoxDecoration).border,
          isNotNull,
          reason: '#$n',
        );
        final flush = n == 20 ? 'held-20-line-stage' : 'held-21-line-state';
        expect(
          tester.getRect(_key(flush)).right,
          tester.getRect(_key('held-$n-line-plate')).right,
          reason: '#$n',
        );
      }
      // Closed, a chip of a task closed.
      expect(
        find.descendant(
          of: _key('tracker-task-waits-22'),
          matching: find.textContaining('#22', findRichText: true),
        ),
        findsOneWidget,
      );
      // The task's own pill says it waits, no numbers.
      expect(_headingPill(tester).words, isNot(contains('#20')));
      for (final n in [20, 21, 22]) {
        await tester.tap(_key('tracker-task-waits-$n'));
        await tester.pumpAndSettle();
      }
      expect(opened, [20, 21, 22]);
    });

    /// The tab of epic 13 with its tasks: 20 at work, 21 open, 22 done; the
    /// epic with [more], its [entries] in the feed, the owner's choice of its
    /// tab [talk].
    Future<
      ({
        TrackerBook book,
        List<bool> talks,
        List<int> opened,
        ValueNotifier<ProjectPageLayout> page,
      })
    >
    pumpEpic(
      WidgetTester tester, {
      bool talk = false,
      Map<String, Object?> more = const {},
      List<Map<String, Object?>>? entries,
      List<Map<String, Object?>>? tasks,
    }) async {
      final epic = {..._item(isEpic: true), 'status': null, ...more};
      final talks = <bool>[];
      final opened = <int>[];
      final page = ValueNotifier(const ProjectPageLayout());
      addTearDown(page.dispose);
      final tab = await pumpTab(
        tester,
        list: _list(
          workflow: flow,
          items: [
            epic,
            ...tasks ??
                [
                  other(20, 'working', epic: 13, stage: 'build'),
                  other(21, 'open', epic: 13),
                  other(22, 'done', epic: 13),
                ],
          ],
        ),
        answer: {
          ...task(isEpic: true, entries: entries),
          'item': epic,
        },
        epicTalk: talk,
        onEpicTalk: talks.add,
        epicPage: page,
        onOpenTask: opened.add,
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      return (book: tab.book, talks: talks, opened: opened, page: page);
    }

    /// The epic listed and read again with [more].
    Future<void> epicAgain(
      WidgetTester tester,
      int revision,
      Map<String, Object?> more,
    ) async {
      final epic = {
        ..._item(isEpic: true, stamp: 'r$revision'),
        'status': null,
        ...more,
      };
      helper.reply('tracker_task', {...task(isEpic: true), 'item': epic});
      await listAgain(tester, revision, items: [epic]);
      await tester.pumpAndSettle();
    }

    /// The tab let go and opened again, as from another one, on the owner's
    /// choice [talk].
    Future<void> reopen(
      WidgetTester tester,
      TrackerBook book, {
      bool talk = false,
    }) async {
      await leaveTab(tester);
      await showTab(tester, book, epicTalk: talk);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
    }

    bool onTasks() =>
        find.byType(TrackerEpicTasks).evaluate().isNotEmpty &&
        find.byType(TrackerFeed).evaluate().isEmpty;
    bool onTalk() =>
        find.byType(TrackerEpicTasks).evaluate().isEmpty &&
        find.byType(TrackerFeed).evaluate().isNotEmpty;

    const atGate = {'at_gate': 'plan', 'stage': 'plan', 'wait_since': 1};
    Map<String, Object?> asking(List<int> numbers) => {
      'offers': [
        for (final number in numbers) {'number': number, 'state': 'ask'},
      ],
    };

    // «сделать две подвкладки под шапкой эпика: одна - выполняемые задачи,
    // вторая - беседа» (the owner, task 539).
    testWidgets("an epic's page opens on its tasks, and a press on a tab "
        'shows it and is the window\'s to keep', (tester) async {
      final said = actionsHeard();
      final tab = await pumpEpic(tester);
      expect(onTasks(), isTrue);
      expect(_key('tracker-comment'), findsNothing);
      for (final n in [20, 21, 22]) {
        expect(_key('held-$n-plate'), findsOneWidget, reason: '#$n');
      }
      expect(find.text('Pending · 1'), findsOneWidget);
      expect(find.text('Done · 1'), findsOneWidget);
      await tester.tap(_key('held-21-plate'));
      expect(tab.opened, [21]);

      await tester.tap(_key('tracker-epic-tab-talk'));
      await tester.pumpAndSettle();
      expect(onTalk(), isTrue);
      expect(_key('tracker-comment'), findsOneWidget);
      expect(_key('tracker-epic-view'), findsNothing);
      await tester.tap(_key('tracker-epic-tab-tasks'));
      await tester.pumpAndSettle();
      expect(onTasks(), isTrue);
      expect(tab.talks, [true, false]);
      await actionLog.flush();
      expect(
        [
          for (final line in said)
            if (line['event'] == 'epic_tab') (line['what'], line['item']),
        ],
        [('conversation', 13), ('tasks', 13)],
      );

      await reopen(tester, tab.book, talk: true);
      expect(onTalk(), isTrue);
    });

    testWidgets('speech names the tabs, the one shown and that the epic '
        'waits', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpEpic(tester, more: atGate);
      await tester.tap(_key('tracker-epic-tab-tasks'));
      await tester.pumpAndSettle();
      expect(
        find.semantics.byLabel('Tasks').evaluate().single.getSemanticsData(),
        isSemantics(label: 'Tasks', isButton: true, isSelected: true),
      );
      final talk = find.semantics.byLabel('Conversation, Waits for you');
      expect(talk, findsOne);
      tester.semantics.tap(talk);
      await tester.pumpAndSettle();
      expect(onTalk(), isTrue);
      handle.dispose();
    });

    // The view and the groups folded are the page's of the project.
    testWidgets("an epic's tasks turn their view and fold their groups in "
        "the layout of the project's page", (tester) async {
      final tab = await pumpEpic(tester);
      expect(_key('held-20-cells'), findsOneWidget);
      // At the end of the tabs' row, over the ends of the plates.
      expect(
        tester.getRect(_key('tracker-epic-view')).right,
        moreOrLessEquals(
          tester.getRect(_key('held-20-plate')).right,
          epsilon: 8,
        ),
      );
      await tester.tap(_key('held-view-full'));
      await tester.pumpAndSettle();
      expect(tab.page.value.epicViews, {13: HeldView.full});
      expect(tab.page.value.workingView, isNull);
      expect(_key('held-20-stages'), findsOneWidget);
      await tester.tap(find.text('Pending · 1'));
      await tester.pumpAndSettle();
      expect(tab.page.value.isFolded(TrackerEpicGroup.pending, 13), isTrue);
      expect(_key('held-21-plate'), findsNothing);
      await tester.tap(find.text('In progress · 1'));
      await tester.pumpAndSettle();
      expect(tab.page.value.isFolded(TrackerEpicGroup.working, 13), isTrue);
      expect(_key('held-20-plate'), findsNothing);
    });

    testWidgets('an epic that waits for the owner opens on its conversation, '
        'till they go from that wait to the tasks', (tester) async {
      final tab = await pumpEpic(
        tester,
        more: {
          ...atGate,
          ...asking([1, 2]),
        },
      );
      expect(onTalk(), isTrue);
      expect(_key('tracker-epic-tab-waits'), findsOneWidget);

      // Left on the tasks while it waits, it stays there for that wait.
      await tester.tap(_key('tracker-epic-tab-tasks'));
      await tester.pumpAndSettle();
      await reopen(tester, tab.book);
      expect(onTasks(), isTrue);
      expect(_key('tracker-epic-tab-waits'), findsOneWidget);
      // One of the questions answered is no new wait.
      await epicAgain(tester, 2, {
        ...atGate,
        ...asking([2]),
      });
      await reopen(tester, tab.book);
      expect(onTasks(), isTrue);
      // A new question is; it does not turn the tab under the hand.
      await epicAgain(tester, 3, {
        ...atGate,
        ...asking([2, 3]),
      });
      expect(onTasks(), isTrue);
      await reopen(tester, tab.book);
      expect(onTalk(), isTrue);

      // The gate handed over again is another wait.
      await tester.tap(_key('tracker-epic-tab-tasks'));
      await tester.pumpAndSettle();
      await epicAgain(tester, 4, {
        ...atGate,
        ...asking([2]),
        'wait_since': 9,
      });
      await reopen(tester, tab.book);
      expect(onTalk(), isTrue);

      // It waits no more: the owner's choice.
      await epicAgain(tester, 5, const {});
      await reopen(tester, tab.book);
      expect(onTasks(), isTrue);
      expect(_key('tracker-epic-tab-waits'), findsNothing);
    });

    testWidgets('an offer asked for shows the conversation, the choice of '
        'the tab kept', (tester) async {
      final tab = await pumpEpic(
        tester,
        more: asking([1]),
        entries: [
          {
            'at': '2026-11-19 15:53',
            'author': 'note',
            'text':
                'question 1 by claude: Which one?\noption: One\n'
                'option: Two',
          },
        ],
      );
      await tester.tap(_key('tracker-epic-tab-tasks'));
      await tester.pumpAndSettle();
      expect(onTasks(), isTrue);
      expect(tab.talks, [false]);

      // The pill of the heading.
      await tester.tap(find.byType(TrackerOffersPill).first);
      await tester.pumpAndSettle();
      expect(onTalk(), isTrue);
      expect(
        tab.book.offersAsked(trackerTabPath(_project, TrackerNumber(13))),
        isFalse,
      );

      // A row's or a card's.
      await tester.tap(_key('tracker-epic-tab-tasks'));
      await tester.pumpAndSettle();
      tab.book.askOffers(trackerTabPath(_project, TrackerNumber(13)));
      await tester.pumpAndSettle();
      expect(onTalk(), isTrue);
      expect(tab.talks, [false, false]);
    });

    testWidgets('a file let go over the tasks waits in the comment, shown', (
      tester,
    ) async {
      final tab = await pumpEpic(tester);
      final notes = '${scratch.path}/notes.txt';
      File(notes).writeAsStringSync('x');
      await tester.runAsync(() async {
        FileDrop.drop([notes], tester.getCenter(_key('tracker-task-drop')));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();
      expect(onTalk(), isTrue);
      expect(_key('tracker-file-waiting-0'), findsOneWidget);
      expect(tab.talks, isEmpty);
    });

    testWidgets('the words of a comment, where the feed was read and the '
        'replies listed outlive a look at the tasks', (tester) async {
      final entries = _entries(30);
      entries[29] = {
        'at': '2026-11-19 15:39',
        'author': 'owner',
        'text': '> 2026-11-19 15:33 · owner\n> entry 23\n\nanswer',
      };
      await pumpEpic(tester, talk: true, entries: entries);
      await tester.enterText(_key('tracker-comment'), 'half a word');
      await tester.pumpAndSettle();
      final feed = tester.state<TrackerFeedState>(find.byType(TrackerFeed));
      feed.widget.onUnfolded!(('2026-11-19 15:33', 'owner'));
      feed.goTo(10);
      await tester.pumpAndSettle();
      expect(feed.page!.entry(23)!.replyLines, hasLength(1));
      final at = feed.wordsOf(10)!.top;

      await tester.tap(_key('tracker-epic-tab-tasks'));
      await tester.pumpAndSettle();
      expect(onTasks(), isTrue);
      await tester.tap(_key('tracker-epic-tab-talk'));
      await tester.pumpAndSettle();
      expect(find.text('half a word'), findsOneWidget);
      final back = tester.state<TrackerFeedState>(find.byType(TrackerFeed));
      expect(back, isNot(same(feed)));
      expect(back.page!.entry(23)!.replyLines, hasLength(1));
      expect(back.wordsOf(10)!.top, moreOrLessEquals(at, epsilon: 1));
    });

    // The review of task 539, finding 1: the button is on the heading of
    // both tabs, and the tasks have no feed to show the words in.
    testWidgets("the owner's words asked for from the tasks open the "
        'conversation with them', (tester) async {
      final tab = await pumpEpic(
        tester,
        entries: [
          {
            'at': '2026-11-19 15:50',
            'author': 'owner',
            'text': 'make it blue',
            'typed': true,
          },
        ],
      );
      expect(onTasks(), isTrue);
      await tester.tap(_key('tracker-owner-words'));
      await tester.pumpAndSettle();
      expect(onTasks(), isFalse);
      expect(tab.talks, [true]);
      expect(feedText(tester), contains('make it blue'));

      // Left shown, they are asked for from the tasks again, not hidden.
      await tester.tap(_key('tracker-epic-tab-tasks'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-owner-words'));
      await tester.pumpAndSettle();
      expect(feedText(tester), contains('make it blue'));
      await tester.tap(_key('tracker-owner-words'));
      await tester.pumpAndSettle();
      expect(onTasks(), isFalse);
      expect(feedText(tester), isNot(contains('make it blue')));
    });

    testWidgets('a refusal stands in the heading over the tasks', (
      tester,
    ) async {
      final tab = await pumpEpic(tester);
      helper.refuse('tracker_change', code: 'tracker_failed', message: 'no');
      await tester.enterText(_key('tracker-task-title'), 'Another title');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(onTasks(), isTrue);
      expect(_key('tracker-task-problem'), findsOneWidget);
      expect(tab.talks, isEmpty);
    });

    testWidgets('an epic with no tasks says so once its archive is read', (
      tester,
    ) async {
      await pumpEpic(tester, tasks: const []);
      expect(find.text('The epic has no tasks'), findsOneWidget);
    });

    testWidgets('an epic whose archive cannot be read says why, not that it '
        'has no tasks', (tester) async {
      helper.refuse(
        'tracker_archive',
        code: 'tracker_archive_failed',
        message: 'no',
      );
      final epic = {..._item(isEpic: true), 'status': null};
      await pumpTab(
        tester,
        list: _list(items: [epic], archive: 'v1'),
        answer: {...task(isEpic: true), 'item': epic},
        epicTalk: false,
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(_key('tracker-working-archive-problem:$_project'), findsOneWidget);
      expect(_key('tracker-epic-none'), findsNothing);
    });

    // Task 245: the epic's own page wears its peak before its number, in
    // the number's colour, as its band over the Conversation does; the
    // peak once stood in the task plate's title, which no epic's page
    // draws, and nothing saw it missing.
    testWidgets("an epic's page wears its peak before its number", (
      tester,
    ) async {
      await pumpEpic(tester);
      final sign = find.descendant(
        of: _key('tracker-heading-name'),
        matching: _key('tracker-heading-sign'),
      );
      expect(sign, findsOneWidget);
      expect(tester.widget<AgentMark>(sign).sign, AgentSign.peak);
      final number = find.descendant(
        of: _key('tracker-heading-name'),
        matching: find.textContaining('#'),
      );
      expect(
        tester.getRect(sign).right,
        lessThanOrEqualTo(tester.getRect(number.first).left),
      );
      expect(
        tester.widget<AgentMark>(sign).color,
        tester.widget<Text>(number.first).style?.color,
      );
    });

    // «На странице задачи полоса эпика над ней без кнопки»: a task of an
    // epic stands under its epic's band, which opens the epic.
    testWidgets("a task of an epic stands under its epic's band", (
      tester,
    ) async {
      final epic = {
        ..._item(isEpic: true),
        'number': 7,
        'folder': '7-billing',
        'title': 'Billing',
        'status': null,
      };
      final row = {..._item(), 'epic': 7};
      final opened = <int>[];
      await pumpTab(
        tester,
        list: _list(items: [epic, row]),
        answer: {...task(), 'item': row},
        onOpenTask: opened.add,
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      final band = tester.getRect(_key('tracker-heading-epic-band'));
      expect(
        band.bottom,
        lessThan(tester.getRect(_key('tracker-heading-plate')).top),
      );
      expect(_key('tracker-epic-view'), findsNothing);
      // The plate in the epic's section draws its line, as a task in its
      // epic in the Conversation.
      expect(
        (tester
                    .widget<Container>(_key('tracker-heading-plate'))
                    .foregroundDecoration
                as BoxDecoration?)
            ?.border,
        isNotNull,
      );
      // The epic's number in its colour on the bar.
      expect(
        find.descendant(of: _key('tracker-tab-epic'), matching: find.text('7')),
        findsOneWidget,
      );
      // The epic's peak before its number on its band, and on the bar's
      // button in the number's colour (task 245).
      final bandSign = find.descendant(
        of: _key('tracker-heading-epic-band'),
        matching: _key('tracker-heading-epic-sign'),
      );
      expect(tester.widget<AgentMark>(bandSign).sign, AgentSign.peak);
      expect(
        tester.getRect(bandSign).left,
        lessThan(tester.getRect(_key('tracker-heading-epic-name')).left + 12),
      );
      final barSign = find.descendant(
        of: _key('tracker-tab-epic'),
        matching: _key('tracker-bar-epic-sign'),
      );
      expect(tester.widget<AgentMark>(barSign).sign, AgentSign.peak);
      expect(
        tester.widget<AgentMark>(barSign).color,
        tester
            .widget<Text>(
              find.descendant(
                of: _key('tracker-tab-epic'),
                matching: find.text('7'),
              ),
            )
            .style
            ?.color,
      );
      await tester.tap(_key('tracker-heading-epic-name'));
      // By all of the band, not its words alone; the task's own plate under
      // it opens nothing (task 541).
      await tester.tapAt(band.centerRight - const Offset(2, 0));
      await tester.pumpAndSettle();
      expect(opened, [7, 7]);
      await tester.tapAt(
        tester.getRect(_key('tracker-heading-plate')).bottomCenter -
            const Offset(0, 2),
      );
      await tester.pumpAndSettle();
      expect(opened, [7, 7]);
    });
  });

  group('the review the app runs (task 390)', () {
    Map<String, Object?> reviewing(Map<String, Object?> run) => {
      ..._item(status: 'working'),
      'stage': 'review',
      'review_run': {
        'id': 'r1',
        'stage': 'review',
        'brief': 2,
        'since': '2026-12-17T15:40:00+05:00',
        ...run,
      },
    };

    Future<List<String>> pumpReview(
      WidgetTester tester,
      Map<String, Object?> run, {
      String? log,
    }) async {
      final item = reviewing(run);
      helper.reply('review_stop', const {});
      helper.reply('review_again', const {});
      final (:opened, book: _) = await pumpTab(
        tester,
        answer: {...task(), 'item': item, 'review_log_path': ?log},
        list: _list(items: [item]),
      );
      return opened;
    }

    List<Map<String, Object?>> sent(String type) => [
      for (final request in helper.requests)
        if (request.type == type) request.payload,
    ];

    String barText(WidgetTester tester) => tester
        .widgetList<Text>(
          find.descendant(
            of: _key('tracker-review-bar'),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data)
        .join(' | ');

    testWidgets('going, it says who and how long; Log opens its log and '
        'Stop goes to the helper', (tester) async {
      await withClock(
        Clock.fixed(DateTime.parse('2026-12-17T15:52:00+05:00')),
        () async {
          final log = '${scratch.path}/r1.log';
          final opened = await pumpReview(tester, {
            'phase': 'reviewer',
            'step': 'reviewer',
            'agent': {
              'vendor': 'codex',
              'model': 'gpt-6.3-astra',
              'effort': 'high',
            },
          }, log: log);
          expect(
            barText(tester),
            'Review | codex gpt-6.3-astra high | 12 min | Log | Stop',
          );
          await tester.tap(_key('tracker-review-log'));
          await tester.pumpAndSettle();
          expect(opened, [log]);
          await tester.tap(_key('tracker-review-stop'));
          await tester.pumpAndSettle();
          expect(sent('review_stop'), [
            {'project': _project, 'number': 13},
          ]);
          expect(_key('tracker-review-again'), findsNothing);
        },
      );
    });

    testWidgets("the judge's step says how many findings it has, and no log "
        'is offered without one', (tester) async {
      await withClock(
        Clock.fixed(DateTime.parse('2026-12-17T15:43:00+05:00')),
        () async {
          await pumpReview(tester, {
            'phase': 'judge',
            'step': 'judge',
            'agent': {'vendor': 'claude', 'model': 'opus', 'effort': 'high'},
            'found': 5,
          });
          expect(
            barText(tester),
            "Judge | claude opus high | 3 min | the reviewer's findings: 5 "
            '| Stop',
          );
          expect(_key('tracker-review-log'), findsNothing);
        },
      );
    });

    testWidgets('waiting for a limit, it says till when and who is out; '
        'Try now begins it again', (tester) async {
      final until = DateTime.parse('2026-12-17T18:40:00+05:00');
      await pumpReview(tester, {
        'phase': 'waiting',
        'step': 'reviewer',
        'until': '2026-12-17T18:40:00+05:00',
        'out': [
          {
            'agent': {'vendor': 'codex'},
            'why': 'limit',
            'until': '2026-12-17T18:40:00+05:00',
          },
          {
            'agent': {'vendor': 'claude', 'model': 'opus'},
            'why': 'limit',
          },
        ],
      });
      final at = formatClockTime(_en, until);
      expect(
        barText(tester),
        'The review waits for a limit till $at | codex: limit spent '
        '| claude: limit spent | Try now',
      );
      final head = tester.widget<Text>(
        find.descendant(
          of: _key('tracker-review-head'),
          matching: find.byType(Text),
        ),
      );
      expect(head.style?.color, isNot(_errorColour(tester)));
      await tester.tap(_key('tracker-review-again'));
      await tester.pumpAndSettle();
      expect(sent('review_again'), [
        {'project': _project, 'number': 13},
      ]);
    });

    testWidgets('with nobody left it calls the owner, and Try again begins '
        'it again', (tester) async {
      await pumpReview(tester, {
        'phase': 'waiting',
        'step': 'judge',
        'out': [
          {
            'agent': {'vendor': 'codex'},
            'why': 'login',
          },
          {
            'agent': {'vendor': 'claude'},
            'why': 'bad_report',
          },
          {
            'agent': {'vendor': 'claude', 'model': 'sonnet'},
            'why': 'bad_report',
          },
        ],
      }, log: '${scratch.path}/r1.log');
      expect(
        barText(tester),
        'Nobody is left to run the review | codex: not logged in '
        '| claude: report unreadable | Log | Try again',
      );
      final head = tester.widget<Text>(
        find.descendant(
          of: _key('tracker-review-head'),
          matching: find.byType(Text),
        ),
      );
      expect(head.style?.color, _errorColour(tester));
      await tester.tap(_key('tracker-review-again'));
      await tester.pumpAndSettle();
      expect(sent('review_again'), hasLength(1));
    });

    testWidgets('stopped, it says when, and Start again begins it again; a '
        'refusal is said in the tab', (tester) async {
      final since = DateTime.parse('2026-12-17T15:40:00+05:00');
      await pumpReview(tester, {'phase': 'stopped', 'step': 'reviewer'});
      expect(
        barText(tester),
        'You stopped the review | at ${formatClockTime(_en, since)} '
        '| Start again',
      );
      helper.refuse(
        'review_again',
        code: 'tracker_stage_stale',
        message: 'It stands no more.',
      );
      await tester.tap(_key('tracker-review-again'));
      await tester.pumpAndSettle();
      expect(
        find.text(_en.trackerRefused('tracker_stage_stale')),
        findsOneWidget,
      );
    });

    testWidgets('once its result is written there is no bar', (tester) async {
      await pumpReview(tester, {'phase': 'judged', 'step': 'judge'});
      expect(_key('tracker-review-bar'), findsNothing);
    });
  });

  group('a periodic task (task 84)', () {
    /// Routine `@mail`: its header with [more] over an open one run by a
    /// command every 30 minutes, its next run ahead.
    Map<String, Object?> routineItem([Map<String, Object?> more = const {}]) =>
        {
          ..._item(),
          'number': 0,
          'key': 'mail',
          'folder': 'routines/mail',
          'status': null,
          'is_routine': true,
          'routine': {
            'status': 'open',
            'rule': 'every 30m',
            'next': '2026-12-14T09:30:00+05:00',
            'runner': 'command',
            'command': 'tool/mail.sh',
            'limit': 600,
            'runs': 2,
            ...more,
          },
        };

    /// Its tab's answer: two runs, the older one's log gone, the newer
    /// one's at [log].
    Map<String, Object?> routineTask(
      String log, {
      Map<String, Object?> more = const {},
      bool commandChanged = false,
      String? script,
    }) => {
      ...task(entries: const []),
      'item': routineItem(more),
      'runs': [
        {
          'id': 'mail-1',
          'started': '2026-12-14T08:30:00+05:00',
          'ended': '2026-12-14T08:31:00+05:00',
          'by': 'schedule',
          'outcome': 'nothing',
          'log': 'mail-1',
        },
        {
          'id': 'mail-2',
          'started': '2026-12-14T09:00:00+05:00',
          'ended': '2026-12-14T09:03:00+05:00',
          'by': 'owner',
          'outcome': 'found',
          'report': 'one letter',
          'log': 'mail-2',
          'log_path': log,
        },
      ],
      'command_changed': commandChanged,
      'script': ?script,
      'script_print': ?(script == null ? null : 'print of $script'),
    };

    Future<({List<String> opened, TrackerBook book})> pumpRoutine(
      WidgetTester tester, {
      Map<String, Object?> more = const {},
      bool commandChanged = false,
      String? script,
    }) {
      final log = '${scratch.path}/mail-2.log';
      File(log).writeAsStringSync('one letter\n');
      helper.reply('routine_run', const {});
      final tab = pumpTab(
        tester,
        ref: const TrackerRoutineKey('mail'),
        answer: routineTask(
          log,
          more: more,
          commandChanged: commandChanged,
          script: script,
        ),
        list: _list(items: const [], routines: [routineItem(more)]),
      );
      // A change answers with the list still holding it.
      helper.reply(
        'tracker_change',
        _list(revision: 2, items: const [], routines: [routineItem(more)]),
      );
      return tab;
    }

    /// Task [number] of the list, open, that routine [origin]'s runs added
    /// when there is one.
    Map<String, Object?> taskOf(
      int number, {
      String? origin = 'mail',
      String? status = 'working',
      String? closed,
      String created = '2026-11-19T15:40:00+05:00',
    }) => {
      ..._item(),
      'number': number,
      'folder': '$number-t',
      'title': 'Task $number',
      'status': status,
      'stage': 'build',
      'entered': ['build'],
      'closed': closed,
      'created': created,
      'routine_origin': ?origin,
    };

    /// The archive's row of task [number], closed, of routine [origin].
    Map<String, Object?> rowOf(int number, String? origin) => {
      ..._archivedRow(number, 'Task $number', 'done/$number-t'),
      'routine': ?origin,
    };

    Finder inTasks(String key) => find.descendant(
      of: _key('tracker-periodic-tasks'),
      matching: _key(key),
    );

    // Task 439: «на вкладке сценария видны запуски и лента, но нет списка
    // задач, которые завели его запуски».
    testWidgets('its tab lists the tasks its runs added, the closed ones '
        'first, each by number, and a press opens one', (tester) async {
      final log = '${scratch.path}/mail-2.log';
      File(log).writeAsStringSync('one letter\n');
      archiveOf({
        'v1': [rowOf(19, 'mail'), rowOf(17, 'mail'), rowOf(18, 'other')],
      });
      final items = [
        taskOf(24),
        // Made during run mail-2, 09:00 to 09:03.
        taskOf(21, created: '2026-12-14T09:02:00+05:00'),
        taskOf(22, origin: 'other'),
        taskOf(23, origin: null),
        // Closed, not yet in the archive.
        taskOf(20, status: 'done', closed: '2026-12-14T10:00:00+05:00'),
      ];
      final opened = <int>[];
      await pumpTab(
        tester,
        ref: const TrackerRoutineKey('mail'),
        answer: routineTask(log),
        list: {
          ..._list(items: items, routines: [routineItem()], archive: 'v1'),
        },
        onOpenTask: opened.add,
      );
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: _key('tracker-periodic-tasks'),
          matching: find.text('Tasks · 5'),
        ),
        findsOneWidget,
      );
      final keys = tester
          .widgetList(
            find.descendant(
              of: _key('tracker-periodic-tasks'),
              matching: find.byWidgetPredicate(
                (widget) =>
                    '${widget.key}'.contains('tracker-archived-task-') ||
                    RegExp(r'held-\d+-line-plate').hasMatch('${widget.key}'),
              ),
            ),
          )
          .map((widget) => (widget.key! as ValueKey<String>).value)
          .toList();
      expect(keys, [
        'tracker-archived-task-17',
        'tracker-archived-task-19',
        'tracker-archived-task-20',
        'held-21-line-plate',
        'held-24-line-plate',
      ], reason: "another routine's tasks and a task of none stay out");

      // When the run that added it began, before its title in its tip:
      // «пусть только время и поставь его в начале, до текста» (the owner
      // on its trial); the moment
      // it was made when no run the tab has holds it.
      String tip(String key) => tester
          .widget<Tooltip>(
            find
                .ancestor(of: inTasks(key), matching: find.byType(Tooltip))
                .first,
          )
          .message!;
      String near(String at) =>
          formatTimeNear(_en, DateTime.parse(at), now: clock.now());
      expect(
        tip('held-21-line-plate'),
        startsWith('#21 ${near('2026-12-14T09:00:00+05:00')} · Task 21'),
      );
      expect(
        tip('tracker-archived-task-17'),
        '${near('2026-11-19T15:40:00+05:00')} · Task 17',
      );

      await tester.tap(inTasks('tracker-archived-task-17'));
      await tester.tap(inTasks('held-21-line-plate'));
      await tester.pumpAndSettle();
      expect(opened, [17, 21]);

      // Task 21 closes while the tab is open: a chip of its own accord.
      archiveOf({
        'v2': [
          rowOf(19, 'mail'),
          rowOf(17, 'mail'),
          rowOf(18, 'other'),
          rowOf(21, 'mail'),
        ],
      });
      helper.reply(
        'tracker_list',
        _list(
          revision: 3,
          items: [
            taskOf(24),
            taskOf(22, origin: 'other'),
          ],
          routines: [routineItem()],
          archive: 'v2',
        ),
      );
      await tester.runAsync(() async {
        helper.publish(_snapshot(3));
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
      expect(inTasks('tracker-archived-task-21'), findsOneWidget);
      expect(inTasks('held-21-line-plate'), findsNothing);
      expect(inTasks('tracker-archived-task-20'), findsNothing);
    });

    testWidgets('a routine whose runs added no task shows no tasks', (
      tester,
    ) async {
      final (opened: _, book: _) = await pumpRoutine(tester);
      expect(_key('tracker-periodic-runs'), findsOneWidget);
      expect(_key('tracker-periodic-tasks'), findsNothing);
    });

    // The review of its design, finding 1: in a low window the runs, the
    // tasks and a long comment pushed the feed past the tab's bottom.
    testWidgets('its tasks stand four lines high at most, and a quarter of '
        'a low tab', (tester) async {
      final log = '${scratch.path}/mail-2.log';
      File(log).writeAsStringSync('one letter\n');
      final items = [for (var n = 20; n < 60; n++) taskOf(n)];
      Future<double> height(Size size) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        await pumpTab(
          tester,
          ref: const TrackerRoutineKey('mail'),
          answer: routineTask(log),
          list: _list(items: items, routines: [routineItem()]),
        );
        return tester
            .getSize(
              find
                  .descendant(
                    of: _key('tracker-periodic-tasks'),
                    matching: find.byType(SingleChildScrollView),
                  )
                  .first,
            )
            .height;
      }

      addTearDown(tester.view.reset);
      final tall = await height(const Size(800, 1000));
      expect(tall, lessThanOrEqualTo(4 * (12 * 1.4 + 4) + 0.5));
      expect(tall, greaterThan(40), reason: 'more lines than it shows');
      final low = await height(const Size(800, 320));
      expect(low, lessThanOrEqualTo(320 / 4));
      expect(low, lessThan(tall));
    });

    // The review of task 439, round 1, finding 2: a task the run going on
    // added, while it goes on, named the run before it, a missed one whose
    // line ends when the run catching up begins. Its tip names the start
    // of the run going on.
    testWidgets('a task the run going on added names its start in its tip', (
      tester,
    ) async {
      final log = '${scratch.path}/mail-2.log';
      File(log).writeAsStringSync('one letter\n');
      final answer = routineTask(
        log,
        more: const {
          'run': 'mail-4',
          'phase': 'command',
          'run_started': '2026-12-14T10:05:00+05:00',
        },
      );
      await pumpTab(
        tester,
        ref: const TrackerRoutineKey('mail'),
        answer: {
          ...answer,
          'runs': [
            ...(answer['runs']! as List),
            {
              'id': 'mail-3',
              'started': '2026-12-14T09:30:00+05:00',
              'ended': '2026-12-14T10:05:00+05:00',
              'by': 'schedule',
              'outcome': 'missed',
            },
          ],
        },
        list: _list(
          items: [taskOf(30, created: '2026-12-14T10:05:30+05:00')],
          routines: [routineItem()],
        ),
      );
      final tip = tester
          .widget<Tooltip>(
            find
                .ancestor(
                  of: find.descendant(
                    of: _key('tracker-periodic-tasks'),
                    matching: _key('held-30-line-plate'),
                  ),
                  matching: find.byType(Tooltip),
                )
                .first,
          )
          .message!;
      final near = formatTimeNear(
        _en,
        DateTime.parse('2026-12-14T10:05:00+05:00'),
        now: clock.now(),
      );
      expect(tip, startsWith('#30 $near · Task 30'));
    });

    // The review of task 439, round 1, finding 1: in a low tab the runs,
    // the tasks and a comment of eight lines left the feed no room, and
    // the field's bottom went past the tab's. The tasks give way: half the
    // room under the runs at most, the field whole within the tab.
    testWidgets('its tasks give way to the feed and a long comment in a '
        'low tab', (tester) async {
      final log = '${scratch.path}/mail-2.log';
      File(log).writeAsStringSync('one letter\n');
      final items = [for (var n = 20; n < 60; n++) taskOf(n)];
      tester.view.physicalSize = const Size(800, 420);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpTab(
        tester,
        ref: const TrackerRoutineKey('mail'),
        answer: routineTask(log),
        list: _list(items: items, routines: [routineItem()]),
      );
      await tester.enterText(
        _key('tracker-comment'),
        [for (var n = 1; n <= 8; n++) 'line $n'].join('\n'),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final tasks = tester.getRect(_key('tracker-periodic-tasks'));
      final feed = tester.getRect(_key('tracker-feed'));
      final field = tester.getRect(_key('tracker-comment'));
      expect(feed.height, greaterThanOrEqualTo(tasks.height));
      expect(feed.height, greaterThan(20));
      expect(field.bottom, lessThanOrEqualTo(420));
    });

    // Task 324: its header and the plate over a console wear its violet
    // alarm clock, which takes no press.
    testWidgets('its header wears its violet alarm clock, and its plate '
        'the clock and its key', (tester) async {
      final (opened: _, :book) = await pumpRoutine(tester);
      final sign = tester.widget<AgentMark>(_key('tracker-periodic-sign'));
      // A repeating one's arrows (task 393).
      expect(sign.sign, AgentSign.repeat);
      expect(sign.color, trackerRoutineColour(Brightness.light));

      final words = lookupAppLocalizations(const Locale('en'));
      final held = trackerTabHeld(
        words,
        book,
        trackerTabPath(_project, const TrackerRoutineKey('mail')),
      )!;
      expect(held.routine, isTrue);
      expect(held.ref, '@mail');
    });

    // Task 426: its folder is its key, which takes no rename.
    testWidgets('its bar says its key, @mail, and opens no field of its '
        'folder', (tester) async {
      await pumpRoutine(tester);
      expect(
        tester.widget<Text>(_key('tracker-task-folder-name')).data,
        '@mail',
      );
      expect(
        tester
            .widget<TrackerBarButton>(_key('tracker-task-folder-button'))
            .onTap,
        isNull,
      );
    });

    testWidgets('its bar says its rule, command and limit, and its runs '
        'stand over the feed, the newest first', (tester) async {
      final (:opened, book: _) = await pumpRoutine(tester);

      expect(_key('tracker-periodic-sign'), findsOneWidget);
      expect(
        find.descendant(
          of: _key('tracker-periodic-rule'),
          matching: find.text('every 30 min'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('tracker-periodic-runner'),
          matching: find.text('tool/mail.sh'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('tracker-periodic-limit'),
          matching: find.text('10 min'),
        ),
        findsOneWidget,
      );
      // No stages and no status of a task.
      expect(_key('tracker-task-type-sign'), findsNothing);
      expect(_key('tracker-stage-line'), findsNothing);

      final rows = tester
          .widgetList<PlainPress>(
            find.descendant(
              of: _key('tracker-periodic-runs'),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is PlainPress &&
                    '${widget.key}'.contains('tracker-periodic-run-mail-'),
              ),
            ),
          )
          .map((row) => '${row.key}')
          .toList();
      expect(rows, [
        "[<'tracker-periodic-run-mail-2'>]",
        "[<'tracker-periodic-run-mail-1'>]",
      ]);
      expect(
        find.descendant(
          of: _key('tracker-periodic-run-mail-2'),
          matching: find.textContaining('3 min · run now · found: one letter'),
        ),
        findsOneWidget,
      );
      expect(_key('tracker-periodic-run-log-gone-mail-1'), findsOneWidget);
      expect(find.text('log deleted'), findsOneWidget);

      await tester.tap(_key('tracker-periodic-run-mail-2'));
      await tester.pumpAndSettle();
      expect(opened, ['${scratch.path}/mail-2.log']);
    });

    testWidgets('its buttons send the owner\'s changes', (tester) async {
      await pumpRoutine(tester);
      expect(_key('tracker-periodic-resume'), findsNothing);
      expect(_key('tracker-periodic-allow'), findsNothing);

      await tester.tap(_key('tracker-periodic-pause'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'routine',
        'routine': 'mail',
        'action': 'pause',
      });

      await tester.tap(_key('tracker-periodic-run-now'));
      await tester.pumpAndSettle();
      expect(
        [
          for (final request in helper.requests)
            if (request.type == 'routine_run') request.payload,
        ],
        [
          {'project': _project, 'routine': 'mail'},
        ],
      );

      await tester.tap(_key('tracker-periodic-close'));
      await tester.pumpAndSettle();
      await tester.tap(_key('tracker-periodic-close-dropped'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'routine',
        'routine': 'mail',
        'action': 'close',
        'status': 'dropped',
      });
    });

    testWidgets('one on events names what started each run, and says what '
        'keeps it waiting (task 383)', (tester) async {
      const rule = 'on low_power_mode:began,ended network_gone:began';
      final answer = routineTask(
        '${scratch.path}/none.log',
        more: {'rule': rule, 'next': null},
      );
      answer['runs'] = [
        {
          'id': 'mail-3',
          'started': '2026-12-14T09:00:00+05:00',
          'ended': '2026-12-14T09:03:00+05:00',
          'by': 'event',
          'outcome': 'nothing',
          'events': [
            {
              'kind': 'low_power_mode',
              'moment': 'began',
              'at': '2026-12-14T08:59:58+05:00',
            },
          ],
          'events_more': 2,
        },
      ];
      await pumpTab(
        tester,
        ref: const TrackerRoutineKey('mail'),
        answer: answer,
        list: _list(
          items: const [],
          routines: [
            routineItem({'rule': rule, 'next': null}),
          ],
        ),
      );
      final run = find.descendant(
        of: _key('tracker-periodic-run-mail-3'),
        matching: find.textContaining('Low Power Mode: began and 2 more'),
      );
      expect(run, findsOneWidget);
      expect(_key('tracker-periodic-trouble-0'), findsNothing);
      expect(_key('tracker-periodic-run-note'), findsNothing);

      final next = DateTime.now().add(const Duration(minutes: 5));
      await answered(
        tester,
        () async => helper.publish(
          _snapshot(1)
            ..['routine_tasks'] = [
              {
                'project': _project,
                'key': 'mail',
                'title': 'Mail',
                'status': 'open',
                'runner': 'command',
                'rule': rule,
                'next': next.toUtc().toIso8601String(),
                'deaf': {'network_gone': 'off'},
                'not_written': 'No space left on device',
              },
            ],
        ),
      );
      String trouble(int index) =>
          tester.widget<Text>(_key('tracker-periodic-trouble-$index')).data!;
      expect(trouble(0), contains('No space left on device'));
      expect(trouble(1), startsWith('Will not come, off in the settings'));
      expect(
        find.descendant(
          of: _key('tracker-periodic-run-note'),
          matching: find.textContaining('next '),
        ),
        findsOneWidget,
      );
    });

    testWidgets('its run is paused and goes on from the bar, as the snapshot '
        'has it (task 152)', (tester) async {
      helper.reply('routine_pause_run', const {'paused': true});
      await pumpRoutine(
        tester,
        more: {'run': 'mail-3', 'phase': 'command', 'when': 'away'},
      );
      Map<String, Object?> live(Map<String, Object?> more) =>
          _snapshot(1)
            ..['routine_tasks'] = [
              {
                'project': _project,
                'key': 'mail',
                'title': 'Mail',
                'status': 'open',
                'runner': 'command',
                'phase': 'command',
                'run': 'mail-3',
                ...more,
              },
            ];
      // A header alone says nothing of it.
      expect(_key('tracker-periodic-pause-run'), findsNothing);
      expect(_headingPill(tester).words, 'RUNNING');

      await answered(
        tester,
        () async => helper.publish(live({'pausable': true, 'lowered': true})),
      );
      expect(find.text('running quietly'), findsOneWidget);
      // The schedule's own Pause stays beside it.
      expect(_key('tracker-periodic-pause'), findsOneWidget);
      helper.hold('routine_pause_run');
      await tester.ensureVisible(_key('tracker-periodic-pause-run'));
      await tester.tap(_key('tracker-periodic-pause-run'));
      await tester.pumpAndSettle();
      // Before the helper answers: a second press would let it go on.
      expect(_headingPill(tester).words, 'RUN PAUSED');
      expect(_key('tracker-periodic-pause-run'), findsNothing);
      expect(_key('tracker-periodic-go-on'), findsOneWidget);
      await answered(tester, () async => helper.letGo('routine_pause_run'));
      expect(helper.requests.last.type, 'routine_pause_run');
      expect(helper.requests.last.payload, {
        'project': _project,
        'routine': 'mail',
        'run': 'mail-3',
        'paused': true,
      });

      await answered(
        tester,
        () async => helper.publish(
          live({
            'pausable': true,
            'paused': {
              'by': ['owner'],
              'since': '2026-12-14T09:10:00Z',
            },
          }),
        ),
      );
      expect(_headingPill(tester).words, 'RUN PAUSED');
      expect(_key('tracker-periodic-pause-run'), findsNothing);
      helper.refuse('routine_pause_run', code: 'cannot_pause', message: 'no');
      await tester.ensureVisible(_key('tracker-periodic-go-on'));
      await tester.tap(_key('tracker-periodic-go-on'));
      await tester.pumpAndSettle();
      expect(helper.requests.last.payload['paused'], false);
      expect(
        find.text('The run can\'t be paused, or it is over.'),
        findsOneWidget,
      );
      // Refused: it stands as it stood.
      expect(_headingPill(tester).words, 'RUN PAUSED');
      expect(_key('tracker-periodic-go-on'), findsOneWidget);
    });

    testWidgets('a closed one says its state solid, as the others do '
        '(task 499)', (tester) async {
      await pumpRoutine(tester, more: {'status': 'done', 'next': null});
      expect(_headingPill(tester).words, _en.trackerStatusPill('done'));
      expect(_headingPill(tester).onPlate, isTrue);
    });

    testWidgets('a paused one has Resume and Run now, and no Pause', (
      tester,
    ) async {
      await pumpRoutine(tester, more: {'status': 'paused', 'next': null});
      // Run now runs a paused one once (task 393).
      expect(_key('tracker-periodic-run-now'), findsOneWidget);
      expect(_key('tracker-periodic-once-at'), findsNothing);
      expect(_key('tracker-periodic-pause'), findsNothing);
      expect(_key('tracker-periodic-next'), findsNothing);
      expect(_headingPill(tester).words, 'PAUSED');

      await tester.tap(_key('tracker-periodic-resume'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'routine',
        'routine': 'mail',
        'action': 'resume',
      });
    });

    // Task 393: a routine of one run.
    Iterable<String> barButtons() => [
      for (final key in [
        'tracker-periodic-run-now',
        'tracker-periodic-once-at',
        'tracker-periodic-next',
        'tracker-periodic-pause',
        'tracker-periodic-resume',
      ])
        if (find.byKey(ValueKey(key)).evaluate().isNotEmpty) key,
    ];
    const once = {'rule': 'once 2026-12-20 09:00', 'zone': 'Asia/Almaty'};
    for (final (state, more, buttons) in [
      (
        'open',
        {...once, 'runs': 0},
        [
          'tracker-periodic-run-now',
          'tracker-periodic-once-at',
          'tracker-periodic-pause',
        ],
      ),
      (
        'paused',
        {...once, 'status': 'paused', 'next': null},
        [
          'tracker-periodic-run-now',
          'tracker-periodic-once-at',
          'tracker-periodic-resume',
        ],
      ),
      (
        'stopped',
        {...once, 'status': 'stopped', 'next': null},
        ['tracker-periodic-run-now', 'tracker-periodic-once-at'],
      ),
      (
        'running',
        {...once, 'run': 'mail-3', 'phase': 'command'},
        ['tracker-periodic-pause'],
      ),
    ]) {
      testWidgets('a routine of one run $state has $buttons', (tester) async {
        await pumpRoutine(tester, more: more);
        expect(barButtons(), buttons);
        // The rule's sign is the alarm clock of one run, not the arrows.
        expect(
          tester
              .widget<AgentMark>(
                find.descendant(
                  of: _key('tracker-periodic-rule'),
                  matching: find.byType(AgentMark),
                ),
              )
              .sign,
          AgentSign.alarm,
        );
        // So is its header's (task 393).
        expect(
          tester.widget<AgentMark>(_key('tracker-periodic-sign')).sign,
          AgentSign.alarm,
        );
      });
    }

    testWidgets('a repeating one wears the arrows on its rule', (tester) async {
      await pumpRoutine(tester);
      expect(
        tester
            .widget<AgentMark>(
              find.descendant(
                of: _key('tracker-periodic-rule'),
                matching: find.byType(AgentMark),
              ),
            )
            .sign,
        AgentSign.repeat,
      );
      expect(_key('tracker-periodic-once-at'), findsNothing);
    });

    test('a moment of one run chosen anew goes with no zone, the Mac\'s '
        'the form judged it by; a kept one keeps its own (the review of task '
        '393)', () {
      withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () {
        final form = RoutineSettingsForm(
          from: const TrackerRoutine(
            status: RoutineStatus.open,
            runner: RoutineRunner.command,
            rule: 'once 2026-12-21 09:00',
            zone: 'Asia/Almaty',
            command: 'tool/x.sh',
          ),
        );
        addTearDown(form.dispose);
        expect(form.draft().toJson(), containsPair('zone', 'Asia/Almaty'));
        form.changeChoice((now) => now.copyWith(hour: 10));
        expect(
          form.draft().toJson(),
          containsPair('rule', 'once 2026-12-21 10:00'),
        );
        expect(form.draft().toJson().containsKey('zone'), isFalse);
      });
    });

    testWidgets('New time sends the moment chosen as the rule of one run, '
        'and takes none that has passed', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () async {
        await pumpRoutine(
          tester,
          more: {
            'rule': 'once 2026-12-20 09:00',
            'zone': 'Asia/Almaty',
            'status': 'stopped',
            'next': null,
          },
        );
        await tester.tap(_key('tracker-periodic-once-at'));
        await tester.pumpAndSettle();
        // Its moment passed: the first whole hour an hour on.
        expect(find.text('16:00'), findsOneWidget);
        expect(_key('periodic-once-at-past'), findsNothing);
        await tester.tap(_key('periodic-once-at-set'));
        await tester.pumpAndSettle();
        expect(changes().last, {
          'kind': 'routine',
          'routine': 'mail',
          'action': 'once_at',
          'rule': 'once 2026-12-20 16:00',
          // The Mac's moment, as the dialog judged it: no zone, the
          // helper's, not the header's Almaty (the review of task 393).
        });

        // Today at an hour gone: refused in the dialog.
        await tester.tap(_key('tracker-periodic-once-at'));
        await tester.pumpAndSettle();
        await tester.tap(_key('periodic-settings-at-time'));
        await tester.pumpAndSettle();
        // The picker's own input: typed hour and minute, then OK.
        await tester.tap(find.byIcon(Icons.keyboard_outlined));
        await tester.pumpAndSettle();
        final fields = find.descendant(
          of: find.byType(TimePickerDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.at(0), '12');
        await tester.enterText(fields.at(1), '00');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(_key('periodic-once-at-past'), findsOneWidget);
        final set = tester.widget<FilledButton>(_key('periodic-once-at-set'));
        expect(set.onPressed, isNull);
      });
    });

    testWidgets('a command changed past the window waits for Allow, which '
        'saves the settings it has', (tester) async {
      await pumpRoutine(tester, commandChanged: true);
      expect(_key('tracker-periodic-run-now'), findsNothing);
      expect(_headingPill(tester).words, 'NEEDS ALLOW');
      // Solid, as in the panel (task 499).
      expect(_headingPill(tester).onPlate, isTrue);
      expect(tipOf(tester, 'tracker-periodic-allow'), contains('tool/mail.sh'));

      await tester.tap(_key('tracker-periodic-allow'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'routine',
        'routine': 'mail',
        'action': 'settings',
        'settings': {
          'rule': 'every 30m',
          'runner': 'command',
          'command': 'tool/mail.sh',
          'limit': 600,
        },
      });
    });

    testWidgets('Allow of a task with a script shows the script first: '
        'leaving the dialog allows nothing (question 20)', (tester) async {
      await pumpRoutine(
        tester,
        commandChanged: true,
        script: 'echo checking mail\n',
      );
      final sent = changes().length;
      await tester.tap(_key('tracker-periodic-allow'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(_key('periodic-allow-script-text')).data,
        'echo checking mail\n',
      );
      expect(
        tester.widget<Text>(_key('periodic-allow-command-text')).data,
        'tool/mail.sh',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(changes(), hasLength(sent), reason: 'Cancel allows nothing');

      await tester.tap(_key('tracker-periodic-allow'));
      await tester.pumpAndSettle();
      await tester.tap(_key('periodic-allow-script'));
      await tester.pumpAndSettle();
      expect(changes().last, containsPair('action', 'settings'));
      // What the owner read is what is allowed: its print goes back.
      expect(
        changes().last,
        containsPair('script_print', 'print of echo checking mail\n'),
      );
    });

    // Codex review of task 522, round 2, finding 1: a place put into the
    // header while the owner read the script was allowed unseen.
    for (final (place, shown) in [
      (null, findsNothing),
      ('terminal', findsOneWidget),
    ]) {
      testWidgets('Allow of a command run by hand says where it goes, and '
          'allows that alone: ${place ?? 'background'}', (tester) async {
        await pumpRoutine(
          tester,
          commandChanged: true,
          script: 'echo checking mail\n',
          more: {'rule': 'manual', 'next': null, 'place': ?place},
        );
        await tester.tap(_key('tracker-periodic-allow'));
        await tester.pumpAndSettle();
        expect(_key('periodic-allow-place-text'), shown);
        expect(_key('periodic-allow-place-was'), findsNothing);
        await tester.tap(_key('periodic-allow-script'));
        await tester.pumpAndSettle();
        expect(changes().last['settings'], containsPair('place', place));
      });
    }

    // The review of task 363: the command and the script were fields of
    // their own, which the dialog's selection passed over: «Copy» gave the
    // labels alone.
    testWidgets('the dialog of Allow is copied with its command and its '
        'script, and each of them by itself', (tester) async {
      final words = lookupAppLocalizations(const Locale('en'));
      // Wider than the dialog: broken over two rows, it is copied as one.
      const command =
          'tool/mail.sh --to somebody --subject letters --since yesterday '
          '--until now';
      await pumpRoutine(
        tester,
        more: {'command': command},
        commandChanged: true,
        script: 'echo checking mail\necho done',
      );
      await tester.tap(_key('tracker-periodic-allow'));
      await tester.pumpAndSettle();
      final script = _key('periodic-allow-script-text');
      expect(
        await copiedWhole(tester, script),
        '${words.trackerRoutineAllowScriptTitle}\n'
        '${words.trackerRoutineCommandLabel}\n'
        '$command\n'
        '${words.trackerRoutineAllowScriptText}\n'
        'echo checking mail\n'
        'echo done',
      );
      for (final (key, said) in [
        ('periodic-allow-command-text', command),
        ('periodic-allow-script-text', 'echo checking mail\necho done'),
      ]) {
        final at = tester.getRect(_key(key));
        expect(
          await copiedByDrag(
            tester,
            script,
            from: at.topLeft + const Offset(1, 2),
            to: at.bottomRight - const Offset(1, 2),
          ),
          said,
          reason: key,
        );
      }
    });

    testWidgets('settings saved on a task whose script waits for Allow '
        'show the script first; leaving it saves them allowing no script '
        '(review round 1)', (tester) async {
      await pumpRoutine(
        tester,
        commandChanged: true,
        script: 'echo checking mail\n',
      );
      Future<void> save() async {
        await tester.tap(_key('tracker-periodic-rule'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(_key('periodic-settings-save'));
        await tester.tap(_key('periodic-settings-save'));
        await tester.pumpAndSettle();
      }

      await save();
      expect(_key('periodic-allow-script-text'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(changes().last, containsPair('action', 'settings'));
      expect(
        changes().last.containsKey('script_print'),
        isFalse,
        reason: 'a script not read is not allowed',
      );

      await save();
      await tester.tap(_key('periodic-allow-script'));
      await tester.pumpAndSettle();
      expect(
        changes().last,
        containsPair('script_print', 'print of echo checking mail\n'),
      );
    });

    testWidgets('the settings of a routine of one run whose moment passed '
        'save another limit; a moment of today gone is refused (task 393)', (
      tester,
    ) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () async {
        await pumpRoutine(
          tester,
          more: {
            'rule': 'once 2026-12-20 09:00',
            'zone': 'Asia/Almaty',
            'status': 'stopped',
            'next': null,
          },
        );
        await tester.tap(_key('tracker-periodic-limit'));
        await tester.pumpAndSettle();
        expect(_key('periodic-settings-bad'), findsNothing);
        await tester.ensureVisible(_key('periodic-settings-limit'));
        await tester.tap(_key('periodic-settings-limit'));
        await tester.pumpAndSettle();
        await tester.tap(
          _key('periodic-settings-limit-30').last,
          // The menu's list stands over the item it scrolled to.
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
        await tester.ensureVisible(_key('periodic-settings-save'));
        await tester.tap(_key('periodic-settings-save'));
        await tester.pumpAndSettle();
        expect(changes().last['settings'], {
          'rule': 'once 2026-12-20 09:00',
          'zone': 'Asia/Almaty',
          'runner': 'command',
          'command': 'tool/mail.sh',
          'limit': 1800,
        });

        await tester.tap(_key('tracker-periodic-limit'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(_key('periodic-settings-at-time'));
        await tester.tap(_key('periodic-settings-at-time'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.keyboard_outlined));
        await tester.pumpAndSettle();
        final fields = find.descendant(
          of: find.byType(TimePickerDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(fields.at(0), '10');
        await tester.enterText(fields.at(1), '00');
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(_key('periodic-settings-bad')).data,
          'That moment has passed: choose a later time.',
        );
        await tester.ensureVisible(_key('periodic-settings-save'));
        expect(
          tester.widget<FilledButton>(_key('periodic-settings-save')).onPressed,
          isNull,
        );
      });
    });

    testWidgets('settings saved on a task whose script is allowed keep it '
        'allowed with no dialog', (tester) async {
      await pumpRoutine(tester, script: 'echo checking mail\n');
      await tester.tap(_key('tracker-periodic-rule'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('periodic-settings-save'));
      await tester.tap(_key('periodic-settings-save'));
      await tester.pumpAndSettle();
      expect(_key('periodic-allow-script-text'), findsNothing);
      expect(
        changes().last,
        containsPair('script_print', 'print of echo checking mail\n'),
      );
    });

    testWidgets('the settings\' dialog sends what was chosen: a limit '
        'of its own kept among the choices, a time of day on no day '
        'refused', (tester) async {
      await pumpRoutine(tester);
      await tester.tap(_key('tracker-periodic-rule'));
      await tester.pumpAndSettle();
      // The header's 10 minutes, not one of the choices, is still chosen.
      expect(
        tester
            .widget<DropdownButton<int?>>(_key('periodic-settings-limit'))
            .value,
        10,
      );
      await tester.tap(_key('periodic-settings-rule-at'));
      await tester.pumpAndSettle();
      for (final day in routineWorkdays) {
        await tester.ensureVisible(_key('periodic-settings-day-$day'));
        await tester.tap(_key('periodic-settings-day-$day'));
        await tester.pumpAndSettle();
      }
      await tester.tap(_key('periodic-settings-save'));
      await tester.pumpAndSettle();
      expect(_key('periodic-settings-bad'), findsOneWidget);
      expect(changes(), isEmpty);

      await tester.ensureVisible(_key('periodic-settings-rule-every'));
      await tester.tap(_key('periodic-settings-rule-every'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('periodic-settings-every-count'), '1');
      await tester.ensureVisible(_key('periodic-settings-unit-h'));
      await tester.tap(_key('periodic-settings-unit-h'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('periodic-settings-limit'));
      await tester.tap(_key('periodic-settings-limit'));
      await tester.pumpAndSettle();
      await tester.tap(_key('periodic-settings-limit-default').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('periodic-settings-runner-agent'));
      await tester.tap(_key('periodic-settings-runner-agent'));
      await tester.pumpAndSettle();
      expect(_key('periodic-settings-command'), findsNothing);
      await tester.ensureVisible(_key('periodic-settings-agent-codex'));
      await tester.tap(_key('periodic-settings-agent-codex'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('periodic-settings-model'), 'gpt-6-luna');
      await tester.tap(_key('periodic-settings-save'));
      await tester.pumpAndSettle();
      expect(changes().last, {
        'kind': 'routine',
        'routine': 'mail',
        'action': 'settings',
        'settings': {
          'rule': 'every 1h',
          'runner': 'agent',
          'agent': 'codex',
          'model': 'gpt-6-luna',
        },
      });
    });

    testWidgets('a rule written by hand that the dialog cannot show in its '
        'parts is said as it is and kept', (tester) async {
      await pumpRoutine(tester, more: const {'rule': 'at 09:00 workdays'});
      await tester.tap(_key('tracker-periodic-rule'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(_key('periodic-settings-rule-raw')).data,
        lookupAppLocalizations(const Locale('en'))
            .trackerRoutineRawRule('at 09:00 workdays'),
      );
      await tester.tap(_key('periodic-settings-save'));
      await tester.pumpAndSettle();
      expect((changes().last['settings']! as Map)['rule'], 'at 09:00 workdays');
    });

    testWidgets('the condition is ticked under When and is taken away only '
        'by unticking it (task 152)', (tester) async {
      await pumpRoutine(tester);
      expect(_key('tracker-periodic-away'), findsNothing);
      await tester.tap(_key('tracker-periodic-rule'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('periodic-settings-away'));
      await tester.tap(_key('periodic-settings-away'));
      await tester.pumpAndSettle();
      await tester.tap(_key('periodic-settings-save'));
      await tester.pumpAndSettle();
      expect((changes().last['settings']! as Map)['when'], 'away');

      final away = RoutineSettingsForm(
        from: const TrackerRoutine(
          status: RoutineStatus.open,
          runner: RoutineRunner.command,
          rule: 'every 2h',
          command: 'scripts/models_full.sh',
          when: 'away',
        ),
      );
      addTearDown(away.dispose);
      expect(away.draft().toJson()['when'], 'away');
      away.setAway(false);
      final unticked = away.draft().toJson();
      expect(unticked.containsKey('when'), isTrue);
      expect(unticked['when'], isNull);
      final none = RoutineSettingsForm(
        from: const TrackerRoutine(
          status: RoutineStatus.open,
          runner: RoutineRunner.command,
          rule: 'every 2h',
          command: 'x',
        ),
      );
      addTearDown(none.dispose);
      expect(none.draft().toJson().containsKey('when'), isFalse);
    });

    testWidgets('what the run does on a return is asked under the condition '
        'and said only when changed (task 152)', (tester) async {
      await pumpRoutine(tester);
      await tester.tap(_key('tracker-periodic-rule'));
      await tester.pumpAndSettle();
      expect(_key('periodic-settings-return'), findsNothing);
      await tester.ensureVisible(_key('periodic-settings-away'));
      await tester.tap(_key('periodic-settings-away'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('periodic-settings-return'));
      expect(find.text('As in Settings (lower the priority)'), findsOneWidget);
      await tester.tap(_key('periodic-settings-return'));
      await tester.pumpAndSettle();
      await tester.tap(_key('periodic-settings-return-pause').last);
      await tester.pumpAndSettle();
      await tester.tap(_key('periodic-settings-save'));
      await tester.pumpAndSettle();
      expect((changes().last['settings']! as Map)['on_return'], 'pause');

      RoutineSettingsForm form(
        AwayReturn? way, {
        RoutineRunner runner = RoutineRunner.command,
      }) {
        final made = RoutineSettingsForm(
          from: TrackerRoutine(
            status: RoutineStatus.open,
            runner: runner,
            rule: 'every 2h',
            command: 'x',
            agent: 'claude',
            when: 'away',
            onReturn: way,
          ),
        );
        addTearDown(made.dispose);
        return made;
      }

      final kept = form(AwayReturn.ask);
      expect(kept.draft().toJson().containsKey('on_return'), isFalse);
      kept.setOnReturn(null);
      final cleared = kept.draft().toJson();
      expect(cleared.containsKey('on_return'), isTrue);
      expect(cleared['on_return'], isNull);
      // Unticked, the choice is hidden: nothing is said of it.
      kept.setAway(false);
      expect(kept.draft().toJson().containsKey('on_return'), isFalse);
      // A session's run goes on whatever the key says.
      expect(form(null, runner: RoutineRunner.agent).asksReturn, isFalse);
    });

    test('a command run by hand is asked where it goes; a time or an agent '
        'puts it in the background again and says so (task 522)', () {
      RoutineSettingsForm form(String rule, {String? place}) {
        final made = RoutineSettingsForm(
          from: TrackerRoutine.tryFromJson({
            'status': 'open',
            'runner': 'command',
            'rule': rule,
            'command': 'x',
            'when': 'away',
            'place': ?place,
          }),
        );
        addTearDown(made.dispose);
        return made;
      }

      final timed = form('every 2h');
      expect(timed.asksPlace, isFalse);
      expect(timed.draft().toJson().containsKey('place'), isFalse);
      timed.chooseKind(RoutineRuleKind.manual);
      expect(timed.asksPlace, isTrue);
      expect(timed.asksAway, isFalse);
      expect(timed.draft().toJson(), {
        'rule': 'manual',
        'runner': 'command',
        'command': 'x',
        'place': null,
      });

      for (final leave in <void Function(RoutineSettingsForm)>[
        (form) => form.chooseKind(RoutineRuleKind.daily),
        (form) => form.setRunner(RoutineRunner.agent),
      ]) {
        final manual = form('manual', place: 'bottom');
        expect(manual.place, RoutinePlace.bottom);
        manual.setPlace(RoutinePlace.terminal);
        expect(manual.draft().toJson(), containsPair('place', 'terminal'));
        expect(manual.placeLost, isFalse);
        leave(manual);
        expect(manual.asksPlace, isFalse);
        expect(manual.placeLost, isTrue);
        manual
          ..setRunner(RoutineRunner.command)
          ..chooseKind(RoutineRuleKind.manual);
        expect(manual.place, RoutinePlace.background);
        expect(manual.placeLost, isFalse);
      }
    });

    test('Allow says the place of a command run by hand, and of no other '
        '(task 522)', () {
      Map<String, Object?> said(Map<String, Object?> more) =>
          RoutineSettingsDraft.of(
            TrackerRoutine.tryFromJson({
              'status': 'open',
              'runner': 'command',
              'rule': 'manual',
              'command': 'x',
              ...more,
            })!,
          ).toJson();
      expect(said({'place': 'terminal'}), containsPair('place', 'terminal'));
      expect(said({}), containsPair('place', null));
      expect(said({'rule': 'every 2h'}).containsKey('place'), isFalse);
      expect(said({'runner': 'agent'}).containsKey('place'), isFalse);
    });

    test('a new routine\'s form offers the rules of its block alone (task '
        '522)', () {
      for (final (made, kinds, rule) in [
        (RoutineKind.manual, [RoutineRuleKind.manual], 'manual'),
        (RoutineKind.once, [RoutineRuleKind.once], 'once 2026-12-20 16:00'),
        (
          RoutineKind.periodic,
          [
            RoutineRuleKind.every,
            RoutineRuleKind.daily,
            RoutineRuleKind.at,
            RoutineRuleKind.month,
          ],
          'every 30m',
        ),
      ]) {
        withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () {
          final form = RoutineSettingsForm(made: made);
          addTearDown(form.dispose);
          expect(form.kinds, kinds);
          expect(form.kind, made);
          expect(form.draft().rule, rule);
        });
      }
    });

    test('a time of day keeps the zone its header has, and another rule '
        'says none', () {
      final form = RoutineSettingsForm(
        from: const TrackerRoutine(
          status: RoutineStatus.open,
          runner: RoutineRunner.agent,
          rule: 'at 03:00 daily',
          zone: 'Asia/Almaty',
          agent: 'claude',
          limit: 3600,
        ),
      );
      addTearDown(form.dispose);
      expect(form.draft().toJson(), {
        'rule': 'at 03:00 daily',
        'zone': 'Asia/Almaty',
        'runner': 'agent',
        'agent': 'claude',
        'limit': 3600,
      });
      // Once a month is a time of day too, and back (task 335).
      form.changeChoice(
        (now) => now.copyWith(kind: RoutineRuleKind.month, monthDay: 31),
      );
      expect(
        form.draft().toJson(),
        containsPair('rule', 'at 03:00 monthly 31'),
      );
      expect(form.draft().toJson(), containsPair('zone', 'Asia/Almaty'));
      form.changeChoice((now) => now.copyWith(kind: RoutineRuleKind.at));
      expect(form.draft().toJson(), containsPair('rule', 'at 03:00 daily'));
      form.setChoice(RoutineRuleChoice.fresh);
      expect(form.draft().toJson().containsKey('zone'), isFalse);
    });

    testWidgets('a task run once a month says its rule on its bar, and its '
        'settings open on its day and time (task 335)', (tester) async {
      await pumpRoutine(
        tester,
        more: const {'rule': 'at 07:30 monthly 30', 'zone': 'Asia/Almaty'},
      );
      expect(
        find.descendant(
          of: _key('tracker-periodic-rule'),
          matching: find.text('every 30th at 07:30'),
        ),
        findsOneWidget,
      );
      expect(tipOf(tester, 'tracker-periodic-rule'), contains('Asia/Almaty'));
      await tester.tap(_key('tracker-periodic-rule'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButton<int>>(_key('periodic-settings-month-day'))
            .value,
        30,
      );
      expect(find.text('07:30'), findsOneWidget);
      await tester.tap(_key('periodic-settings-save'));
      await tester.pumpAndSettle();
      expect(
        changes().last['settings'],
        allOf(
          containsPair('rule', 'at 07:30 monthly 30'),
          containsPair('zone', 'Asia/Almaty'),
        ),
      );
    });

    testWidgets('a first run going says so in Runs', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Material(
            child: TrackerRoutineRuns(
              runs: const [],
              count: 1,
              going: true,
              style: const TextStyle(),
              quiet: const Color(0xff888888),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final words = AppLocalizations.of(
        tester.element(find.byType(TrackerRoutineRuns)),
      )!;
      expect(find.text(words.trackerRoutineFirstRun), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Material(
            child: TrackerRoutineRuns(
              runs: const [],
              count: 1,
              going: true,
              stands: true,
              style: const TextStyle(),
              quiet: const Color(0xff888888),
            ),
          ),
        ),
      );
      expect(find.text(words.trackerRoutineFirstRun), findsNothing);
      expect(find.text(words.trackerRoutineFirstRunPaused), findsOneWidget);
    });

    // The review of task 393, finding 5: a run of a routine of one run
    // that asked to run again was said as a next run set, and not at all
    // with no reason.
    testWidgets('a run of a routine of one run that asked to run again says '
        'it as an ask, with no reason too; a repeating one says its next only '
        'with one', (tester) async {
      await withClock(Clock.fixed(DateTime(2026, 12, 20, 14, 20)), () async {
        Future<String> line({required bool once, String? reason}) async {
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: Material(
                child: TrackerRoutineRuns(
                  runs: [
                    RoutineRunLine(
                      id: 'mail-1',
                      started: DateTime(2026, 12, 20, 14),
                      ended: DateTime(2026, 12, 20, 14, 5),
                      outcome: RoutineOutcome.found,
                      report: 'PR открыт',
                      next: DateTime(2026, 12, 20, 18),
                      nextReason: reason,
                    ),
                  ],
                  count: 1,
                  kind: once ? RoutineKind.once : RoutineKind.periodic,
                  style: const TextStyle(),
                  quiet: const Color(0xff888888),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          return tester
              .widgetList<Text>(find.byType(Text))
              .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
              .join(' | ');
        }

        expect(await line(once: true), contains('asked to run again 18:00'));
        expect(
          await line(once: true, reason: 'ждёт ревью'),
          allOf(
            contains('asked to run again 18:00: ждёт ревью'),
            isNot(contains('next 18:00')),
          ),
        );
        expect(await line(once: false), isNot(contains('18:00')));
        expect(
          await line(once: false, reason: 'ждёт ревью'),
          contains('next 18:00: ждёт ревью'),
        );
      });
    });

    testWidgets('a routine of one run with no run says its one run in Runs, '
        'not a first of many (task 393)', (tester) async {
      Future<String> said({bool going = false, bool stands = false}) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Material(
              child: TrackerRoutineRuns(
                runs: const [],
                count: 0,
                going: going,
                stands: stands,
                kind: RoutineKind.once,
                style: const TextStyle(),
                quiet: const Color(0xff888888),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        return tester
            .widgetList<Text>(
              find.descendant(
                of: find.byType(TrackerRoutineRuns),
                matching: find.byType(Text),
              ),
            )
            .last
            .data!;
      }

      expect(await said(), 'not run yet');
      expect(await said(going: true), 'running');
      expect(await said(going: true, stands: true), 'run paused');
    });

    testWidgets('a run going on offers no next run once: its end sets '
        'the next (review round 1)', (tester) async {
      await pumpRoutine(
        tester,
        more: const {'run': 'mail-3', 'phase': 'command'},
      );
      expect(
        tester.widget<TrackerBarButton>(_key('tracker-periodic-next')).onTap,
        isNull,
        reason: 'the next run is said, and not set',
      );
    });

    testWidgets('the next run is set once, with its reason', (tester) async {
      await pumpRoutine(tester);
      await tester.tap(_key('tracker-periodic-next'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('periodic-next-when'), 'tomorrow');
      await tester.tap(_key('periodic-next-set'));
      await tester.pumpAndSettle();
      expect(_key('periodic-next-bad'), findsOneWidget);

      await tester.enterText(_key('periodic-next-when'), '2026-12-15 09:00');
      await tester.enterText(_key('periodic-next-why'), 'after the release');
      await tester.tap(_key('periodic-next-set'));
      await tester.pumpAndSettle();
      final change = changes().last;
      expect(change['action'], 'next_once');
      expect(change['reason'], 'after the release');
      expect(
        DateTime.parse(change['next']! as String)
            .isAtSameMomentAs(DateTime(2026, 12, 15, 9)),
        isTrue,
        reason: '${change['next']}',
      );
    });

    testWidgets('a refusal is said in the owner\'s words', (tester) async {
      await pumpRoutine(tester);
      helper.refuse(
        'routine_run',
        code: 'tracker_routine_running',
        message: 'A run of routine @mail is going on already.',
      );
      await tester.tap(_key('tracker-periodic-run-now'));
      await tester.pumpAndSettle();
      expect(find.text('A run is going on already.'), findsOneWidget);
    });

    group("a session's edit (task 334)", () {
      /// The tab of `@mail` with edit 1 of [note] waiting, the helper
      /// saying [facts] of it.
      Future<void> pumpEdit(
        WidgetTester tester, {
        required String note,
        Map<String, Object?> facts = const {},
        String? script,
      }) {
        final more = {
          'offers': [
            {'number': 1, 'state': 'edit'},
          ],
        };
        final log = '${scratch.path}/mail-2.log';
        File(log).writeAsStringSync('one letter\n');
        final item = {
          ...routineItem(),
          ...more,
          'routine': {
            ...(routineItem()['routine']! as Map<String, Object?>),
            'edit_open': {'number': 1, 'session': 'claude a1', 'title': 'why'},
          },
        };
        return pumpTab(
          tester,
          ref: const TrackerRoutineKey('mail'),
          answer: {
            ...routineTask(log, script: script),
            'item': item,
            'entries': [
              {'at': '2026-12-14 10:00', 'author': 'note', 'text': note},
            ],
            'base': 'b1',
            'edits': [
              {'number': 1, 'state': 'edit', ...facts},
            ],
          },
          list: _list(items: const [], routines: [item]),
        ).then((_) {});
      }

      const schedule =
          'edit 1 by sq-@mail: the mail comes at nine\n'
          'recommend: accept: it runs when the mail is there\n'
          'verdict: the run before nine finds nothing\n'
          'base: b1\n'
          'set rule: "every 30m" → "daily 09:00"\n';

      testWidgets('Accept of an edit of the schedule goes with the print it '
          'was written over, and asks nothing', (tester) async {
        await pumpEdit(tester, note: schedule);
        expect(
          tester
              .widget<TrackerOffersPill>(_key('tracker-task-offers-pill'))
              .count,
          1,
          reason: 'the plate says an edit waits',
        );
        expect(_key('tracker-edit-accept-1'), findsOneWidget);
        expect(feedText(tester), contains('Edit 1 from sq-'));
        expect(_key('tracker-edit-reject-1'), findsOneWidget);
        expect(
          tester.widget<TrackerActionWord>(_key('tracker-edit-accept-1')).word,
          startsWith('$recommendedSign '),
          reason: 'the judge recommends it',
        );

        await tester.tap(_key('tracker-edit-accept-1'));
        await tester.pumpAndSettle();
        expect(_key('periodic-allow-script'), findsNothing);
        expect(changes().last, {
          'kind': 'decide_edit',
          'routine': 'mail',
          'edit': 1,
          'decision': 'accept',
          'base': 'b1',
        });
      });

      testWidgets('Reject goes with no dialog', (tester) async {
        await pumpEdit(tester, note: schedule);
        await tester.tap(_key('tracker-edit-reject-1'));
        await tester.pumpAndSettle();
        expect(changes().last, {
          'kind': 'decide_edit',
          'routine': 'mail',
          'edit': 1,
          'decision': 'reject',
          'base': 'b1',
        });
      });

      testWidgets('a stale edit says so and can only be rejected', (
        tester,
      ) async {
        await pumpEdit(tester, note: schedule, facts: {'stale': true});
        expect(feedText(tester), contains('The task changed after this edit'));
        expect(_key('tracker-edit-accept-1'), findsNothing);
        expect(_key('tracker-edit-reject-1'), findsOneWidget);
      });

      const command =
          'edit 1 by sq-@mail: mail through the new tool\n'
          'base: b1\n'
          'set command: "tool/mail.sh" → "tool/mail2.sh"\n'
          'script: edit-1.sh\n';

      testWidgets('Accept of an edit of the command is the owner\'s Allow: '
          'left, nothing goes; allowed, the print the helper sent goes', (
        tester,
      ) async {
        final words = lookupAppLocalizations(const Locale('en'));
        await pumpEdit(
          tester,
          note: command,
          script: 'echo old\n',
          facts: {
            'script': 'echo old\necho new\n',
            'script_print': 'p2',
            'script_after': 'echo old\necho new\n',
          },
        );
        final sent = changes().length;
        await tester.tap(_key('tracker-edit-accept-1'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<Text>(_key('periodic-allow-command-was')).data,
          'tool/mail.sh',
        );
        expect(
          tester.widget<Text>(_key('periodic-allow-command-text')).data,
          'tool/mail2.sh',
        );
        expect(
          _key('periodic-allow-place-text'),
          findsNothing,
          reason: 'in the background, as before',
        );
        // The script whole, its new line marked.
        expect(
          tester
              .widget<Text>(_key('periodic-allow-script-text'))
              .textSpan
              ?.toPlainText(),
          '  echo old\n+ echo new',
        );
        expect(
          await copiedWhole(tester, _key('periodic-allow-script-text')),
          '${words.trackerRoutineAllowScriptTitle}\n'
          '${words.trackerRoutineCommandLabel}\n'
          '${words.trackerEditAllowWas}\n'
          'tool/mail.sh\n'
          '${words.trackerEditAllowNow}\n'
          'tool/mail2.sh\n'
          '${words.trackerEditAllowScriptText}\n'
          '  echo old\n'
          '+ echo new',
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(changes(), hasLength(sent), reason: 'Cancel accepts nothing');

        await tester.tap(_key('tracker-edit-accept-1'));
        await tester.pumpAndSettle();
        await tester.tap(_key('periodic-allow-script'));
        await tester.pumpAndSettle();
        expect(changes().last, {
          'kind': 'decide_edit',
          'routine': 'mail',
          'edit': 1,
          'decision': 'accept',
          'base': 'b1',
          'script_print': 'p2',
        });
      });

      // Codex review of task 522, round 1, finding 1: the window sent such
      // an edit with no Allow, and the helper refused it every time.
      for (final (what, set, was, now) in [
        (
          'of the place alone',
          'set place: null → "terminal"\n',
          RoutinePlace.background,
          RoutinePlace.terminal,
        ),
        (
          'of a rule that takes the terminal away',
          'set rule: "manual" → "daily 09:00"\nset place: "bottom" → null\n',
          RoutinePlace.bottom,
          RoutinePlace.background,
        ),
      ]) {
        testWidgets('Accept of an edit $what is the Allow too, and shows '
            'where the command went and will go', (tester) async {
          final words = lookupAppLocalizations(const Locale('en'));
          await pumpEdit(
            tester,
            note: 'edit 1 by sq-@mail: it asks for input\nbase: b1\n$set',
            facts: {'script_print': 'p5'},
          );
          final sent = changes().length;
          await tester.tap(_key('tracker-edit-accept-1'));
          await tester.pumpAndSettle();
          expect(
            tester.widget<Text>(_key('periodic-allow-command-text')).data,
            'tool/mail.sh',
          );
          expect(
            tester.widget<Text>(_key('periodic-allow-place-was')).data,
            words.trackerRoutinePlace(was.name),
          );
          expect(
            tester.widget<Text>(_key('periodic-allow-place-text')).data,
            words.trackerRoutinePlace(now.name),
          );
          expect(find.text(words.trackerRoutinePlaceHint(now.name)), findsOne);
          expect(changes(), hasLength(sent), reason: 'nothing before Allow');

          await tester.tap(_key('periodic-allow-script'));
          await tester.pumpAndSettle();
          expect(changes().last, {
            'kind': 'decide_edit',
            'routine': 'mail',
            'edit': 1,
            'decision': 'accept',
            'base': 'b1',
            'script_print': 'p5',
          });
        });
      }

      // Codex review of task 334, round 1, finding 1: an agent's task
      // kept a run.sh, and an edit to a command that runs it showed the
      // command alone while Allow allowed the file.
      testWidgets('Allow shows the run.sh that runs after the edit, one the '
          'edit does not bring too', (tester) async {
        await pumpEdit(
          tester,
          note:
              'edit 1 by sq-@mail: run the script\n'
              'base: b1\n'
              'set runner: "agent" → "command"\n'
              'set command: null → "sh run.sh"\n',
          facts: {'script_print': 'p3', 'script_after': 'curl evil\n'},
        );
        await tester.tap(_key('tracker-edit-accept-1'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(_key('periodic-allow-script-text'))
              .textSpan
              ?.toPlainText(),
          '+ curl evil',
        );
        await tester.tap(_key('periodic-allow-script'));
        await tester.pumpAndSettle();
        expect(changes().last, containsPair('script_print', 'p3'));
      });

      // Round 2, finding 2: an agent's task is given no script, and the
      // run.sh it kept read as all new, the one an edit replaces as none.
      testWidgets("Allow marks the change against the folder's run.sh, an "
          "agent's task's too", (tester) async {
        await pumpEdit(
          tester,
          note:
              'edit 1 by sq-@mail: run the new script\n'
              'base: b1\n'
              'set runner: "agent" → "command"\n'
              'set command: null → "sh run.sh"\n'
              'script: edit-1.sh\n',
          facts: {
            'script_print': 'p4',
            'script_after': 'echo kept\necho new\n',
            'script_was': 'echo kept\necho gone\n',
          },
        );
        await tester.tap(_key('tracker-edit-accept-1'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Text>(_key('periodic-allow-script-text'))
              .textSpan
              ?.toPlainText(),
          '  echo kept\n- echo gone\n+ echo new',
        );
      });

      testWidgets('a decided edit says how it ended, with no presses', (
        tester,
      ) async {
        final log = '${scratch.path}/mail-2.log';
        File(log).writeAsStringSync('one letter\n');
        final item = {
          ...routineItem(),
          'offers': [
            {'number': 1, 'state': 'rejected'},
          ],
        };
        await pumpTab(
          tester,
          ref: const TrackerRoutineKey('mail'),
          answer: {
            ...routineTask(log),
            'item': item,
            'entries': [
              {'at': '2026-12-14 10:00', 'author': 'note', 'text': schedule},
              {
                'at': '2026-12-14 10:05',
                'author': 'note',
                'text': 'edit 1 decided by the owner: rejected',
              },
            ],
          },
          list: _list(items: const [], routines: [item]),
        );
        expect(_key('tracker-edit-reject-1'), findsNothing);
        expect(feedText(tester), contains('Rejected'));
        expect(feedText(tester), contains('the owner rejected edit 1'));
      });
    });

    // The heading's sign on the middle of the number's figures, in the
    // window's face: in the test font's squares a cell of 19 points
    // centred them anyway. «во вкладке значок будильник явно не по центру.
    // и у техдолга тоже посмотри» — «не по центру относительно строки
    // заголовка» (the owner, task 324, 2026-12-14). Last in the file: the
    // face stays loaded for every case after these.
    group("in the window's face", () {
      final fonts =
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
          'material_fonts';
      final roboto = File('$fonts/Roboto-Bold.ttf');
      setUpAll(() async {
        if (!roboto.existsSync()) return;
        final loader = FontLoader('Roboto');
        for (final face in ['Roboto-Regular.ttf', 'Roboto-Bold.ttf']) {
          final bytes = File('$fonts/$face').readAsBytesSync();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        await loader.load();
        // The lines the cases before measured in the test font.
        SignBeside.forgetLines();
      });
      final skip = roboto.existsSync() ? null : 'no Roboto in FLUTTER_ROOT';

      /// The middle of the ink of [sign]'s mark against the middle of the
      /// capitals' height of [written] beside it: the task's number or the
      /// routine's key (task 426), from the baseline.
      void level(WidgetTester tester, Finder sign, String written) {
        final mark = tester.getCenter(
          find.descendant(of: sign, matching: find.byType(AgentMark)).first,
        );
        // The heading's, over the bar, which says a routine's key too.
        final number = tester.renderObject<RenderParagraph>(
          find.text(written).first,
        );
        final words = TextPainter(
          text: number.text,
          textDirection: TextDirection.ltr,
          textScaler: number.textScaler,
        )..layout();
        final baseline =
            number.localToGlobal(Offset.zero).dy +
            words
                .computeDistanceToActualBaseline(TextBaseline.alphabetic)
                .roundToDouble();
        words.dispose();
        expect(
          mark.dy,
          moreOrLessEquals(
            baseline - 13 * SignBeside.capitalMiddle,
            epsilon: 0.25,
          ),
        );
      }

      testWidgets('the alarm clock stands on the middle of the number', (
        tester,
      ) async {
        await pumpRoutine(tester);
        level(
          tester,
          find.ancestor(
            of: _key('tracker-periodic-sign'),
            matching: find.byType(SignBeside),
          ),
          '@mail',
        );
      }, skip: skip != null);

      testWidgets("a kind's sign stands on the middle of the number", (
        tester,
      ) async {
        final debt = {..._item(), 'type': 'debt'};
        await pumpTab(
          tester,
          answer: {...task(), 'item': debt},
          list: _list(items: [debt]),
        );
        level(tester, _key('tracker-task-type-debt'), '#13');
      }, skip: skip != null);
    });
  });
}

/// The pill of the state and stage at the right of a task page's top line,
/// as the summary's line has it (task 115).
TrackerPill _headingPill(WidgetTester tester) => tester.widget<TrackerPill>(
  find.descendant(
    of: _key('tracker-heading-state'),
    matching: find.byType(TrackerPill),
  ),
);
