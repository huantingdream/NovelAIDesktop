import 'package:material_ui/material_ui.dart';

import 'app_destinations.dart';

class AppController extends ChangeNotifier {
  AppDestination _destination = AppDestination.workspace;
  ThemeMode _themeMode = ThemeMode.system;
  bool _sidebarExpanded = true;

  AppDestination get destination => _destination;
  ThemeMode get themeMode => _themeMode;
  bool get sidebarExpanded => _sidebarExpanded;

  void selectDestination(AppDestination destination) {
    if (_destination == destination) {
      return;
    }
    _destination = destination;
    notifyListeners();
  }

  void setThemeMode(ThemeMode mode) {
    if (_themeMode == mode) {
      return;
    }
    _themeMode = mode;
    notifyListeners();
  }

  void cycleThemeMode() {
    final nextMode = switch (_themeMode) {
      ThemeMode.system => ThemeMode.light,
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
    };
    setThemeMode(nextMode);
  }

  void toggleSidebar() {
    _sidebarExpanded = !_sidebarExpanded;
    notifyListeners();
  }

  void setSidebarExpanded(bool expanded) {
    if (_sidebarExpanded == expanded) {
      return;
    }
    _sidebarExpanded = expanded;
    notifyListeners();
  }
}
