import '../../l10n/app_localizations.dart';
import '../platform/platform_keys.dart';

/// What is wrong with a line of the owner's settings file (task 558).
enum SettingsProblemKind {
  /// No `key = value`; what the setting it begins with had, if any, stays.
  malformed,

  /// A value the setting may not have: what it had stays.
  notAllowed,

  /// No setting of this version of Saqlume.
  unknown,

  /// The key stands again below, and that line counts.
  repeated,

  /// A setting the owner alone changes, in the Settings: the line does
  /// nothing.
  ownerOnly,

  /// It does not agree with [SettingsProblems.other], the setting that bounds
  /// it: both keep what they had (task 562).
  against,

  /// Its shortcut is [SettingsProblems.other]'s already, named above or
  /// changed by the owner: this one keeps what it had (task 564).
  taken,

  /// The setting waits for something it needs, `needs`.
  needs,

  /// The file as a whole does not read.
  file;

  static SettingsProblemKind? fromWire(Object? value) => switch (value) {
    'malformed' => malformed,
    'not_allowed' => notAllowed,
    'unknown' => unknown,
    'repeated' => repeated,
    'owner_only' => ownerOnly,
    'against' => against,
    'taken' => taken,
    'needs' => needs,
    'file' => file,
    _ => null,
  };
}

/// The wrong lines of the settings file as the helper's snapshot tells them:
/// the first one and how many there are.
final class SettingsProblems {
  const SettingsProblems({
    required this.id,
    required this.kind,
    this.count = 1,
    this.line,
    this.key,
    this.found,
    this.kept,
    this.allowed,
    this.other,
    this.otherFound,
    this.otherKept,
    this.side,
    this.announced = false,
  });

  /// The same for the same mistakes, after a restart of the helper too.
  final String id;
  final SettingsProblemKind kind;
  final int count;
  final int? line;
  final String? key;

  /// The value as it stands in the file.
  final String? found;

  /// The value that stays in force.
  final String? kept;

  /// What the setting may be, `{'kind': 'integer', 'from': 1, 'to': 14}`.
  final Map<Object?, Object?>? allowed;

  /// The setting it does not agree with, what the file says of that one and
  /// what stays in force, and how the first has to stand to it: `below`,
  /// `above`, `at_most` or `at_least`.
  final String? other;
  final String? otherFound;
  final String? otherKept;
  final String? side;

  /// Whether a window has shown the banner.
  final bool announced;

  /// Null for none, and for a kind this build does not know.
  static SettingsProblems? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final kind = SettingsProblemKind.fromWire(json['kind']);
    if (id is! String || kind == null) return null;
    T? read<T>(String key) => switch (json[key]) {
      final T value => value,
      _ => null,
    };
    return SettingsProblems(
      id: id,
      kind: kind,
      count: read<int>('count') ?? 1,
      line: read<int>('line'),
      key: read<String>('key'),
      found: read<String>('found'),
      kept: read<String>('kept'),
      allowed: read<Map<Object?, Object?>>('allowed'),
      other: read<String>('other'),
      otherFound: read<String>('other_found'),
      otherKept: read<String>('other_kept'),
      side: read<String>('side'),
      announced: json['announced'] == true,
    );
  }

  String title(AppLocalizations words) => switch (kind) {
    SettingsProblemKind.unknown => words.settingsProblemUnknownTitle,
    SettingsProblemKind.file => words.settingsProblemFileTitle,
    SettingsProblemKind.ownerOnly => words.settingsProblemOwnerOnlyTitle,
    // The bot's token is all a setting waits for so far.
    SettingsProblemKind.needs => words.settingsProblemTelegramTitle,
    _ => words.settingsProblemTitle,
  };

  String body(AppLocalizations words) {
    final line = this.line ?? 0;
    final key = this.key ?? '';
    final said = switch (kind) {
      SettingsProblemKind.malformed => switch (kept) {
        final kept? => words.settingsProblemMalformedKept(line, key, kept),
        null => words.settingsProblemMalformed(line),
      },
      SettingsProblemKind.notAllowed => words.settingsProblemNotAllowed(
        line,
        key,
        _allowed(words),
        switch (found?.trim()) {
          null || '' => words.settingsProblemEmpty,
          final found => found,
        },
        kept ?? '',
      ),
      SettingsProblemKind.unknown => words.settingsProblemUnknown(line, key),
      SettingsProblemKind.repeated => words.settingsProblemRepeated(line, key),
      SettingsProblemKind.ownerOnly => words.settingsProblemOwnerOnly(
        line,
        key,
      ),
      SettingsProblemKind.against => words.settingsProblemAgainst(
        line,
        key,
        found ?? '',
        side ?? '',
        other ?? '',
        otherFound ?? '',
        kept ?? '',
        otherKept ?? '',
      ),
      SettingsProblemKind.taken => switch (_bare(kept)) {
        '' => words.settingsProblemTakenNone(
          line,
          key,
          _bare(found),
          other ?? '',
        ),
        final kept => words.settingsProblemTaken(
          line,
          key,
          _bare(found),
          other ?? '',
          kept,
        ),
      },
      SettingsProblemKind.needs => words.settingsProblemTelegram(line, key),
      SettingsProblemKind.file => words.settingsProblemFile,
    };
    return count > 1 ? '$said ${words.settingsProblemMore(count - 1)}' : said;
  }

  /// A shortcut as the file writes it, without its quotes.
  static String _bare(String? literal) => (literal ?? '').replaceAll('"', '');

  String _allowed(AppLocalizations words) => switch (allowed) {
    {'kind': 'integer', 'from': final num from, 'to': final num to} =>
      words.settingsAllowedInteger('$from', '$to'),
    {'kind': 'number', 'from': final num from, 'to': final num to} =>
      words.settingsAllowedNumber('$from', '$to'),
    {'kind': 'flag'} => words.settingsAllowedFlag,
    {'kind': 'shortcut'} => words.settingsAllowedShortcut(
      keysAreLinux ? 'ctrl+shift' : 'cmd',
      keysAreLinux ? 'ctrl+shift+f8' : 'shift+cmd+n',
    ),
    {'kind': 'choice', 'options': final List<Object?> options} =>
      words.settingsAllowedChoice(options.join(', ')),
    {'kind': 'text', 'longest': final int longest} => words.settingsAllowedText(
      longest,
    ),
    {
      'kind': 'steps',
      'from': final num from,
      'to': final num to,
      'step': final int step,
    } =>
      words.settingsAllowedSteps('${from.round()}', '${to.round()}', step),
    {
      'kind': 'parts',
      'options':
          [final String first, final String second, ...] &&
          final List<Object?> options,
    } =>
      words.settingsAllowedParts(first, second, options.join(', ')),
    {'kind': 'logins'} => words.settingsAllowedLogins,
    {'kind': 'colours'} => words.settingsAllowedColours,
    {
      'kind': 'chart_rows',
      'options':
          [final String left, final String right, ...] &&
          final List<Object?> options,
      'to': final num rows,
    } =>
      words.settingsAllowedChartRows(
        rows.round(),
        left,
        right,
        options.join(', '),
      ),
    _ => words.settingsAllowedOther,
  };
}
