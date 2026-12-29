import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

const fallbackSeed = Color(0xffcae250);

Color seedFromAccent(String value) {
  final match = RegExp(r'^rgb\((\d+),\s*(\d+),\s*(\d+)\)$').firstMatch(value);
  if (match == null) return fallbackSeed;
  final channels = [for (var i = 1; i <= 3; i++) int.parse(match[i]!)];
  if (channels.any((c) => c > 255)) return fallbackSeed;
  final color = Color.fromARGB(255, channels[0], channels[1], channels[2]);
  // Chromium may expose only its fixed control blue, even with a custom OS accent.
  return color == const Color(0xff0075ff) ? fallbackSeed : color;
}

Color browserSeed() {
  final probe = web.HTMLSpanElement();
  try {
    probe.style.color = 'AccentColor';
    if (probe.style.color.isEmpty) return fallbackSeed;
    web.document.body!.appendChild(probe);
    return seedFromAccent(web.window.getComputedStyle(probe).color);
  } catch (_) {
    return fallbackSeed;
  } finally {
    probe.remove();
  }
}

ThemeData transferTheme(Color seed, Brightness brightness) {
  final scheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: brightness,
    dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamilyFallback: const ['L1FT Sans'],
    scaffoldBackgroundColor: scheme.surface,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainer,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 19),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(88, 52),
        backgroundColor: brightness == Brightness.light
            ? scheme.primaryContainer
            : scheme.primary,
        foregroundColor: brightness == Brightness.light
            ? scheme.onPrimaryContainer
            : scheme.onPrimary,
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
      ),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant),
  );
}
