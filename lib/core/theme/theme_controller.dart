// Copyright (c) 2026 brokengoose <brokengoose@users.noreply.github.com>
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/app_settings.dart';
import '../../services/system_color_service.dart';
import 'app_theme.dart';

/// Resolves the active theme (Dark, Light, or WCAG AAA High Contrast)
/// and reacts live to OS appearance, high-contrast, and system accent /
/// dynamic color changes.
class ThemeController extends ChangeNotifier with WidgetsBindingObserver {
  ThemeController({
    ThemePreference initialPreference = ThemePreference.system,
    SystemColorService? systemColorService,
    SystemColorPalette? initialSystemPalette,
  }) : _preference = initialPreference,
       _systemColorService = systemColorService ?? SystemColorService(),
       _ownsSystemColorService = systemColorService == null,
       _systemPalette = initialSystemPalette {
    WidgetsBinding.instance.addObserver(this);
    _syncFromPlatform();
    _systemColorService.addListener(_onSystemColorsChanged);
    if (initialSystemPalette == null) {
      unawaited(refreshSystemColors());
    }
  }

  ThemePreference _preference;
  final SystemColorService _systemColorService;
  final bool _ownsSystemColorService;
  Brightness _platformBrightness = Brightness.light;
  bool _platformHighContrast = false;
  SystemColorPalette? _systemPalette;
  bool _disposed = false;

  ThemePreference get preference => _preference;
  Brightness get platformBrightness => _platformBrightness;
  bool get platformHighContrast => _platformHighContrast;
  SystemColorPalette? get systemPalette => _systemPalette;

  /// Effective resolved theme choice based on user override or live OS mode.
  ResolvedTheme get effectiveTheme {
    switch (_preference) {
      case ThemePreference.dark:
        return ResolvedTheme.dark;
      case ThemePreference.light:
        return ResolvedTheme.light;
      case ThemePreference.highContrast:
        return ResolvedTheme.highContrast;
      case ThemePreference.system:
        if (_platformHighContrast) {
          return ResolvedTheme.highContrast;
        }
        return _platformBrightness == Brightness.dark
            ? ResolvedTheme.dark
            : ResolvedTheme.light;
    }
  }

  ThemeData get themeData {
    switch (effectiveTheme) {
      case ResolvedTheme.dark:
        return AppTheme.dark(systemPalette: _systemPalette);
      case ResolvedTheme.light:
        return AppTheme.light(systemPalette: _systemPalette);
      case ResolvedTheme.highContrast:
        // Keep WCAG AAA High Contrast on its audited fixed palette.
        return AppTheme.highContrast();
    }
  }

  void setPreference(ThemePreference preference) {
    if (_preference == preference) return;
    _preference = preference;
    notifyListeners();
  }

  Future<void> refreshSystemColors() async {
    final nextPalette = await _systemColorService.getSystemColors();
    if (_disposed) return;
    _onSystemColorsChanged(nextPalette);
  }

  void _onSystemColorsChanged(SystemColorPalette? nextPalette) {
    if (_disposed || nextPalette == _systemPalette) return;
    _systemPalette = nextPalette;
    if (effectiveTheme != ResolvedTheme.highContrast) {
      notifyListeners();
    }
  }

  void _syncFromPlatform() {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    _platformBrightness = dispatcher.platformBrightness;
    _platformHighContrast = dispatcher.accessibilityFeatures.highContrast;
  }

  @override
  void didChangePlatformBrightness() {
    final nextBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (nextBrightness != _platformBrightness) {
      _platformBrightness = nextBrightness;
      if (_preference == ThemePreference.system) {
        notifyListeners();
      }
    }
    unawaited(refreshSystemColors());
  }

  @override
  void didChangeAccessibilityFeatures() {
    final nextHighContrast = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .highContrast;
    if (nextHighContrast != _platformHighContrast) {
      _platformHighContrast = nextHighContrast;
      if (_preference == ThemePreference.system) {
        notifyListeners();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refreshSystemColors());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _systemColorService.removeListener(_onSystemColorsChanged);
    if (_ownsSystemColorService) {
      _systemColorService.dispose();
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

enum ResolvedTheme { light, dark, highContrast }
