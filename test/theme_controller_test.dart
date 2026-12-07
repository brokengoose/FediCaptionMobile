// Copyright (c) 2026 brokengoose <brokengoose@users.noreply.github.com>
// SPDX-License-Identifier: MIT

import 'package:fedicaption_mobile/core/theme/app_theme.dart';
import 'package:fedicaption_mobile/core/theme/theme_controller.dart';
import 'package:fedicaption_mobile/models/app_settings.dart';
import 'package:fedicaption_mobile/services/system_color_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeSystemColorService extends SystemColorService {
  _FakeSystemColorService({this.initialPalette});

  SystemColorPalette? initialPalette;
  final List<SystemColorsChangedCallback> _fakeListeners = [];

  @override
  Future<SystemColorPalette?> getSystemColors() async => initialPalette;

  @override
  void addListener(SystemColorsChangedCallback listener) {
    _fakeListeners.add(listener);
  }

  @override
  void removeListener(SystemColorsChangedCallback listener) {
    _fakeListeners.remove(listener);
  }

  void emit(SystemColorPalette? palette) {
    initialPalette = palette;
    for (final listener in List<SystemColorsChangedCallback>.from(
      _fakeListeners,
    )) {
      listener(palette);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppTheme system color integration', () {
    test('uses default palette when no system colors are provided', () {
      final light = AppTheme.light();
      final dark = AppTheme.dark();

      expect(light.colorScheme.primary, const Color(0xFF3E4EB8));
      expect(dark.colorScheme.primary, const Color(0xFF93A8FF));
    });

    test('adapts light and dark primary colors to OS accent color', () {
      const purplePalette = SystemColorPalette(
        accentColor: Color(0xFF8E24AA),
        lightAccentColor: Color(0xFF7B1FA2),
        darkAccentColor: Color(0xFFCE93D8),
      );

      final defaultLight = AppTheme.light();
      final themedLight = AppTheme.light(systemPalette: purplePalette);
      final defaultDark = AppTheme.dark();
      final themedDark = AppTheme.dark(systemPalette: purplePalette);

      expect(
        themedLight.colorScheme.primary,
        isNot(defaultLight.colorScheme.primary),
      );
      expect(
        themedDark.colorScheme.primary,
        isNot(defaultDark.colorScheme.primary),
      );
      expect(
        AppTheme.contrastRatio(
          themedLight.colorScheme.primary,
          themedLight.colorScheme.surface,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        AppTheme.contrastRatio(
          themedDark.colorScheme.primary,
          themedDark.colorScheme.surface,
        ),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('enforces WCAG AA contrast even for extreme OS accent colors', () {
      const extremeColors = [
        Color(0xFFFFFF00), // bright yellow
        Color(0xFFFFFFFF), // pure white
        Color(0xFF000000), // pure black
        Color(0xFF00FF00), // neon green
      ];

      for (final seed in extremeColors) {
        final palette = SystemColorPalette(accentColor: seed);
        for (final theme in [
          AppTheme.light(systemPalette: palette),
          AppTheme.dark(systemPalette: palette),
        ]) {
          final cs = theme.colorScheme;
          expect(
            AppTheme.contrastRatio(cs.primary, cs.surface),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            AppTheme.contrastRatio(cs.onPrimary, cs.primary),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            AppTheme.contrastRatio(cs.onPrimaryContainer, cs.primaryContainer),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    });

    test('uses Android Material You dynamic scheme when provided', () {
      const lightScheme = SystemSchemeColors(
        primary: Color(0xFF1B6D2F),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFA3F6A8),
        onPrimaryContainer: Color(0xFF002107),
        secondary: Color(0xFF526350),
        onSecondary: Color(0xFFFFFFFF),
        surface: Color(0xFFFCFDF7),
        onSurface: Color(0xFF1A1C19),
        surfaceContainerHighest: Color(0xFFE2E3DC),
        outline: Color(0xFF72796F),
        cardBorder: Color(0xFFC2C9BD),
        subtleText: Color(0xFF424940),
      );
      const palette = SystemColorPalette(
        accentColor: Color(0xFF2E7D32),
        lightScheme: lightScheme,
      );

      final theme = AppTheme.light(systemPalette: palette);
      expect(theme.colorScheme.primary, const Color(0xFF1B6D2F));
      expect(theme.colorScheme.surface, const Color(0xFFFCFDF7));
      expect(theme.colorScheme.primaryContainer, const Color(0xFFA3F6A8));
    });

    test('keeps WCAG AAA High Contrast fixed regardless of system palette', () {
      final service = _FakeSystemColorService(
        initialPalette: const SystemColorPalette(
          accentColor: Color(0xFFE91E63),
        ),
      );
      final controller = ThemeController(
        initialPreference: ThemePreference.highContrast,
        systemColorService: service,
        initialSystemPalette: const SystemColorPalette(
          accentColor: Color(0xFFE91E63),
        ),
      );
      addTearDown(controller.dispose);

      final hcTheme = controller.themeData;
      expect(hcTheme.colorScheme.surface, const Color(0xFF000000));
      expect(hcTheme.colorScheme.onSurface, const Color(0xFFFFFFFF));
      expect(hcTheme.colorScheme.primary, const Color(0xFFFFFF00));
    });
  });

  group('ThemeController live system color updates', () {
    test('notifies listeners when OS accent changes in light/dark mode', () {
      final service = _FakeSystemColorService();
      final controller = ThemeController(
        initialPreference: ThemePreference.dark,
        systemColorService: service,
        initialSystemPalette: const SystemColorPalette(
          accentColor: Color(0xFF007AFF),
        ),
      );
      addTearDown(controller.dispose);

      var notifications = 0;
      controller.addListener(() => notifications++);
      final initialPrimary = controller.themeData.colorScheme.primary;

      service.emit(const SystemColorPalette(accentColor: Color(0xFFFF5722)));
      expect(notifications, 1);
      expect(controller.themeData.colorScheme.primary, isNot(initialPrimary));

      // Duplicate payload does not trigger redundant rebuilds.
      service.emit(const SystemColorPalette(accentColor: Color(0xFFFF5722)));
      expect(notifications, 1);
    });

    test('does not notify in high contrast mode when OS accent changes', () {
      final service = _FakeSystemColorService();
      final controller = ThemeController(
        initialPreference: ThemePreference.highContrast,
        systemColorService: service,
        initialSystemPalette: const SystemColorPalette(
          accentColor: Color(0xFF007AFF),
        ),
      );
      addTearDown(controller.dispose);

      var notifications = 0;
      controller.addListener(() => notifications++);

      service.emit(const SystemColorPalette(accentColor: Color(0xFF4CAF50)));
      expect(notifications, 0);
      expect(controller.themeData.colorScheme.primary, const Color(0xFFFFFF00));
    });

    test('parses native platform channel payload maps cleanly', () {
      final palette = SystemColorPalette.fromMap({
        'accentColor': 0xFF007AFF,
        'lightAccentColor': 0xFF007AFF,
        'darkAccentColor': 0xFF0A84FF,
      });

      expect(palette, isNotNull);
      expect(palette!.accentFor(Brightness.light), const Color(0xFF007AFF));
      expect(palette.accentFor(Brightness.dark), const Color(0xFF0A84FF));
    });
  });
}
