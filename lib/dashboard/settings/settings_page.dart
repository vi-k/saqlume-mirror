import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scopo/scopo.dart' show ListenableSelector;

import '../../app/action_log.dart';
import '../../app/app_controller.dart';
import '../../app/app_dialog.dart';
import '../../app/app_scope.dart' show Same;
import '../../app/dashboard_section.dart';
import '../../app/formatting.dart';
import '../../console/console_fonts.dart';
import '../../console/console_link.dart' show homeAsTilde;
import '../../core/model/agent_session.dart';
import '../../core/model/binding_challenge.dart';
import '../../core/model/diagnostics.dart';
import '../../core/model/helper_numbers.dart';
import '../../core/model/helper_setting.dart';
import '../../core/model/hook_state.dart';
import '../../core/model/load_pause.dart';
import '../../core/model/rule_catalogue.dart';
import '../../core/model/settings.dart';
import '../../core/model/telegram_channel_state.dart';
import '../../core/model/uninstall_plan.dart';
import '../../core/model/updates.dart';
import '../../core/native/native_control.dart';
import '../../core/platform/linux_host.dart';
import '../../core/platform/places.dart';
import '../../core/platform/platform_keys.dart';
import '../../core/platform/system_parts.dart';
import '../../l10n/app_localizations.dart';
import '../../launch/launch_controller.dart';
import '../../panel/blocks/agent_marks.dart';
import '../../panel/blocks/agent_sections.dart';
import '../../shared/path_cut_text.dart';
import '../../shared/rules/rule_copy.dart';
import '../../shared/section_page.dart';
import '../../tracker/tracker_model.dart';
import '../../tracker/tracker_workflow_view.dart';
import '../../window/code_editors.dart';
import '../../window/window_controller.dart';
import '../desktop_controls.dart';
import 'agent_commands_card.dart';
import 'launch_settings.dart';
import 'window_settings.dart';

