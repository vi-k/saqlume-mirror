import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/core/model/uninstall_plan.dart';

/// The helper's plan for removing saqlume: the whole data folder comes from
/// a helper of task 431 on, and an older one's plan reads as before.
void main() {
  Map<String, Object?> plan([Map<String, Object?> more = const {}]) => {
    'integrations': ['codex_hook'],
    'data_directory_basename': 'saqlume',
    'service_management_owned_by_ui': true,
    ...more,
  };

  test('the whole data folder is read when the helper names it', () {
    expect(
      UninstallPlan.fromJson(plan({'data_directory': '/home/u/other/saqlume'}))
          .dataDirectory,
      '/home/u/other/saqlume',
    );
  });

  test('an older helper\'s plan, or a path that is not whole, names '
      'none', () {
    expect(UninstallPlan.fromJson(plan()).dataDirectory, isNull);
    expect(
      UninstallPlan.fromJson(plan({'data_directory': 'saqlume'})).dataDirectory,
      isNull,
    );
    expect(
      UninstallPlan.fromJson(plan({'data_directory': 7})).dataDirectory,
      isNull,
    );
  });
}
