// Copyright (c) 2026 brokengoose <brokengoose@users.noreply.github.com>
// SPDX-License-Identifier: MIT

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform-supplied dynamic palette tokens (e.g. Android 12+ Material You).
@immutable
class SystemSchemeColors {
  const SystemSchemeColors({
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.secondary,
    required this.onSecondary,
    required this.surface,
    required this.onSurface,
    required this.surfaceContainerHighest,
    required this.outline,
    required this.cardBorder,
    required this.subtleText,
  });

  final Color primary;
  final Color onPrimary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color secondary;
  final Color onSecondary;
  final Color surface;
  final Color onSurface;
  final Color surfaceContainerHighest;
  final Color outline;
  final Color cardBorder;
  final Color subtleText;

  static SystemSchemeColors? fromMap(Object? raw) {
    if (raw is! Map) return null;
    Color? read(String key) => _parseColor(raw[key]);

    final primary = read('primary');
    final onPrimary = read('onPrimary');
    final primaryContainer = read('primaryContainer');
    final onPrimaryContainer = read('onPrimaryContainer');
    final secondary = read('secondary');
    final onSecondary = read('onSecondary');
    final surface = read('surface');
    final onSurface = read('onSurface');
    final surfaceContainerHighest = read('surfaceContainerHighest');
    final outline = read('outline');
    final cardBorder = read('cardBorder');
    final subtleText = read('subtleText');

    if (primary == null ||
        onPrimary == null ||
        primaryContainer == null ||
        onPrimaryContainer == null ||
        secondary == null ||
        onSecondary == null ||
        surface == null ||
        onSurface == null ||
        surfaceContainerHighest == null ||
        outline == null ||
        cardBorder == null ||
        subtleText == null) {
      return null;
    }

    return SystemSchemeColors(
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      secondary: secondary,
      onSecondary: onSecondary,
      surface: surface,
      onSurface: onSurface,
      surfaceContainerHighest: surfaceContainerHighest,
      outline: outline,
      cardBorder: cardBorder,
      subtleText: subtleText,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SystemSchemeColors &&
        other.primary == primary &&
        other.onPrimary == onPrimary &&
        other.primaryContainer == primaryContainer &&
        other.onPrimaryContainer == onPrimaryContainer &&
        other.secondary == secondary &&
        other.onSecondary == onSecondary &&
        other.surface == surface &&
        other.onSurface == onSurface &&
        other.surfaceContainerHighest == surfaceContainerHighest &&
        other.outline == outline &&
        other.cardBorder == cardBorder &&
        other.subtleText == subtleText;
  }

  @override
  int get hashCode => Object.hash(
    primary,
    onPrimary,
    primaryContainer,
    onPrimaryContainer,
    secondary,
    onSecondary,
    surface,
    onSurface,
    surfaceContainerHighest,
    outline,
    cardBorder,
    subtleText,
  );
}

/// Snapshot of the operating system's preferred accent colors and dynamic color
/// schemes (when exposed by the host platform).
@immutable
class SystemColorPalette {
  const SystemColorPalette({
    this.accentColor,
    this.lightAccentColor,
    this.darkAccentColor,
    this.secondaryAccentColor,
    this.lightScheme,
    this.darkScheme,
  });

  final Color? accentColor;
  final Color? lightAccentColor;
  final Color? darkAccentColor;
  final Color? secondaryAccentColor;
  final SystemSchemeColors? lightScheme;
  final SystemSchemeColors? darkScheme;

  bool get isEmpty =>
      accentColor == null &&
      lightAccentColor == null &&
      darkAccentColor == null &&
      secondaryAccentColor == null &&
      lightScheme == null &&
      darkScheme == null;

  Color? accentFor(Brightness brightness) {
    switch (brightness) {
      case Brightness.light:
        return lightAccentColor ?? accentColor ?? darkAccentColor;
      case Brightness.dark:
        return darkAccentColor ?? accentColor ?? lightAccentColor;
    }
  }

  SystemSchemeColors? schemeFor(Brightness brightness) {
    switch (brightness) {
      case Brightness.light:
        return lightScheme;
      case Brightness.dark:
        return darkScheme;
    }
  }

  static SystemColorPalette? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final palette = SystemColorPalette(
      accentColor: _parseColor(raw['accentColor']),
      lightAccentColor: _parseColor(raw['lightAccentColor']),
      darkAccentColor: _parseColor(raw['darkAccentColor']),
      secondaryAccentColor: _parseColor(raw['secondaryAccentColor']),
      lightScheme: SystemSchemeColors.fromMap(raw['lightScheme']),
      darkScheme: SystemSchemeColors.fromMap(raw['darkScheme']),
    );
    return palette.isEmpty ? null : palette;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SystemColorPalette &&
        other.accentColor == accentColor &&
        other.lightAccentColor == lightAccentColor &&
        other.darkAccentColor == darkAccentColor &&
        other.secondaryAccentColor == secondaryAccentColor &&
        other.lightScheme == lightScheme &&
        other.darkScheme == darkScheme;
  }

  @override
  int get hashCode => Object.hash(
    accentColor,
    lightAccentColor,
    darkAccentColor,
    secondaryAccentColor,
    lightScheme,
    darkScheme,
  );
}

Color? _parseColor(Object? raw) {
  if (raw is int) {
    return Color(raw & 0xFFFFFFFF);
  }
  return null;
}

typedef SystemColorsChangedCallback = void Function(SystemColorPalette?);

/// Reads and listens to platform-provided accent colors and dynamic color
/// schemes via the `io.github.brokengoose.fedicaption/system_colors` channel.
class SystemColorService {
  SystemColorService({MethodChannel? channel})
    : _channel =
          channel ??
          const MethodChannel(
            'io.github.brokengoose.fedicaption/system_colors',
          );

  final MethodChannel _channel;
  final List<SystemColorsChangedCallback> _listeners = [];
  bool _handlerAttached = false;

  Future<SystemColorPalette?> getSystemColors() async {
    try {
      final result = await _channel.invokeMethod<Object?>('getSystemColors');
      return SystemColorPalette.fromMap(result);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  void addListener(SystemColorsChangedCallback listener) {
    if (!_listeners.contains(listener)) {
      _listeners.add(listener);
    }
    if (!_handlerAttached) {
      _handlerAttached = true;
      _channel.setMethodCallHandler(_handleMethodCall);
    }
  }

  void removeListener(SystemColorsChangedCallback listener) {
    _listeners.remove(listener);
    if (_listeners.isEmpty && _handlerAttached) {
      _handlerAttached = false;
      _channel.setMethodCallHandler(null);
    }
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (call.method != 'systemColorsChanged') return;
    final palette = SystemColorPalette.fromMap(call.arguments);
    for (final listener in List<SystemColorsChangedCallback>.from(_listeners)) {
      listener(palette);
    }
  }

  void dispose() {
    _listeners.clear();
    if (_handlerAttached) {
      _handlerAttached = false;
      _channel.setMethodCallHandler(null);
    }
  }
}