/// Everything the owner decides.
///
/// The page owns no state that the helper owns: each control sends the whole
/// settings object and then shows whatever the next snapshot says. What is kept
/// here is only what has no home on the other side — a token being typed, a
/// path being chosen, the answer to the last one-off question.
/// The settings, in the order the questions are asked in.
///
/// It holds nothing itself. Every piece of state on this page belongs to one
/// card — an unsent token, a code handed out, a folder typed into, the answer
/// from the last look for a new version, a removal under way — and each card
/// keeps its own, so pressing a button in one no longer rebuilds the other
/// eleven sections, four segmented buttons and every rule row.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.controller,
    required this.window,
    required this.launches,
    required this.chooseFolder,
    this.codeEditors,
    this.monospaceFonts = askMonospaceFonts,
    this.openAddress,
    this.viewFile,
    this.editFile,
  });

  final AppController controller;
  final WindowController window;

  /// Shows a workflow file of the tracker card to be looked at, in a tab
  /// over the page when the window takes it; none where nothing can, and
  /// the card's presses that show one are off.
  final Future<bool> Function(String path)? viewFile;

  /// Opens a workflow file of the tracker card to be edited, in the code
  /// editor when it takes it; none where nothing can, and the card's
  /// presses that edit one are off.
  final Future<void> Function(String path)? editFile;

  /// The logins of the «Launch» card, and the panel it adds one with.
  final LaunchController launches;

  /// The code editors of the Mac and the one sessions' folders open with.
  /// Nothing where nothing asks the host.
  final CodeEditors? codeEditors;
  final FolderChooser chooseFolder;

  /// The monospaced font families of the Mac, the console's to choose from.
  final Future<List<MonospaceFont>> Function() monospaceFonts;

  /// Opens the page of a new release in the browser; none where nothing can,
  /// and the card then has no button for it.
  final void Function(Uri address)? openAddress;

  AppController get _controller => controller;

  /// What the page and its cards draw of [controller], compared by `==`. The
  /// code of a chat being linked, which goes by the snapshot's hour, is heard
  /// of by its card.
  static Object shownOf(AppController controller) => (
    settings: controller.settings,
    updates: controller.updates,
    helper: controller.helperRegistration,
    loginItem: controller.loginItemRegistration,
    busy: controller.isBusy,
    registering: controller.isRegisteringHelper,
    changingLoginItem: controller.isChangingLoginItem,
    telegram: controller.telegram,
    knowsRules: controller.knowsRules,
    rules: Same(controller.rules),
    knowsHooks: controller.knowsHooks,
    hooks: Same([
      for (final hook in [...controller.hooks, ...controller.hookFolders])
        (
          hook,
          controller.isInstallingHook(hook.vendor, folder: hook.place.folder),
          controller.isRemovingHook(hook.vendor, folder: hook.place.folder),
        ),
      // Those with a row before the helper names any.
      for (final vendor in hookInstallingVendors)
        (
          controller.isInstallingHook(vendor, folder: null),
          controller.isRemovingHook(vendor, folder: null),
        ),
    ]),
    folders: Same({
      for (final session in controller.snapshot?.agents ?? <AgentSession>[])
        if (session.startedBy == AgentSessionOrigin.owner) ?session.cwd,
    }),
    sectionAsk: controller.sectionAsk,
    sectionAsks: controller.sectionAsks,
    asked: switch (controller.sectionAsk) {
      final ask? =>
        controller.snapshot?.agents
            .where((session) => session.id == ask.session)
            .firstOrNull
            ?.unmeasured,
      null => null,
    },
    anchor: controller.anchor,
    asks: controller.pageAsks,
  );

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final settings = _controller.settings;
    final onLinux = NativeControl.linux != null;
    return SectionPage(
      title: words.sectionSettings,
      scrollKey: const PageStorageKey('settings-scroll'),
      // The order is the order the questions are asked in, not the order they
      // were written in. The language comes first, by the owner's word: it
      // changes every other word on this page, and nothing below it can be read
      // until it is right. Then the switch that decides whether anything
      // happens at all, then what it decides on, then what it does to the
      // machine; then how saqlume looks and where it reports; then the
      // machinery underneath; and last the two things that touch the
      // installation itself.
      //
      // Four of the five groups carry a heading. The language does not: it is
      // the first thing on the page and already says what it is, and a label
      // over one card is a label saying «one card».
      children: [
        _Section(
          title: words.settingsLanguageTitle,
          description: keysAreLinux
              ? words.settingsLanguageDescriptionLinux
              : words.settingsLanguageDescription,
          children: [
            DesktopSegments<AppLanguage>(
              segments: [
                ButtonSegment(
                  value: AppLanguage.system,
                  label: Text(words.settingsLanguageSystem),
                ),
                ButtonSegment(
                  value: AppLanguage.en,
                  label: Text(words.settingsLanguageEnglish),
                ),
                // The language names itself. A Russian reader looking for
                // his own language is not helped by the word for it in someone
                // else's.
                ButtonSegment(value: AppLanguage.ru, label: Text('Русский')),
              ],
              selected: {settings.language},
              act: (v) =>
                  Act(OwnerAction.settingChange, what: ActOf.language, to: v),
              onSelectionChanged: (selection) => _controller.changeSetting(
                HelperSetting.language,
                selection.first,
              ),
            ),
          ],
        ),
        _GroupHeading(words.settingsGroupBehaviour),
        _Section(
          title: words.settingsMonitoringTitle,
          description: words.settingsMonitoringDescription,
          // The switch said «Watch this Mac» under a card titled «Monitoring»
          // above a sentence that explains what turning it off stops. Three
          // names for one thing; what is left is the card's and the switch.
          trailing: DesktopSwitch(
            key: const Key('setting-monitoring'),
            value: settings.monitoringEnabled,
            act: (v) =>
                Act(OwnerAction.settingChange, what: ActOf.monitoring, on: v),
            onChanged: (enabled) =>
                _controller.changeSetting(HelperSetting.monitoring, enabled),
          ),
        ),
        _AlertsCard(controller: _controller),
        _Section(
          title: words.settingsSleepTitle,
          description: keysAreLinux
              ? words.settingsSleepDescriptionLinux
              : words.settingsSleepDescription,
          children: [
            DesktopSegments<SleepMode>(
              // Weakest first, as the menu of the status bar has them:
              // «в настройках сна (в окне настроек) пункты идут не в том
              // порядке» (the owner, 2026-11-11).
              segments: [
                ButtonSegment(
                  value: SleepMode.off,
                  label: Text(words.settingsSleepNever),
                ),
                ButtonSegment(
                  value: SleepMode.agentsOnly,
                  label: Text(words.settingsSleepAgents),
                ),
                ButtonSegment(
                  value: SleepMode.always,
                  label: Text(words.settingsSleepAlways),
                ),
              ],
              selected: {settings.sleepMode},
              act: (v) => Act(
                OwnerAction.sleepChoice,
                place: ActOf.settings,
                what: ActOf.mode,
                to: v,
              ),
              onSelectionChanged: (selection) => _controller.changeSetting(
                HelperSetting.sleepMode,
                selection.first,
              ),
            ),
            // Its own consent rather than a wider reading of the mode above.
            // Not sleeping with the lid up is a screen left burning; not
            // sleeping with it shut is a Mac warming up in a bag. Unreachable
            // under «Never», because there is nothing there for it to be
            // subordinate to.
            // On Linux only where the helper found a lid to hold (task 113).
            if (lidShown)
              DesktopSwitchTile(
                key: const Key('setting-lid-hold'),
                contentPadding: EdgeInsets.zero,
                title: Text(words.settingsLidHold),
                subtitle: Text(
                  keysAreLinux
                      ? words.settingsLidHoldExplanationLinux(
                          HelperNumbers.of(
                            context,
                            HelperNumber.lidReleaseCharge,
                          ),
                        )
                      : words.settingsLidHoldExplanation(
                          HelperNumbers.of(
                            context,
                            HelperNumber.lidReleaseCharge,
                          ),
                        ),
                ),
                value: settings.lidHoldEnabled,
                act: (v) => Act(
                  OwnerAction.sleepChoice,
                  place: ActOf.settings,
                  what: ActOf.lid,
                  on: v,
                ),
                onChanged: settings.sleepMode == SleepMode.off
                    ? null
                    : (enabled) => _controller.changeSetting(
                        HelperSetting.lidHold,
                        enabled,
                      ),
              ),
            if (lidShown &&
                settings.lidHoldEnabled &&
                settings.sleepMode != SleepMode.off)
              _Labelled(
                label: words.settingsLidHoldLimit,
                child: _LidHoldLimitChoice(
                  settings: settings,
                  controller: _controller,
                ),
              ),
          ],
        ),
        // Beside sleep: both say what the Mac does while the owner is away
        // and as they come back (task 152).
        _Section(
          title: words.settingsAwayReturnTitle,
          description: words.settingsAwayReturnDescription,
          children: [
            RadioGroup<AwayReturn>(
              groupValue: settings.awayReturn,
              onChanged: actedOn(
                (v) => Act(
                  OwnerAction.settingChange,
                  what: ActOf.awayReturn,
                  to: v,
                ),
                (way) {
                  if (way == null) return;
                  _controller.changeSetting(HelperSetting.awayReturn, way);
                },
              )!,
              child: Column(
                children: [
                  for (final way in AwayReturn.values)
                    RadioListTile<AwayReturn>(
                      key: Key('setting-away-return-${way.wire}'),
                      value: way,
                      contentPadding: EdgeInsets.zero,
                      title: Text(words.awayReturnName(way.wire)),
                      subtitle: Text(words.awayReturnMeans(way.wire)),
                    ),
                ],
              ),
            ),
          ],
        ),
        // Last of what saqlume does: it starts sessions, and these are the
        // logins it starts them with.
        _Section(
          place: (DashboardAnchor.launch, _controller),
          title: words.settingsLaunchTitle,
          description: words.settingsLaunchDescription,
          children: [
            LaunchLogins(launches: launches, chooseFolder: chooseFolder),
          ],
        ),
        // Right after «Launch»: that card is what saqlume starts for the
        // owner, this one is what agents ask it to do for them.
        _Section(
          title: words.settingsAgentsTitle,
          // On Linux KDE's dialog asks for every picture of the screen or of
          // another app's window, whatever the rule says short of «deny»
          // (task 112): the plaque asks only for saqlume's own window.
          description: onLinux
              ? words.settingsAgentsDescriptionLinux
              : words.settingsAgentsDescription,
          children: [AgentCommands(controller: _controller)],
        ),
        // Right after what agents ask for: the stages the tracker's agents
        // go by. «Настройки → Трекер» of
        // `docs/records/2026-11-30-tracker-stages-design.md`.
        _Section(
          title: words.settingsWorkflowTitle,
          description: words.settingsWorkflowDescription,
          children: [
            TrackerWorkflowPanel(
              key: const Key('settings-tracker-workflow'),
              scope: TrackerWorkflowScope.user,
              call: (action, {scope}) async => TrackerWorkflowState.fromJson(
                await _controller.trackerWorkflow(action, scope: scope),
              ),
              viewFile: viewFile,
              editFile: editFile,
              // An edit of the owner's file in the editor shows without a
              // press: the helper moves the mark when it sees one.
              changes: _controller,
              mark: () => _controller.snapshot?.trackerWorkflowMark ?? 0,
            ),
          ],
        ),
        // Right after the workflow: both say what the tracker lets a session
        // do (task 665).
        _Section(
          title: words.settingsDeferTitle,
          description: words.settingsDeferDescription,
          children: [
            RadioGroup<TrackerDeferPolicy>(
              groupValue: settings.deferPolicy,
              onChanged: actedOn(
                (v) => Act(
                  OwnerAction.settingChange,
                  what: ActOf.deferPolicy,
                  to: v,
                ),
                (policy) {
                  if (policy == null) return;
                  _controller.changeSetting(HelperSetting.deferTasks, policy);
                },
              )!,
              child: Column(
                children: [
                  for (final policy in TrackerDeferPolicy.values)
                    RadioListTile<TrackerDeferPolicy>(
                      key: Key('setting-defer-${policy.name}'),
                      value: policy,
                      contentPadding: EdgeInsets.zero,
                      title: Text(words.deferPolicyName(policy.name)),
                      subtitle: Text(words.deferPolicyMeans(policy.name)),
                    ),
                ],
              ),
            ),
          ],
        ),
        // The last of the tracker's.
        _Section(
          title: words.settingsReviewsTitle,
          description: words.settingsReviewsDescription,
          trailing: ReviewsShownSwitch(window: window),
        ),
        _Section(
          title: words.settingsCodeEditorTitle,
          description: words.settingsCodeEditorDescription,
          children: [_CodeEditorChoice(editors: codeEditors)],
        ),
        // After the editor: both say how the window does what the owner
        // asks of it in a session.
        _Section(
          title: words.settingsConversationTitle,
          description: words.settingsConversationDescription,
          children: [
            SendDelayChoice(window: window),
            const SizedBox(height: 12),
            DesktopSwitchTile(
              key: const Key('setting-go-on-after-errors'),
              contentPadding: EdgeInsets.zero,
              title: Text(words.settingsGoOnAfterErrors),
              subtitle: Text(words.settingsGoOnAfterErrorsExplanation),
              value: settings.goesOnAfterErrors,
              act: (v) => Act(
                OwnerAction.settingChange,
                what: ActOf.goOnAfterErrors,
                on: v,
              ),
              onChanged: (enabled) => _controller.changeSetting(
                HelperSetting.goesOnAfterErrors,
                enabled,
              ),
            ),
          ],
        ),
        _GroupHeading(words.settingsGroupAppearance),
        _Section(
          title: words.settingsThemeTitle,
          description: words.settingsThemeDescription,
          children: [
            DesktopSegments<AppTheme>(
              segments: [
                ButtonSegment(
                  value: AppTheme.system,
                  label: Text(words.settingsThemeSystem),
                ),
                ButtonSegment(
                  value: AppTheme.light,
                  label: Text(words.settingsThemeLight),
                ),
                ButtonSegment(
                  value: AppTheme.dark,
                  label: Text(words.settingsThemeDark),
                ),
              ],
              selected: {settings.theme},
              act: (v) =>
                  Act(OwnerAction.settingChange, what: ActOf.theme, to: v),
              onSelectionChanged: (selection) => _controller.changeSetting(
                HelperSetting.theme,
                selection.first,
              ),
            ),
          ],
        ),
        _Section(
          title: words.settingsConsoleFontTitle,
          description: keysAreLinux
              ? words.settingsConsoleFontDescriptionLinux
              : words.settingsConsoleFontDescription,
          children: [_ConsoleFontChoice(window: window, fonts: monospaceFonts)],
        ),
        // No card arranges the blocks: their order is the mouse's alone,
        // in the window (the owner's word of 2026-11-06 22:47).
        _Section(
          title: words.settingsPanelChartsTitle,
          description: words.settingsPanelChartsDescription,
          children: [ChartRows(window: window)],
        ),
        _AgentSectionsCard(controller: _controller),
        _TelegramCard(controller: _controller),
        _GroupHeading(words.settingsGroupMachinery),
        _Section(
          place: (DashboardAnchor.helper, _controller),
          title: words.settingsHelperTitle,
          description: keysAreLinux
              ? words.settingsHelperDescriptionLinux
              : words.settingsHelperDescription,
          children: [
            _StatusLine(
              label: words.settingsHelperLabel,
              status: _controller.helperRegistration,
            ),
            // Linux: an entry of the desktop's autostart (task 112).
            _StatusLine(
              label: words.settingsOpenAtLogin,
              status: _controller.loginItemRegistration,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                // Registering can take half a minute: it waits to learn whether
                // the helper actually came up, and runs the cycle again if it
                // did not. A button that looked idle through that would invite
                // a second press onto a cycle already running.
                FilledButton(
                  // Guarded by the cycle's own flag as well as by the general
                  // one. The cycle restarts the helper, which breaks and restores
                  // the connection, which sets refreshes going — and any of those
                  // finishing while the cycle runs would otherwise be enough to
                  // call the panel idle.
                  onPressed: acted(
                    const Act(
                      OwnerAction.settingsPress,
                      what: ActOf.helperRegister,
                    ),
                    _controller.isBusy || _controller.isRegisteringHelper
                        ? null
                        : _controller.registerHelper,
                  ),
                  child: _controller.isRegisteringHelper
                      ? _ButtonProgress(label: words.settingsRegistering)
                      : Text(words.settingsRegisterHelper),
                ),
                OutlinedButton(
                  onPressed: acted(
                    const Act(
                      OwnerAction.settingsPress,
                      what: ActOf.helperUnregister,
                    ),
                    _controller.isBusy || _controller.isRegisteringHelper
                        ? null
                        : _controller.unregisterHelper,
                  ),
                  child: Text(words.settingsUnregisterHelper),
                ),
                // What macOS answers is its own to say, so the press shows it
                // is under way rather than the answer it may not give.
                OutlinedButton(
                  onPressed: acted(
                    Act(
                      OwnerAction.settingChange,
                      what: ActOf.openAtLogin,
                      on:
                          _controller.loginItemRegistration !=
                          NativeServiceStatus.enabled,
                    ),
                    _controller.isChangingLoginItem
                        ? null
                        : () => _controller.setLoginItemEnabled(
                            _controller.loginItemRegistration !=
                                NativeServiceStatus.enabled,
                          ),
                  ),
                  child: _pressed(
                    _controller.loginItemRegistration ==
                            NativeServiceStatus.enabled
                        ? words.settingsDoNotOpenAtLogin
                        : words.settingsOpenAtLogin,
                    going: _controller.isChangingLoginItem,
                  ),
                ),
                TextButton(
                  onPressed: acted(
                    const Act(
                      OwnerAction.settingsPress,
                      what: ActOf.loginItems,
                    ),
                    _controller.showLoginItemsSettings,
                  ),
                  child: Text(
                    onLinux
                        ? words.settingsOpenAutostart
                        : words.noticeOpenLoginItems,
                  ),
                ),
              ],
            ),
          ],
        ),
        _HooksCard(controller: _controller, launches: launches),
        _GroupHeading(words.settingsGroupInstallation),
        _UpdatesCard(controller: _controller, openAddress: openAddress),
        // Beside the diagnostics: both are what saqlume writes of itself,
        // this one for the owner and never sent.
        _Section(
          title: words.settingsActionLogTitle,
          description: keysAreLinux
              ? words.settingsActionLogDescriptionLinux(
                  homeAsTilde(
                    Places.current.actions,
                    Platform.environment['HOME'] ?? '',
                  ),
                )
              : words.settingsActionLogDescription,
          trailing: ActionLogSwitch(window: window),
        ),
        _DiagnosticsCard(controller: _controller),
        _UninstallCard(controller: _controller),
      ],
    );
  }
}

/// Settings → Code editor: ask at each press, or open with this editor
/// without asking — the choice «Remember the choice» makes in the dialog,
/// and the way to take it back.
class _CodeEditorChoice extends StatefulWidget {
  const _CodeEditorChoice({required this.editors});

  final CodeEditors? editors;

  @override
  State<_CodeEditorChoice> createState() => _CodeEditorChoiceState();
}

