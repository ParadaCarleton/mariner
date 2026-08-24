/// Window-wide user preferences with JSON persistence, mirroring
/// `src/services/view-prefs.ts` (the original persisted only view mode +
/// columns; this keep-simple version persists the whole [Prefs] object).
library mariner.preferences;

import 'package:flutter/foundation.dart';

import '../core/types.dart';
import 'config.dart';

class PreferencesService extends ChangeNotifier {
  PreferencesService() {
    final json = loadJson('prefs.json');
    if (json != null) {
      prefs = Prefs.fromJson(json);
    }
  }

  Prefs prefs = Prefs();

  void save() {
    saveJson('prefs.json', prefs.toJson());
    notifyListeners();
  }

  void setPrefs(Prefs updated) {
    prefs = updated;
    save();
  }

  void update(void Function(Prefs) fn) {
    final p = prefs;
    fn(p);
    save();
  }
}
