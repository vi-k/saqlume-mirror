import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart'
    show GlobalMaterialLocalizations, LocalizationsDelegate;

import '../l10n/app_localizations.dart';

/// Every window's localizations: saqlume's own words, and the Material and
/// Cupertino ones in the owner's language.
///
/// Not [AppLocalizations.localizationsDelegates]: `gen-l10n` writes there the
/// delegates of `flutter_localizations`, whose Material and Cupertino
/// localizations are the framework's. Since Flutter 3.50 the widgets come from
/// `material_ui` and `cupertino_ui`, each with localizations of its own type,
/// and a widget of theirs finds none of the framework's: a text field's menu
/// would say «Copy» to a Russian owner.
const localizationDelegates = <LocalizationsDelegate<Object?>>[
  AppLocalizations.delegate,
  GlobalMaterialLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
];