class _CodeEditorChoiceState extends State<_CodeEditorChoice> {
  @override
  void initState() {
    super.initState();
    // An editor installed since the window came up is offered here too.
    unawaited(widget.editors?.refresh());
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final editors = widget.editors ?? CodeEditors.none;
    return ListenableBuilder(
      listenable: editors,
      builder: (context, _) {
        if (editors.installed.isEmpty) {
          return Text(
            keysAreLinux
                ? words.settingsCodeEditorNoneLinux
                : words.settingsCodeEditorNone,
            key: const Key('code-editor-none'),
            style: Theme.of(context).textTheme.bodySmall,
          );
        }
        // The segment for asking is the empty id: a set of segments takes
        // no null.
        const ask = '';
        return DesktopSegments<String>(
          key: const Key('code-editor-choice'),
          segments: [
            ButtonSegment(value: ask, label: Text(words.settingsCodeEditorAsk)),
            for (final editor in editors.installed)
              ButtonSegment(value: editor.id, label: Text(editor.name)),
          ],
          selected: {editors.chosen?.id ?? ask},
          act: (v) => Act(
            OwnerAction.settingChange,
            what: ActOf.codeEditor,
            on: v != ask,
          ),
          onSelectionChanged: (selection) =>
              editors.choose(selection.first == ask ? null : selection.first),
        );
      },
    );
  }
}

/// The monospaced font families of this Mac, as its host lists them.
Future<List<MonospaceFont>> askMonospaceFonts() =>
    const NativeControl().monospaceFonts();

/// Settings → Console font: the console's own Menlo, or a monospaced family
/// of the Mac, and the weight among that family's faces, each named in its
/// own face. A family chosen once and gone from the Mac since stays named,
/// so the choice shows what the window holds; a family without the chosen
/// weight takes the console back to regular.
class _ConsoleFontChoice extends StatefulWidget {
  const _ConsoleFontChoice({required this.window, required this.fonts});

  final WindowController window;
  final Future<List<MonospaceFont>> Function() fonts;

  @override
  State<_ConsoleFontChoice> createState() => _ConsoleFontChoiceState();
}

class _ConsoleFontChoiceState extends State<_ConsoleFontChoice> {
  var _fonts = const <MonospaceFont>[];

  @override
  void initState() {
    super.initState();
    unawaited(_list());
  }

  Future<void> _list() async {
    final fonts = await widget.fonts();
    if (mounted) setState(() => _fonts = fonts);
  }

  /// The upright faces of [family], or regular alone, unnamed, where the
  /// Mac named none: the menu names it in the owner's language.
  List<({int weight, String name})> _facesOf(String family) =>
      facesOfFont(_fonts, family);

  void _chooseFont(String? font) {
    final layout = widget.window.layout;
    final faces = _facesOf(font ?? standardConsoleFont);
    widget.window.setConsoleFont(font);
    bool gone(int? weight) =>
        weight != null && !faces.any((face) => face.weight == weight);
    if (gone(layout.consoleWeight)) widget.window.setConsoleWeight(null);
    if (gone(layout.consoleBold)) widget.window.setConsoleBold(null);
  }

