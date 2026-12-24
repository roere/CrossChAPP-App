import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;

/// The app can receive languages before Flutter adds their framework catalog.
/// Keep framework controls usable with English while app text uses AppBase.
class _FrameworkDelegate extends LocalizationsDelegate<dynamic> {
  const _FrameworkDelegate(this.source);
  final LocalizationsDelegate<dynamic> source;
  @override
  Type get type => source.type;
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<dynamic> load(Locale locale) =>
      source.load(source.isSupported(locale) ? locale : const Locale('en'));
  @override
  bool shouldReload(_FrameworkDelegate old) => false;
}

final catalogFrameworkDelegates = GlobalMaterialLocalizations.delegates
    .map(_FrameworkDelegate.new)
    .toList();