  /// The name of [face] in the menus: the Mac's, or regular in the owner's
  /// language where the Mac named none.
  String _faceName(AppLocalizations words, ({int weight, String name}) face) =>
      face.name.isEmpty ? words.settingsConsoleWeightRegular : face.name;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    // The default is the empty name: a menu's value of null is no choice.
    const standard = '';
    return ListenableBuilder(
      listenable: widget.window,
      builder: (context, _) {
        final chosen = widget.window.layout.consoleFont;
        final family = chosen ?? standardConsoleFont;
        final weight = widget.window.layout.consoleWeight ?? 400;
        final faces = [
          ..._facesOf(family),
          if (!_facesOf(family).any((face) => face.weight == weight))
            (weight: weight, name: '$weight'),
        ]..sort((a, b) => a.weight.compareTo(b.weight));
        // Bold three steps up is the menu's 0: a menu's null is no choice.
        final bold = widget.window.layout.consoleBold ?? 0;
        final boldFaces = [
          ..._facesOf(family),
          if (bold != 0 && !_facesOf(family).any((face) => face.weight == bold))
            (weight: bold, name: '$bold'),
        ]..sort((a, b) => a.weight.compareTo(b.weight));
        final style = Theme.of(context).textTheme.bodyMedium;
        final families = [for (final font in _fonts) font.family];
        return Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            DropdownButton<String>(
              key: const Key('console-font-choice'),
              value: chosen ?? standard,
              isDense: true,
              style: style,
              items: [
                DesktopMenuItem(
                  value: standard,
                  child: Text(
                    words.settingsConsoleFontDefault(standardConsoleFont),
                  ),
                ),
                for (final font in [
                  ...families,
                  if (chosen != null && !families.contains(chosen)) chosen,
                ])
                  DesktopMenuItem(
                    value: font,
                    child: Text(font, style: TextStyle(fontFamily: font)),
                  ),
              ],
              onChanged: actedOn(
                (v) => Act(
                  OwnerAction.settingChange,
                  what: ActOf.consoleFont,
                  on: v != null && v != standard,
                ),
                (value) => _chooseFont(
                  value == null || value == standard ? null : value,
                ),
              ),
            ),
            DropdownButton<int>(
              key: const Key('console-weight-choice'),
              value: weight,
              isDense: true,
              style: style,
              items: [
                for (final face in faces)
                  DesktopMenuItem(
                    value: face.weight,
                    child: Text(
                      _faceName(words, face),
                      style: TextStyle(
                        fontFamily: family,
                        fontWeight: FontWeight.values[face.weight ~/ 100 - 1],
                      ),
                    ),
                  ),
              ],
              onChanged: actedOn(
                (v) => Act(
                  OwnerAction.settingChange,
                  what: ActOf.consoleWeight,
                  count: v,
                ),
                (value) => widget.window.setConsoleWeight(
                  value == null || value == 400 ? null : value,
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(words.settingsConsoleBoldLabel, style: style),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  key: const Key('console-bold-choice'),
                  value: bold,
                  isDense: true,
                  style: style,
                  items: [
                    DesktopMenuItem(
                      value: 0,
                      child: Text(words.settingsConsoleBoldAuto),
                    ),
                    for (final face in boldFaces)
                      DesktopMenuItem(
                        value: face.weight,
                        child: Text(
                          _faceName(words, face),
                          style: TextStyle(
                            fontFamily: family,
                            fontWeight:
                                FontWeight.values[face.weight ~/ 100 - 1],
                          ),
                        ),
                      ),
                  ],
                  onChanged: actedOn(
                    (v) => Act(
                      OwnerAction.settingChange,
                      what: ActOf.consoleBold,
                      count: v,
                    ),
                    (value) => widget.window.setConsoleBold(
                      value == null || value == 0 ? null : value,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _UninstallChoice {
  const _UninstallChoice({required this.deleteLocalData});

  final bool deleteLocalData;
}

/// Asked before a removal while the helper is taken off: the removal goes
/// through it, so it is registered for the time being first (task 429).
/// True to go on.
class _UninstallRegisterDialog extends StatelessWidget {
  const _UninstallRegisterDialog();

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return AppDialog(
      title: words.uninstallRegisterTitle,
      actions: [
        TextButton(
          // The way out takes the focus, as in the removal's own dialog.
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.uninstallCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.uninstallRegisterGo),
        ),
      ],
      children: [Text(words.uninstallRegisterBody)],
    );
  }
}

class _UninstallDialog extends StatefulWidget {
  const _UninstallDialog({
    required this.plan,
    required this.helperRegistration,
    required this.claudeThemes,
    required this.dataFolders,
    this.removal,
    this.unsent = const [],
  });

  final UninstallPlan plan;
  final NativeServiceStatus? helperRegistration;

  /// Saqlume's theme of Claude Code on the disk, as the dialog writes it.
  final List<String> claudeThemes;

  /// The folders the Trash takes with the data, as the host counted them
  /// when the removal began: on Linux the window's and the helper's own,
  /// when it was set up under another XDG_DATA_HOME (task 431); on the Mac
  /// the data, the journal and the caches (task 640).
  final List<String> dataFolders;

  /// The Mac's: whether the app goes too, and from where.
  final Removal? removal;

  /// The windows whose typed text the quit would lose, by name.
  final List<String> unsent;

  @override
  State<_UninstallDialog> createState() => _UninstallDialogState();
}

class _UninstallDialogState extends State<_UninstallDialog> {
  var _deleteLocalData = false;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return AppDialog(
      title: keysAreLinux ? words.uninstallTitleLinux : words.uninstallTitle,
      actions: [
        TextButton(
          // The focus goes to the way out: what waits behind the other button
          // takes saqlume off the machine, and a dialog answering Enter with
          // that would be a trap.
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.uninstallCancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed: () =>
              Navigator.of(context)
                  .pop(_UninstallChoice(deleteLocalData: _deleteLocalData)),
          child: Text(words.settingsRemove),
        ),
      ],
      children: [
        Text(words.uninstallWillRemove, style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        for (final integration in widget.plan.integrations)
          Text('· ${_integrationLabel(words, integration)}'),
        if (widget.claudeThemes.isNotEmpty)
          Text(words.uninstallClaudeTheme(widget.claudeThemes.join(', '))),
        Text(
          words.uninstallHelperRegistration(
            _registrationLabel(words, widget.helperRegistration),
          ),
        ),
        if (keysAreLinux) Text(words.uninstallDesktopEntriesLinux),
        if (widget.removal case final removal?) ...[
          if (removal.app case final app?)
            Text(words.uninstallItself(app))
          else ...[
            const SizedBox(height: 12),
            Text(words.uninstallFromImage),
          ],
          const SizedBox(height: 12),
          Text(
            removal.app == null
                ? words.uninstallQuits
                : words.uninstallQuitsForTheTrash,
          ),
          if (widget.unsent.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              words.quitUnsent(widget.unsent.join(', ')),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
        ],
        const SizedBox(height: 12),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _deleteLocalData,
          onChanged: (value) =>
              setState(() => _deleteLocalData = value ?? false),
          title: Text(
            widget.removal == null
                ? words.uninstallMoveData
                : words.uninstallMoveDataAndCaches,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final folder in widget.dataFolders)
                Text(homeAsTilde(folder, _home)),
              if (_linuxProgramFolder() case final folder?) ...[
                const SizedBox(height: 4),
                Text(words.uninstallMoveDataQuitsLinux(folder)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// An integration this build cannot name is shown as the helper spelled it:
  /// the owner is about to remove it, and a name he cannot check is worse than
  /// an unfamiliar one.
  static String _integrationLabel(AppLocalizations words, String integration) =>
      switch (integration) {
        'codex_hook' => words.integrationCodexHook,
        'claude_hook' => words.integrationClaudeHook,
        'agy_hook' => words.integrationAntigravityHook,
        'telegram' => words.integrationTelegram,
        _ => integration,
      };
}

/// The home folder the paths of a removal are written from.
String get _home =>
    (NativeControl.linux?.environment ?? Platform.environment)['HOME'] ?? '';

/// macOS did not let the app go to the Trash, with everything else gone: what
/// is left for the owner, and the app quits once they have read it.
class _AppStayedDialog extends StatelessWidget {
  const _AppStayedDialog({required this.app});

  final String app;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return AppDialog(
      title: words.uninstallAppStayedTitle,
      actions: [
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.uninstallAppStayedShow),
        ),
      ],
      children: [
        Text(words.uninstallAppStayed),
        const SizedBox(height: 6),
        SelectableText(app),
        const SizedBox(height: 6),
        Text(words.uninstallAppStayedWarning),
      ],
    );
  }
}

/// The folder of the window's program on Linux as the owner reads it, the
/// home folder written `~`: what is left to delete after a removal, for
/// starting saqlume from it installs the helper again (task 421). None off
/// Linux's host, where the app goes to the Trash.
String? _linuxProgramFolder() {
  final linux = NativeControl.linux;
  if (linux == null) return null;
  return homeAsTilde(
    File(linux.windowProgram).parent.path,
    linux.environment['HOME'] ?? '',
  );
}

/// What a registration status is called on the page.
///
/// Beside the dialog rather than inside it: the two status lines at the top of
/// the page read the same words, and they used to reach into the uninstall
/// dialog's own state to get them — a private of a widget that is not on screen
/// at the time.
String _registrationLabel(
  AppLocalizations words,
  NativeServiceStatus? status,
) => switch (status) {
  null => words.registrationUnknown,
  NativeServiceStatus.notRegistered => words.registrationNotRegistered,
  NativeServiceStatus.withdrawn => words.registrationWithdrawn,
  NativeServiceStatus.enabled => words.registrationEnabled,
  NativeServiceStatus.requiresApproval => words.registrationWaitingApproval,
  NativeServiceStatus.notFound => words.registrationNotFound,
  NativeServiceStatus.unknown => words.registrationUnknown,
};

class _DiagnosticPreviewDialog extends StatelessWidget {
  const _DiagnosticPreviewDialog({required this.manifest});

  final DiagnosticManifest manifest;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return AppDialog(
      title: words.exportTitle,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(words.uninstallCancel),
        ),
        FilledButton(
          // Nothing here is undoable — it writes a folder the owner named — so
          // the focus goes to the way on.
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(words.exportConfirm),
        ),
      ],
      children: [
        Text(
          words.exportPrepared(formatClockTime(words, manifest.createdAt)),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        for (final file in manifest.files)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(file.path, style: theme.textTheme.titleSmall),
                Text(
                  file.fields.join(', '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// A button's words, with a spinner beside them while its press is under way.
Widget _pressed(String label, {required bool going}) =>
    going ? _ButtonProgress(label: label, filled: false) : Text(label);

/// A spinner beside a label, for a button that is going to be a while.
class _ButtonProgress extends StatelessWidget {
  const _ButtonProgress({required this.label, this.filled = true});

  final String label;

  /// Whether it stands on a filled button's colour. Any other button lends
  /// it the colour of its words.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: filled
                ? Theme.of(context).colorScheme.onPrimary
                : DefaultTextStyle.of(context).style.color,
          ),
        ),
        const SizedBox(width: 10),
        Text(label),
      ],
    );
  }
}

/// A control under a line naming what it sets.
class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 8),
      child,
    ],
  );
}

/// How long a shut lid may be held.
///
/// The same shape as the repeat interval below and for the same reason: the
/// wire carries a number rather than a closed list, so a value set by another
/// build has to be offered alongside the rest rather than snapped to the
/// nearest — which would show the owner a setting he never made.
///
/// The list runs long on purpose. The hold exists for the owner who shut his
/// Mac and walked away while an agent worked, and a night is the commonest
/// shape of that. «No limit» has to stay reachable too: a shut lid with an
/// external display is a way of working, not a mistake.
class _LidHoldLimitChoice extends StatelessWidget {
  const _LidHoldLimitChoice({required this.settings, required this.controller});

  final Settings settings;
  final AppController controller;

  static const _offered = <Duration>[
    Duration.zero,
    Duration(hours: 1),
    Duration(hours: 4),
    Duration(hours: 8),
  ];

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final chosen = settings.lidHoldTimeLimit;
    final choices = [..._offered, if (!_offered.contains(chosen)) chosen]
      ..sort();
    return DesktopSegments<Duration>(
      key: const Key('setting-lid-hold-limit'),
      segments: [
        for (final limit in choices)
          ButtonSegment(
            value: limit,
            label: Text(
              limit == Duration.zero
                  ? words.settingsLidHoldLimitNever
                  : formatDuration(words, limit),
            ),
          ),
      ],
      selected: {chosen},
      act: (v) => Act(
        OwnerAction.settingChange,
        what: ActOf.lidHoldLimit,
        count: v.inSeconds,
      ),
      onSelectionChanged: (selection) => controller.changeSetting(
        HelperSetting.lidHoldTimeLimit,
        selection.first,
      ),
    );
  }
}

/// How often a held condition repeats itself in Telegram.
///
/// The wire carries a number rather than a closed list of choices, so the panel
/// has to be able to show one it does not offer — a value set by another build,
/// or by a later one with a longer list. Such a value is offered alongside the
/// rest rather than snapped to the nearest, which would show the owner a setting
/// he never made.
class _RepeatChoice extends StatelessWidget {
  const _RepeatChoice({required this.settings, required this.controller});

  final Settings settings;
  final AppController controller;

  static const _offered = <Duration>[
    Duration.zero,
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(hours: 1),
  ];

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final chosen = settings.telegramUpdateInterval;
    final choices = [..._offered, if (!_offered.contains(chosen)) chosen]
      ..sort();
    return DesktopSegments<Duration>(
      segments: [
        for (final interval in choices)
          ButtonSegment(
            value: interval,
            label: Text(
              interval == Duration.zero
                  ? words.settingsRepeatNever
                  : formatDuration(words, interval),
            ),
          ),
      ],
      selected: {chosen},
      act: (v) => Act(
        OwnerAction.settingChange,
        what: ActOf.telegramRepeat,
        count: v.inSeconds,
      ),
      onSelectionChanged: (selection) => controller.changeSetting(
        HelperSetting.telegramRepeat,
        selection.first,
      ),
    );
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({required this.rule, required this.controller});

  final RuleDescription rule;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final copy = ruleCopy(words)[rule.id];
    final own = rule.runsByOwnNumbers;
    final numbers = ruleNumbers(words, rule).join(' ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // A rule this build has no words for is still shown, by the only
                // name there is. Hiding it would hide that it is running.
                Text(copy?.title ?? rule.id, style: theme.textTheme.titleSmall),
                if (copy != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    copy.watches,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (own && numbers.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(numbers, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (rule.sensitivity case final current?)
            // None is the owner's own numbers.
            DropdownButton<RuleSensitivity?>(
              value: own ? null : current,
              isDense: true,
              itemHeight: null,
              iconSize: 16,
              style: theme.textTheme.bodySmall,
              underline: const SizedBox.shrink(),
              onChanged: actedOn(
                (v) => Act(
                  OwnerAction.settingChange,
                  what: v == null
                      ? ActOf.ruleOwnNumbers
                      : ActOf.ruleSensitivity,
                  to: v,
                ),
                (chosen) {
                  if (chosen != null) {
                    controller.gradeRule(rule.id, chosen);
                  } else if (!own) {
                    controller.gradeRule(
                      rule.id,
                      rule.ownGrade ?? RuleSensitivity.medium,
                      keepNumbers: true,
                    );
                  }
                },
              ),
              items: [
                for (final value in rule.sensitivities)
                  DesktopMenuItem(
                    value: value,
                    child: Text(sensitivityLabel(words, value)),
                  ),
                if (rule.ownNumbers)
                  DesktopMenuItem(
                    value: null,
                    child: Text(words.sensitivityOwnNumbers),
                  ),
              ],
            )
          else
            // Running at a setting this build cannot name. Offering a choice would
            // mean offering to replace it with something else without saying so.
            Text(rule.sensitivityName, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// A word over a run of sections, so a page of twelve cards is read as five
/// things rather than as a list.
///
/// Quieter than a section's own title and louder than its description: it has to
/// group what is under it without competing with it.
class _GroupHeading extends StatelessWidget {
  const _GroupHeading(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      // Room above it, none below: the gap under it belongs to the card, which
      // carries its own.
      padding: const EdgeInsets.only(left: 2, top: 6, bottom: 6),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}

/// A [SectionCard] of the Settings, which the panel may open by its [place].
class _Section extends StatelessWidget {
  const _Section({
    this.place,
    required this.title,
    required this.description,
    this.trailing,
    this.children = const [],
  });

  final String title;
  final String description;

  /// See [SectionCard.trailing].
  final Widget? trailing;

  final List<Widget> children;

  /// The address the panel opens this card by, and whom to ask whether it did.
  final (DashboardAnchor, AppController)? place;

  /// Scrolls the page to this card when the panel asked for it, once, after the
  /// frame that laid it out — the way the overview goes to its charts. The
  /// card is drawn on every build of the page, so the address is given up as
  /// soon as it is read.
  void _comeIntoViewIfAsked(BuildContext context) {
    final place = this.place;
    if (place == null) return;
    final (anchor, controller) = place;
    if (controller.anchor != anchor) return;
    controller.anchorShown();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 200),
          alignment: 0.1,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    _comeIntoViewIfAsked(context);
    return SectionCard(
      title: title,
      description: description,
      trailing: trailing,
      children: children,
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.label, required this.status});

  final String label;
  final NativeServiceStatus? status;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text('$label: ${_registrationLabel(words, status)}'),
    );
  }
}

/// Everything about the Telegram channel, with the state that belongs to it.
///
/// Its own widget because its state is its own: an unsent token, a code handed
/// out, and the snapshot that code was issued against. Held a floor above, a
/// code arriving redrew twelve sections, four segmented buttons and every rule
/// row on the page.
class _TelegramCard extends StatefulWidget {
  const _TelegramCard({required this.controller});

  final AppController controller;

  @override
  State<_TelegramCard> createState() => _TelegramCardState();
}

class _TelegramCardState extends State<_TelegramCard> {
  final _token = TextEditingController();
  BindingChallenge? _binding;

  /// When the snapshot that was current at the moment the code was handed out
  /// had been taken. A snapshot no newer than this one was taken before the code
  /// existed and cannot say it is spent.
  DateTime? _bindingIssuedAgainst;

  AppController get _controller => widget.controller;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  /// The code still worth showing, or nothing.
  ///
  /// The helper is the one who knows: it holds the outstanding code and spends
  /// it, and it answers the owner in Telegram rather than here. Two things
  /// qualify that answer. A snapshot taken before the code was asked for cannot
  /// say the code is spent — believing one would blink the code off the screen
  /// until the next snapshot arrived. And a code past its expiry is gone whether
  /// or not anyone noticed, so it is read against the helper's clock rather than
  /// this machine's.
  BindingChallenge? _pendingBinding(TelegramChannelState telegram) {
    final binding = _binding;
    if (binding == null) return null;
    final capturedAt = _controller.snapshot?.capturedAt;
    if (capturedAt == null) return binding;
    if (!capturedAt.isBefore(binding.expiresAt)) return null;
    final issuedAgainst = _bindingIssuedAgainst;
    if (issuedAgainst != null && !capturedAt.isAfter(issuedAgainst)) {
      return binding;
    }
    return telegram.bindPending ? binding : null;
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final settings = _controller.settings;
    final telegram = _controller.telegram;
    return _Section(
      title: words.settingsTelegramTitle,
      description: keysAreLinux
          ? words.settingsTelegramDescriptionLinux
          : words.settingsTelegramDescription,
      children: [
        DesktopSwitchTile(
          contentPadding: EdgeInsets.zero,
          value: settings.telegramEnabled,
          title: Text(words.settingsTelegramSend),
          act: (v) =>
              Act(OwnerAction.settingChange, what: ActOf.telegram, on: v),
          onChanged: (enabled) =>
              _controller.changeSetting(HelperSetting.telegram, enabled),
        ),
        const SizedBox(height: 8),
        Text(
          words.settingsTelegramRepeat,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 8),
        _RepeatChoice(settings: settings, controller: _controller),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _token,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: words.settingsBotToken,
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: acted(
                const Act(OwnerAction.settingsPress, what: ActOf.telegramToken),
                () async {
                  final token = _token.text.trim();
                  if (token.isEmpty) return;
                  // Taken before the await rather than after it.
                  final messenger = ScaffoldMessenger.of(context);
                  // The command answers for itself. Read off the shared
                  // error instead, this said whatever happened last anywhere
                  // in the window — a refresh that failed meanwhile called a
                  // saved token a refusal, and the other way round.
                  final saved = await _controller.setTelegramToken(token);
                  // The field is obscured and clears itself on success, so
                  // without a word here saving looked exactly like doing
                  // nothing. A refusal already speaks for itself above.
                  if (!saved || !mounted) return;
                  _token.clear();
                  messenger.showSnackBar(
                    SnackBar(content: Text(words.settingsBotTokenSaved)),
                  );
                },
              ),
              child: Text(words.settingsSaveToken),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // The token is write-only by design, so the panel can say that one
        // is stored and never what it is. Without this line, reopening the
        // panel told the owner nothing at all. A locked KWallet (Linux, task
        // 109) cannot say either way, and «none stored» would send the owner
        // to save a token the wallet may well hold.
        Text(
          telegram.hasToken
              ? words.settingsBotTokenStored
              : telegram.storeLocked
              ? words.settingsBotTokenStoreLocked
              : words.settingsNoBotToken,
        ),
        const SizedBox(height: 12),
        // Of the snapshot's hour this row alone goes: heard of here, the
        // page is not built again for it.
        ListenableSelector(
          listenable: _controller,
          selector: (controller) => _pendingBinding(controller.telegram),
          builder: (context, _, pending, _) => Row(
            children: [
              OutlinedButton(
                onPressed: acted(
                  const Act(
                    OwnerAction.settingsPress,
                    what: ActOf.telegramLink,
                  ),
                  () async {
                    final issuedAgainst = _controller.snapshot?.capturedAt;
                    final binding = await _controller.beginBinding();
                    if (binding != null && mounted) {
                      setState(() {
                        _binding = binding;
                        _bindingIssuedAgainst = issuedAgainst;
                      });
                    }
                  },
                ),
                child: Text(words.settingsLinkChat),
              ),
              const SizedBox(width: 12),
              // A pending code outranks the status line: the helper
              // overwrites a binding without complaint, so a chat already
              // linked is no reason to swallow a fresh code.
              if (pending case final binding?) ...[
                // Thirty-five characters of hex, and the sentence around them
                // used to be a plain label: unselectable, so the only way into
                // Telegram was to copy it off the screen by eye. The button
                // carries the whole command, which is what gets pasted.
                Expanded(
                  child: SelectableText(
                    words.settingsBindCommand(
                      binding.displayCode,
                      formatClockTime(words, binding.expiresAt),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: acted(
                    const Act(
                      OwnerAction.copyPress,
                      place: ActOf.settings,
                      what: ActOf.command,
                    ),
                    () async {
                      // Taken before the await rather than after it: the context
                      // this came from may be gone by then.
                      final messenger = ScaffoldMessenger.of(context);
                      await Clipboard.setData(
                        ClipboardData(text: '/bind ${binding.displayCode}'),
                      );
                      messenger.showSnackBar(
                        SnackBar(content: Text(words.settingsCopiedPaste)),
                      );
                    },
                  ),
                  icon: const AgentMark(AgentSign.copy, size: 18),
                  label: Text(words.settingsCopyCommand),
                ),
              ] else
                Expanded(
                  child: Text(
                    telegram.chatLinked
                        ? words.settingsChatLinked
                        : words.settingsNoChatLinked,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Whether saqlume looks for a newer version of itself, and what the last look
/// found.
class _UpdatesCard extends StatefulWidget {
  const _UpdatesCard({required this.controller, required this.openAddress});

  final AppController controller;
  final void Function(Uri address)? openAddress;

  @override
  State<_UpdatesCard> createState() => _UpdatesCardState();
}

class _UpdatesCardState extends State<_UpdatesCard> {
  /// GitHub is being asked at a press: a second one would only wait for the
  /// same answer.
  bool _asking = false;

  /// What came of the last press, and when GitHub had last answered by then:
  /// an answer since says more than a press that failed.
  ({UpdateLook look, DateTime? over})? _pressed;

  AppController get _controller => widget.controller;

  Future<void> _check() async {
    setState(() => _asking = true);
    final look = await _controller.checkForUpdates();
    if (!mounted) return;
    setState(() {
      _asking = false;
      _pressed = look == null
          ? null
          : (look: look, over: _controller.updates?.checkedAt);
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final updates = _controller.updates;
    final refused = _refused(words, updates);
    return _Section(
      title: words.settingsUpdatesTitle,
      description: words.settingsUpdatesDescription,
      children: [
        DesktopSwitchTile(
          contentPadding: EdgeInsets.zero,
          value: _controller.settings.updateChecksEnabled,
          title: Text(words.settingsCheckForUpdates),
          act: (v) =>
              Act(OwnerAction.settingChange, what: ActOf.updateChecks, on: v),
          onChanged: (enabled) =>
              _controller.changeSetting(HelperSetting.updateChecks, enabled),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton(
              onPressed: _asking
                  ? null
                  : acted(
                      const Act(
                        OwnerAction.settingsPress,
                        what: ActOf.updateCheck,
                      ),
                      () => unawaited(_check()),
                    ),
              child: Text(words.settingsCheckNow),
            ),
            if (refused != null) Text(refused),
            // A look that failed takes no news away: the version stays said,
            // beside the link to the release it names.
            if (updates != null) Text(_found(words, updates)),
            if ((updates?.newer, widget.openAddress) case (
              final newer?,
              final open?,
            ))
              TextButton(
                onPressed: acted(
                  const Act(OwnerAction.settingsPress, what: ActOf.release),
                  () => open(newer.page),
                ),
                child: Text(words.releaseOpenPage),
              ),
          ],
        ),
      ],
    );
  }

  /// Why the last press found nothing; null when it did, or none was.
  String? _refused(AppLocalizations words, Updates? updates) {
    final pressed = _pressed;
    if (pressed == null || pressed.over != updates?.checkedAt) return null;
    return switch (pressed.look) {
      UpdateLook.answered => null,
      UpdateLook.nowhere => words.releaseNoFeed,
      UpdateLook.noRelease => words.releaseNoneOut,
      UpdateLook.unreachable => words.releaseUnreachable,
      UpdateLook.failed => words.releaseFailed,
    };
  }

  static String _found(AppLocalizations words, Updates updates) {
    final current = updates.currentVersion;
    final at = updates.checkedAt;
    if (at == null) return words.releaseUnchecked(current);
    final checked = formatTimeNear(words, at, now: clock.now());
    return switch (updates.newer) {
      final newer? => words.releaseNewer(newer.version, current, checked),
      null => words.releaseCurrent(current, checked),
    };
  }
}

/// What saqlume would write out about itself, and where. The folder is a draft
/// until the owner presses export, so it lives with the field that holds it.
class _DiagnosticsCard extends StatefulWidget {
  const _DiagnosticsCard({required this.controller});

  final AppController controller;

  @override
  State<_DiagnosticsCard> createState() => _DiagnosticsCardState();
}

class _DiagnosticsCardState extends State<_DiagnosticsCard> {
  late final _destination = TextEditingController(text: _defaultExportPath);

  AppController get _controller => widget.controller;

  @override
  void dispose() {
    _destination.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return _Section(
      title: words.settingsDiagnosticsTitle,
      description: words.settingsDiagnosticsDescription,
      children: [
        TextField(
          controller: _destination,
          decoration: InputDecoration(
            labelText: words.settingsExportFolder,
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: acted(
            const Act(OwnerAction.settingsPress, what: ActOf.exportPreview),
            _previewDiagnostics,
          ),
          child: Text(words.settingsPreviewExport),
        ),
      ],
    );
  }

  Future<void> _previewDiagnostics() async {
    final words = AppLocalizations.of(context)!;
    final manifest = await _controller.previewDiagnostics();
    if (manifest == null || !mounted) return;
    final approved = await showAppDialog<bool>(
      dialog: ActOf.exportPreview,
      context: context,
      builder: (context) => _DiagnosticPreviewDialog(manifest: manifest),
    );
    if (approved != true || !mounted) return;
    final filename = await _controller.exportDiagnostics(
      manifestHash: manifest.approvalHash,
      destinationPath: _destination.text.trim(),
    );
    if (filename == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          words.settingsWroteFile(filename, _destination.text.trim()),
        ),
      ),
    );
  }

  static String get _defaultExportPath {
    final home = Platform.environment['HOME'];
    return home == null ? '/tmp' : '$home/Downloads';
  }
}

/// The one card that takes saqlume off the machine. The chain behind it runs
/// for seconds and outlives the card, which the owner may leave: whether it
/// runs is the controller's to say ([AppController.isUninstalling]), and its
/// windows are shown by the app's own navigator.
class _UninstallCard extends StatefulWidget {
  const _UninstallCard({required this.controller});

  final AppController controller;

  @override
  State<_UninstallCard> createState() => _UninstallCardState();
}

class _UninstallCardState extends State<_UninstallCard> {
  /// The removal is registering the helper the owner took off: said on its
  /// button, where he pressed, and not only on the helper's card higher up
  /// the page (review of task 429, finding 2).
  bool _registering = false;

  /// A press is on its way to its window: what the removal takes and what the
  /// quit would lose are asked first, and codex may take a second to answer.
  bool _asking = false;

  AppController get _controller => widget.controller;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return _Section(
      title: words.settingsRemoveTitle,
      description: keysAreLinux
          ? words.settingsRemoveDescriptionLinux
          : words.settingsRemoveDescription,
      children: [
        // Built again as the removal begins and ends, not at every word of
        // the helper.
        ListenableSelector(
          listenable: _controller,
          selector: (controller) => controller.isUninstalling,
          builder: (context, _, uninstalling, _) => OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            // The chain behind this takes seconds and cannot be run twice at
            // once: the second pass would talk to a helper the first one is
            // already taking down.
            onPressed: acted(
              const Act(OwnerAction.settingsPress, what: ActOf.uninstall),
              _asking || uninstalling ? null : _uninstall,
            ),
            child: _registering
                ? _ButtonProgress(
                    label: words.settingsRegistering,
                    filled: false,
                  )
                : Text(
                    keysAreLinux
                        ? words.settingsRemoveButtonLinux
                        : words.settingsRemoveButton,
                  ),
          ),
        ),
      ],
    );
  }

  Future<void> _uninstall() async {
    setState(() => _asking = true);
    try {
      await _askAndRemove();
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  Future<void> _askAndRemove() async {
    final words = AppLocalizations.of(context)!;
    // The removal goes through the helper, and only a live one says what it
    // set up. One the owner took off is registered for the time being, on
    // his word, before anything else is asked (task 429); in any other
    // silence the plan's refusal says why.
    if (!_controller.isConnected &&
        (_controller.helperRegistration == NativeServiceStatus.notRegistered ||
            _controller.helperHeldOff)) {
      final go = await showAppDialog<bool>(
        dialog: ActOf.uninstallRegister,
        context: context,
        builder: (context) => const _UninstallRegisterDialog(),
      );
      if (go != true || !mounted) return;
      setState(() => _registering = true);
      var registered = false;
      await _controller.whileUninstalling(() async {
        registered = await _controller.registerHelperToUninstall();
      });
      if (!mounted) return;
      setState(() => _registering = false);
      if (!registered) return;
    }
    final plan = await _controller.prepareUninstall();
    if (plan == null || !mounted) return;
    // Counted once, so that what the dialog names is what goes to the Trash:
    // on Linux the uninstall below names the folder it took anew, and one an
    // earlier removal left would drop out between them (review of task 431,
    // finding 2).
    final Removal? removal;
    final List<String> dataFolders;
    var unsent = const <String>[];
    if (NativeControl.linux case final linux?) {
      removal = null;
      dataFolders = linux.localDataFolders(extra: [?plan.dataDirectory]).taken;
    } else {
      removal = await _controller.describeRemoval();
      if (removal == null || !mounted) return;
      dataFolders = removal.folders;
      unsent = await _controller.unsentTexts?.call() ?? const [];
      if (!mounted) return;
    }
    final choice = await showAppDialog<_UninstallChoice>(
      dialog: ActOf.uninstall,
      context: context,
      builder: (context) => _UninstallDialog(
        plan: plan,
        helperRegistration: _controller.helperRegistration,
        claudeThemes: [
          if (_controller.claudeThemes case final shelf?)
            for (final path in shelf.present) shelf.shown(path),
        ],
        dataFolders: dataFolders,
        removal: removal,
        unsent: unsent,
      ),
    );
    if (choice == null || !mounted) return;
    // From here on nothing asks whether the card is still there: the owner
    // may leave the page, and the removal still has things to say.
    final navigator = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.of(context);
    await _controller.whileUninstalling(
      () => _Uninstall(
        controller: _controller,
        words: words,
        navigator: navigator,
        messenger: messenger,
        deleteLocalData: choice.deleteLocalData,
        dataFolders: dataFolders,
        removal: removal,
      ).run(),
    );
  }
}

/// The removal itself, once the owner has said yes.
class _Uninstall {
  const _Uninstall({
    required this.controller,
    required this.words,
    required this.navigator,
    required this.messenger,
    required this.deleteLocalData,
    required this.dataFolders,
    required this.removal,
  });

  final AppController controller;
  final AppLocalizations words;
  final NavigatorState navigator;
  final ScaffoldMessengerState messenger;
  final bool deleteLocalData;
  final List<String> dataFolders;

  /// The Mac's, where the app itself goes too; none on Linux.
  final Removal? removal;

  Future<void> run() async {
    // Every step is a precondition of the next one, so a refusal ends the
    // removal here. The refusal has already said why, above the card; going
    // on would take the application away while its hooks are still in place.
    if (!await controller.removeIntegrations()) return;
    // The window's own, as it writes them: no helper takes part. A theme
    // left behind stops nothing — no session but saqlume's asks for it —
    // so the removal goes on and says which.
    final themeLeft = _removeThemes();
    if (removal == null && themeLeft != null) {
      messenger.showSnackBar(SnackBar(content: Text(themeLeft)));
    }
    if (!await controller.shutdownHelper()) return;
    // The helper answers the shutdown before it is gone, and the Trash
    // refuses to take a directory a live helper is still writing to. The
    // socket going quiet is the only evidence that the process actually
    // left — and giving up waiting is news, not a step that passed.
    if (!await controller.waitForHelperToStop()) {
      messenger.showSnackBar(
        SnackBar(content: Text(words.settingsRemoveHelperStillThere)),
      );
      return;
    }
    if (!await controller.removeHelper()) return;
    if (removal case final removal?) {
      await _finishOnMac(removal, themeLeft);
    } else {
      await _finishOnLinux();
    }
  }

  String? _removeThemes() {
    final shelf = controller.claudeThemes;
    final left = shelf?.remove() ?? const [];
    if (shelf == null || left.isEmpty) return null;
    return words.settingsRemoveThemeLeft(left.map(shelf.shown).join(', '));
  }

  /// The data when the owner ticked it, then the app itself, the last to go:
  /// a refusal before it leaves what to try again with (task 640).
  Future<void> _finishOnMac(Removal removal, String? themeLeft) async {
    final stayed = deleteLocalData ? await controller.takeLocalData() : null;
    // One window with all that is left, waiting for the press: a bar would
    // go unread with the app, which quits next. Said after a refusal of the
    // data too, for the hooks are gone by then.
    final left = [
      ?themeLeft,
      ..._leftovers(),
      if (stayed != null && stayed.isNotEmpty)
        words.settingsRemoveLeftFolders(_shown(stayed)),
    ];
    if (left.isNotEmpty) await _say(left.join('\n'));
    // The refusal has said why: the data is where it was, and so is the app.
    if (deleteLocalData && stayed == null) return;
    final app = removal.app;
    if (app == null) {
      // The first window said that the app stays. One left to open at login
      // would register the helper again.
      await controller.setLoginItemEnabled(false);
    } else if (!await controller.trashApp()) {
      await controller.setLoginItemEnabled(false);
      if (navigator.mounted) {
        final show = await showAppDialog<bool>(
          dialog: ActOf.uninstallAppStayed,
          context: navigator.context,
          builder: (context) => _AppStayedDialog(app: app),
        );
        if (show ?? false) await const NativeControl().selectInFinder(app);
      }
    }
    await controller.quitAfterRemoval();
  }

  Future<void> _finishOnLinux() async {
    // The window's autostart entry stays with no bundle to take it away,
    // and would open the window at the next login, which installs the
    // helper again (task 112). The menu's entry and icon, which the window
    // put there itself with no installer to take them away (task 114,
    // design §5).
    await controller.setLoginItemEnabled(false);
    NativeControl.linux?.removeFromMenu();
    // What could not be taken away, with how to (task 111).
    if (_leftovers().join('\n') case final said when said.isNotEmpty) {
      if (deleteLocalData) {
        // The window quits right after: a bar would go with it unread,
        // and the token stay in the wallet unsaid (review of task 111,
        // round 2, finding 2). A dialog waits for the press.
        await _say(said);
      } else {
        messenger.showSnackBar(
          SnackBar(
            duration: const Duration(minutes: 1),
            showCloseIcon: true,
            content: SelectableText(said),
          ),
        );
      }
    }
    if (deleteLocalData) {
      // The app quits from here: a word about the removal would be read
      // by nobody.
      await controller.trashLocalDataAndQuit(extra: dataFolders);
      return;
    }
    if (_linuxProgramFolder() case final folder?) {
      messenger.showSnackBar(
        SnackBar(content: Text(words.settingsRemovedIntegrationsLinux(folder))),
      );
    }
  }

  /// What the helper could not take away, a line each with how to.
  List<String> _leftovers() {
    final left = controller.helperLeftovers;
    if (left == null) return const [];
    return [
      if (left.telegram == 'locked')
        words.settingsRemoveLeftTelegramLocked(HelperLeftovers.tokenEntry),
      if (left.telegram == 'unavailable')
        words.settingsRemoveLeftTelegramUnavailable(HelperLeftovers.tokenEntry),
      if (left.hooks.isNotEmpty)
        words.settingsRemoveLeftHooks(_shown(left.hooks)),
      if (left.claudeServer)
        words.settingsRemoveLeftClaudeServer(HelperLeftovers.claudeRemoval),
    ];
  }

  static String _shown(List<String> folders) => folders
      .map(
        (folder) =>
            formatHomePath(folder, home: Platform.environment['HOME'] ?? ''),
      )
      .join(', ');

  Future<void> _say(String said) async {
    if (!navigator.mounted) return;
    await showAppDialog<void>(
      dialog: ActOf.uninstallLeft,
      context: navigator.context,
      builder: (context) => AppDialog(
        title: words.uninstallLeftTitle,
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(MaterialLocalizations.of(context).okButtonLabel),
          ),
        ],
        children: [SelectableText(said)],
      ),
    );
  }
}

/// Which rules are running and how readily. The catalogue is not in the
/// What stands in each agent's hook configuration, and the one button that
/// follows from it.
///
/// «Install» and «Repair» used to stand side by side and call the same thing,
/// because nothing on the wire said which word was true. The helper reads the
/// configuration now, so the row says what it found and offers the press that
/// fits. Asked when the page opens, for the same reason the rules are: it
/// changes when the owner changes it, not every five seconds.
class _HooksCard extends StatefulWidget {
  const _HooksCard({required this.controller, required this.launches});

  final AppController controller;

  /// Which agents are not on this Mac: [LaunchController.missing].
  final LaunchController launches;

  @override
  State<_HooksCard> createState() => _HooksCardState();
}

class _HooksCardState extends State<_HooksCard> {
  AppController get _controller => widget.controller;

  /// The agents not on this Mac, asked as the page opens; none until they
  /// are known.
  List<AgentVendor> _missing = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_controller.refreshHooks());
    unawaited(
      widget.launches.missing().then((missing) {
        if (mounted) setState(() => _missing = missing);
      }, onError: (Object _) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return _Section(
      place: (DashboardAnchor.hooks, _controller),
      title: words.settingsHooksTitle,
      description: words.settingsHooksDescription,
      children: [
        // The bridge is one file under every hook, so its press stands once,
        // beside the sentence about it, rather than on every row it leaves
        // perfect: three buttons that did one thing were what the owner saw.
        if (_bridgeFault case (final carrier, final fault))
          if (hookBridgeSentence(words, fault) case final sentence?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(sentence),
                  FilledButton.tonal(
                    key: const Key('hook-bridge-repair'),
                    // Any hook that stands will do: a press republishes the
                    // bridge and writes every standing configuration again.
                    onPressed: acted(
                      Act(
                        OwnerAction.settingsPress,
                        what: ActOf.hookInstall,
                        to: carrier.vendor,
                      ),
                      _install(carrier),
                    ),
                    child: _installing(carrier, words.settingsRepair),
                  ),
                ],
              ),
            ),
        for (final vendor in _vendors) ...[
          _line(
            SizedBox(width: 120, child: Text(vendorLabel(words, vendor))),
            _row(words, (vendor: vendor, folder: null)),
          ),
          for (final folder in _controller.hookFolders)
            if (folder.vendor == vendor)
              _line(
                _folderName(context, folder.folder!),
                _row(words, folder.place),
                key: ValueKey(('hook-folder', vendor, folder.folder)),
              ),
        ],
      ],
    );
  }

  // A `Wrap`, like the row of buttons above it: three buttons behind a
  // fixed-width name ran off the edge of a narrow window, and had since they
  // were written.
  Widget _line(Widget name, List<Widget> row, {Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: 8),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [name, ...row],
    ),
  );

  /// A folder of settings of its own under its agent (task 590), set in from
  /// the agent's name; a long path loses its left, for the last folder is
  /// what tells one from another.
  Widget _folderName(BuildContext context, String path) {
    final short = formatHomePath(
      path,
      home: Platform.environment['HOME'] ?? '',
    );
    final last = short.lastIndexOf('/') + 1;
    return Tooltip(
      message: path,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 16),
        child: SizedBox(
          width: 200,
          child: PathCutText(
            short,
            loud: TextRange(start: last, end: short.length),
            quietStyle: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  /// The vendors this section has a row for: the ones the helper named.
  ///
  /// An agent Saqlume watches without installing anything into it says nothing
  /// here, and gets no row. An empty answer is not that case — it is a helper
  /// that could not look — so the fallback is what this build installs, which
  /// is also what an older helper without the route gets.
  List<AgentVendor> get _vendors {
    final named = [for (final hook in _controller.hooks) hook.vendor];
    return named.isEmpty ? hookInstallingVendors : named;
  }

  List<Widget> _row(AppLocalizations words, HookPlace place) {
    final state = _stateOf(place);
    // The hooks are another folder's file: what stands is said, and nothing is
    // offered, for no press writes there.
    if (_hookOf(place)?.linkedTo case final linkedTo?) {
      return [
        if (switch (state) {
              HookInstallationState.absent => words.settingsHookAbsent,
              HookInstallationState.ready => words.settingsHookReady,
              HookInstallationState.needsRepair => _needsRepairLine(
                words,
                place,
              ),
              _ => null,
            }
            case final line?)
          Text(line),
        Text(
          words.settingsHookLinked(
            formatHomePath(linkedTo, home: Platform.environment['HOME'] ?? ''),
          ),
        ),
      ];
    }
    // The first launch writes the hooks of an agent the Mac has not got, and
    // «Installed» read as if the agent were there; the press for Claude's MCP
    // server would only fail on it. Its hooks work once the agent comes.
    if (_missing.contains(place.vendor)) {
      return [
        Text(
          keysAreLinux
              ? words.settingsHookAgentMissingLinux
              : words.settingsHookAgentMissing,
        ),
        if (state == HookInstallationState.ready ||
            state == HookInstallationState.needsRepair)
          _removeButton(words, place),
      ];
    }
    return switch (state) {
      // An older helper does not know the route, and a word from a later one
      // means nothing here. Either way the panel offers what it always
      // offered: both presses, and let the owner choose.
      null || HookInstallationState.unknown => [
        FilledButton.tonal(
          onPressed: acted(
            Act(
              OwnerAction.settingsPress,
              what: ActOf.hookInstall,
              to: place.vendor,
            ),
            _install(place),
          ),
          child: _installing(place, words.settingsInstall),
        ),
        OutlinedButton(
          onPressed: acted(
            Act(
              OwnerAction.settingsPress,
              what: ActOf.hookInstall,
              to: place.vendor,
            ),
            _install(place),
          ),
          child: _installing(place, words.settingsRepair),
        ),
        _removeButton(words, place),
      ],
      HookInstallationState.absent => [
        Text(words.settingsHookAbsent),
        FilledButton.tonal(
          onPressed: acted(
            Act(
              OwnerAction.settingsPress,
              what: ActOf.hookInstall,
              to: place.vendor,
            ),
            _install(place),
          ),
          child: _installing(place, words.settingsInstall),
        ),
      ],
      HookInstallationState.ready => [
        Text(words.settingsHookReady),
        ..._server(words, place),
        // The server alone is missing: the same press puts it in.
        if (_hookOf(place)?.mcp == McpServerState.missing)
          FilledButton.tonal(
            onPressed: acted(
              Act(
                OwnerAction.settingsPress,
                what: ActOf.hookInstall,
                to: place.vendor,
              ),
              _install(place),
            ),
            child: _installing(place, words.settingsInstall),
          ),
        _removeButton(words, place),
      ],
      HookInstallationState.needsRepair => [
        Text(_needsRepairLine(words, place)),
        ..._server(words, place),
        if (_pressCanHelp(place))
          FilledButton.tonal(
            onPressed: acted(
              Act(
                OwnerAction.settingsPress,
                what: ActOf.hookInstall,
                to: place.vendor,
              ),
              _install(place),
            ),
            child: _installing(place, words.settingsRepair),
          ),
        _removeButton(words, place),
      ],
      // Installing and removing would both fail on this file, so nothing is
      // offered: a button that always refuses is worse than saying so.
      HookInstallationState.unreadable => [
        Text(words.settingsHookUnreadable(_pathOf(place))),
      ],
    };
  }

  /// Whether a press on this row would lift anything that is this row's own.
  ///
  /// Trust is one fault it would not: Codex records a review of its own, on
  /// its own screen, where the owner sees the command before it runs inside
  /// his loop — and writing the same file again leaves it exactly as unshown as
  /// it was. The bridge is the other: it is every row's, and its press stands
  /// once above them. A word this build has no sentence for keeps the press, as
  /// it always did: the button beside it is the point.
  bool _pressCanHelp(HookPlace place) {
    final reasons = _hookOf(place)?.reasons ?? const <HookRepairReason>[];
    return reasons.isEmpty ||
        reasons.any(
          (reason) =>
              reason != HookRepairReason.hooksNotTrusted &&
              !_isBridgeFault(reason),
        );
  }

  static bool _isBridgeFault(HookRepairReason reason) =>
      reason == HookRepairReason.bridgeMissing ||
      reason == HookRepairReason.bridgeStale;

  /// What stands of Saqlume's MCP server beside a hook that stands. Nothing
  /// for an agent that gets none, or a helper that does not say: a row about
  /// a server the press would not install is a promise the press breaks.
  List<Widget> _server(AppLocalizations words, HookPlace place) => [
    if (switch (_hookOf(place)?.mcp) {
          McpServerState.installed => words.settingsMcpInstalled,
          McpServerState.missing => words.settingsMcpMissing,
          McpServerState.conflict => words.settingsMcpConflict,
          McpServerState.unsupported || McpServerState.unknown || null => null,
        }
        case final line?)
      Text(line),
  ];

  Widget _removeButton(AppLocalizations words, HookPlace place) => TextButton(
    onPressed: acted(
      Act(OwnerAction.settingsPress, what: ActOf.hookRemove, to: place.vendor),
      _underWay(place)
          ? null
          : () => _controller.removeHook(place.vendor, folder: place.folder),
    ),
    child: _pressed(
      words.settingsRemove,
      going: _controller.isRemovingHook(place.vendor, folder: place.folder),
    ),
  );

  /// A press waits on the helper, and for Claude on Claude Code as well: the
  /// row says which press is under way, and takes no other until it is done.
  bool _underWay(HookPlace place) =>
      _controller.isInstallingHook(place.vendor, folder: place.folder) ||
      _controller.isRemovingHook(place.vendor, folder: place.folder);

  VoidCallback? _install(HookPlace place) => _underWay(place)
      ? null
      : () => _controller.installHook(place.vendor, folder: place.folder);

  Widget _installing(HookPlace place, String label) => _pressed(
    label,
    going: _controller.isInstallingHook(place.vendor, folder: place.folder),
  );

  HookState? _hookOf(HookPlace place) {
    for (final hook in [..._controller.hooks, ..._controller.hookFolders]) {
      if (hook.place == place) return hook;
    }
    return null;
  }

  HookInstallationState? _stateOf(HookPlace place) =>
      _controller.knowsHooks ? _hookOf(place)?.state : null;

  String _pathOf(HookPlace place) => _hookOf(place)?.configPath ?? '';

  /// What is wrong with this row alone. When the only fault is the shared
  /// bridge, the row says what it is — installed — and the sentence above says
  /// what is wrong with it; the button is the same either way.
  String _needsRepairLine(AppLocalizations words, HookPlace place) {
    final reasons = _reasons(words, place);
    return reasons.isEmpty
        ? words.settingsHookReady
        : words.settingsHookNeedsRepair(reasons);
  }

  /// In the order the helper sent them, which is the order the vocabulary
  /// declares. What belongs to the bridge is left out — it is said once above
  /// the rows — and so is a word this build has no sentence for: the button
  /// beside it is already the point.
  String _reasons(AppLocalizations words, HookPlace place) => [
    for (final reason in _hookOf(place)?.reasons ?? const <HookRepairReason>[])
      ?hookRepairReasonLabel(words, reason),
  ].join(', ');

  /// The bridge every hook runs, when it is what needs a hand, and the first
  /// hook that named it. One file for every vendor, so the first row that
  /// names it names it for all of them — and a press on that hook's behalf
  /// republishes it for all of them. Only a hook that stands is ever told its
  /// bridge is at fault, so the press cannot install one that is absent.
  (HookPlace, HookRepairReason)? get _bridgeFault {
    if (!_controller.knowsHooks) return null;
    for (final hook in [..._controller.hooks, ..._controller.hookFolders]) {
      if (hook.linkedTo != null) continue;
      for (final reason in hook.reasons) {
        if (_isBridgeFault(reason)) return (hook.place, reason);
      }
    }
    return null;
  }
}

/// snapshot — it changes only when the owner changes it — so it is asked for
/// rather than streamed, and the asking belongs to the card that shows it.
class _AlertsCard extends StatefulWidget {
  const _AlertsCard({required this.controller});

  final AppController controller;

  @override
  State<_AlertsCard> createState() => _AlertsCardState();
}

class _AlertsCardState extends State<_AlertsCard> {
  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.refreshRules());
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    return _Section(
      title: words.settingsAlertsTitle,
      description: words.settingsAlertsDescription,
      children: [
        if (!_controller.knowsRules)
          Text(words.settingsRulesUnavailable)
        else
          // Those of the lid, the network and low power mode only where the
          // helper watches them (task 421).
          for (final rule in _controller.rules)
            if (ruleShown(rule.id))
              _RuleRow(rule: rule, controller: _controller),
      ],
    );
  }
}

/// The sections the owner makes inside a folder of his sessions, for the
/// panel's agents block: made, renamed and taken away here, filled from the
/// panel. By his word of 2026-10-12: «внутри одной папки уже можно создать
/// свой пользовательский раздел». See
/// `docs/records/2026-10-12-sections-in-the-agents-block-design.md`.
///
/// Its own widget for the reason the Telegram card is: a name being typed and
/// a folder chosen are this card's state, not the page's.
class _AgentSectionsCard extends StatefulWidget {
  const _AgentSectionsCard({required this.controller});

  final AppController controller;

  @override
  State<_AgentSectionsCard> createState() => _AgentSectionsCardState();
}

class _AgentSectionsCardState extends State<_AgentSectionsCard> {
  final _name = TextEditingController();
  final _nameFocus = FocusNode();

  /// The folder he chose, and nothing until he chooses: then the first.
  String? _folder;

  /// The press of the panel's «New tag…» this card has already taken in
  /// (`AppController.sectionAsks`), so that it chooses the folder once per
  /// press rather than on every build.
  var _seen = 0;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    // The button reads the name: off while it is empty or taken.
    _name.addListener(_typed);
  }

  void _typed() => setState(() {});

  @override
  void dispose() {
    _name.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  /// The folders a section can be made in: those of his own sessions now and
  /// those his sections already stand in, by path.
  List<String> _folders(
    List<AgentSectionChoice> sections,
    ({String folder, String session})? ask,
  ) => <String>{
    for (final session in _controller.snapshot?.agents ?? <AgentSession>[])
      if (session.startedBy == AgentSessionOrigin.owner) ?session.cwd,
    for (final section in sections) section.folder,
    ?ask?.folder,
  }.toList()..sort();

  /// Whether [folder] already has a section called [name], other than the one
  /// being renamed: two of one name in one menu could not be told apart.
  bool _taken(
    List<AgentSectionChoice> sections,
    String folder,
    String name, {
    String? except,
  }) => sections.any(
    (section) =>
        section.id != except &&
        section.folder == folder &&
        section.name.trim() == name,
  );

  Future<void> _create(
    List<AgentSectionChoice> sections,
    String folder,
    ({String folder, String session})? ask,
  ) async {
    final name = _name.text.trim();
    // Made here rather than by the helper, so that a second press of the same
    // request makes the same section: `s` and the moment in microseconds,
    // stepped past any section that already has it.
    var stamp = DateTime.now().microsecondsSinceEpoch;
    String named(int stamp) => 's${stamp.toRadixString(16)}';
    while (sections.any((section) => section.id == named(stamp))) {
      stamp += 1;
    }
    final id = named(stamp);
    final taking = ask != null && ask.folder == folder ? ask.session : null;
    // The section stands in the list from the press, so the name is taken,
    // and an empty field makes no second one.
    _name.clear();
    final made = await _controller.setAgentSection(
      id,
      folder: folder,
      name: name,
      taking: taking,
    );
    if (!made) {
      // Refused: the name comes back for another try, unless he has begun
      // another.
      if (mounted && _name.text.isEmpty) _name.text = name;
      return;
    }
    if (taking != null) _controller.sectionAskTaken();
  }

  Future<void> _rename(
    AgentSectionChoice section,
    List<AgentSectionChoice> sections,
  ) async {
    final named = await showAppDialog<String>(
      dialog: ActOf.sectionRename,
      context: context,
      builder: (context) => _RenameSection(
        section: section,
        taken: (name) =>
            _taken(sections, section.folder, name, except: section.id),
      ),
    );
    if (named == null || !mounted) return;
    await _controller.setAgentSection(
      section.id,
      folder: section.folder,
      name: named,
    );
  }

  /// The section goes, and with it the word that he hid it in the panel.
  ///
  /// The helper forgets a section's fold and its place in his order with the
  /// section. That it was hidden is kept under a third name, which is the
  /// panel's alone ([hiddenPlaceFold]), and a name nobody forgets stays in the
  /// settings for good — so it is taken out here, once the section is gone.
  Future<void> _delete(AgentSectionChoice section) async {
    final hidden = hiddenPlaceFold(ownerSectionFold(section.id));
    final wasHidden = _controller.settings.compactFolded.contains(hidden);
    if (!await _controller.deleteAgentSection(section.id)) return;
    if (wasHidden) await _controller.setPanelFold(hidden, folded: false);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final sections = _controller.settings.agentSections;
    final ask = _controller.sectionAsk;
    if (ask != null && _controller.sectionAsks != _seen) {
      // Opened from the panel's «New tag…»: its folder, and the name next.
      _seen = _controller.sectionAsks;
      _folder = ask.folder;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _nameFocus.requestFocus();
      });
    }
    final folders = _folders(sections, ask);
    final folder = folders.contains(_folder)
        ? _folder
        : folders.isEmpty
        ? null
        : folders.first;
    final name = _name.text.trim();
    final canCreate =
        folder != null && name.isNotEmpty && !_taken(sections, folder, name);
    final asked = ask != null && ask.folder == folder
        ? (_controller.snapshot?.agents ?? <AgentSession>[])
              .where((session) => session.id == ask.session)
              .firstOrNull
        : null;
    final byFolder = <String, List<AgentSectionChoice>>{};
    for (final section in sections) {
      byFolder.putIfAbsent(section.folder, () => []).add(section);
    }
    void create() {
      act(
        const Act(
          OwnerAction.sectionChange,
          place: ActOf.settings,
          what: ActOf.add,
        ),
      );
      unawaited(_create(sections, folder!, ask));
    }

    return _Section(
      place: (DashboardAnchor.agentSections, _controller),
      title: words.settingsAgentSectionsTitle,
      description: words.settingsAgentSectionsDescription,
      children: [
        if (sections.isEmpty)
          Text(words.settingsAgentSectionsNone, style: quiet),
        for (final shown in byFolder.keys.toList()..sort()) ...[
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 2),
            child: Text(shown, style: quiet),
          ),
          for (final section in byFolder[shown]!)
            Row(
              children: [
                Expanded(
                  child: Text(
                    section.name,
                    style: theme.textTheme.bodyMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  key: Key('agent-section-rename-${section.id}'),
                  tooltip: words.settingsAgentSectionRename,
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  onPressed: acted(
                    const Act(
                      OwnerAction.sectionChange,
                      place: ActOf.settings,
                      what: ActOf.rename,
                    ),
                    () => unawaited(_rename(section, sections)),
                  ),
                  icon: const AgentMark(AgentSign.pencil, size: 16),
                ),
                IconButton(
                  key: Key('agent-section-delete-${section.id}'),
                  tooltip: words.settingsAgentSectionDelete,
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  onPressed: acted(
                    const Act(
                      OwnerAction.sectionChange,
                      place: ActOf.settings,
                      what: ActOf.delete,
                    ),
                    () => unawaited(_delete(section)),
                  ),
                  icon: const AgentMark(AgentSign.bin, size: 16),
                ),
              ],
            ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            SizedBox(
              width: 240,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: words.settingsAgentSectionFolder,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  border: const OutlineInputBorder(),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const Key('agent-section-folder'),
                    value: folder,
                    isExpanded: true,
                    isDense: true,
                    itemHeight: null,
                    iconSize: 16,
                    style: theme.textTheme.bodySmall,
                    items: [
                      for (final choice in folders)
                        DesktopMenuItem(
                          value: choice,
                          child: Text(choice, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (choice) {
                      setState(() => _folder = choice);
                      // A section of another folder cannot take the session.
                      if (ask != null && choice != ask.folder) {
                        _controller.sectionAskTaken();
                      }
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: const Key('agent-section-name'),
                controller: _name,
                focusNode: _nameFocus,
                inputFormatters: [LengthLimitingTextInputFormatter(64)],
                decoration: InputDecoration(
                  labelText: words.settingsAgentSectionName,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: canCreate ? (_) => create() : null,
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              key: const Key('agent-section-create'),
              onPressed: canCreate ? create : null,
              child: Text(words.settingsAgentSectionCreate),
            ),
          ],
        ),
        if (asked != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              words.settingsAgentSectionForSession(
                asked.name ?? asked.cwdBasename,
              ),
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

/// The dialog that renames a section: its name in a field, kept by «Save»
/// unless it is empty or another section of the folder has it.
class _RenameSection extends StatefulWidget {
  const _RenameSection({required this.section, required this.taken});

  final AgentSectionChoice section;
  final bool Function(String name) taken;

  @override
  State<_RenameSection> createState() => _RenameSectionState();
}

class _RenameSectionState extends State<_RenameSection> {
  late final _name = TextEditingController(text: widget.section.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final name = _name.text.trim();
    final keeps = name.isNotEmpty && !widget.taken(name);
    void save() => Navigator.of(context).pop(name);
    return AppDialog(
      title: words.settingsAgentSectionRename,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(words.settingsAgentSectionCancel),
        ),
        FilledButton(
          onPressed: keeps ? save : null,
          child: Text(words.settingsAgentSectionSave),
        ),
      ],
      children: [
        TextField(
          key: const Key('agent-section-rename-field'),
          controller: _name,
          autofocus: true,
          inputFormatters: [LengthLimitingTextInputFormatter(64)],
          decoration: InputDecoration(
            labelText: words.settingsAgentSectionName,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: keeps ? (_) => save() : null,
        ),
      ],
    );
  }
}
