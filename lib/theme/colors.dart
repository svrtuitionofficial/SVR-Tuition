import 'package:flutter/material.dart';

Color hex(String h) {
  var s = h.replaceFirst('#', '');
  if (s.length == 6) s = 'ff$s';
  return Color(int.parse(s, radix: 16));
}

/// Ported from globals.css (oklch → hex) + the Tailwind palette the web UI leans on.
class Palette {
  Palette._();
  static const slate = {50: Color(0xfff8fafc), 100: Color(0xfff1f5f9), 200: Color(0xffe2e8f0), 300: Color(0xffcbd5e1), 400: Color(0xff94a3b8), 500: Color(0xff64748b), 600: Color(0xff475569), 700: Color(0xff334155), 800: Color(0xff1e293b), 900: Color(0xff0f172a), 950: Color(0xff020617)};
  static const blue = {50: Color(0xffeff6ff), 100: Color(0xffdbeafe), 200: Color(0xffbfdbfe), 300: Color(0xff93c5fd), 400: Color(0xff60a5fa), 500: Color(0xff3b82f6), 600: Color(0xff2563eb), 700: Color(0xff1d4ed8), 800: Color(0xff1e40af), 900: Color(0xff1e3a8a), 950: Color(0xff172554)};
  static const cyan = {50: Color(0xffecfeff), 100: Color(0xffcffafe), 200: Color(0xffa5f3fc), 300: Color(0xff67e8f9), 400: Color(0xff22d3ee), 500: Color(0xff06b6d4), 600: Color(0xff0891b2), 700: Color(0xff0e7490), 800: Color(0xff155e75), 900: Color(0xff164e63), 950: Color(0xff083344)};
  static const indigo = {50: Color(0xffeef2ff), 100: Color(0xffe0e7ff), 200: Color(0xffc7d2fe), 300: Color(0xffa5b4fc), 400: Color(0xff818cf8), 500: Color(0xff6366f1), 600: Color(0xff4f46e5), 700: Color(0xff4338ca), 800: Color(0xff3730a3), 900: Color(0xff312e81), 950: Color(0xff1e1b4b)};
  static const violet = {50: Color(0xfff5f3ff), 100: Color(0xffede9fe), 200: Color(0xffddd6fe), 300: Color(0xffc4b5fd), 400: Color(0xffa78bfa), 500: Color(0xff8b5cf6), 600: Color(0xff7c3aed), 700: Color(0xff6d28d9), 800: Color(0xff5b21b6), 900: Color(0xff4c1d95), 950: Color(0xff2e1065)};
  static const emerald = {50: Color(0xffecfdf5), 100: Color(0xffd1fae5), 200: Color(0xffa7f3d0), 300: Color(0xff6ee7b7), 400: Color(0xff34d399), 500: Color(0xff10b981), 600: Color(0xff059669), 700: Color(0xff047857), 800: Color(0xff065f46), 900: Color(0xff064e3b), 950: Color(0xff022c22)};
  static const green = {50: Color(0xfff0fdf4), 100: Color(0xffdcfce7), 200: Color(0xffbbf7d0), 300: Color(0xff86efac), 400: Color(0xff4ade80), 500: Color(0xff22c55e), 600: Color(0xff16a34a), 700: Color(0xff15803d), 800: Color(0xff166534), 900: Color(0xff14532d), 950: Color(0xff052e16)};
  static const amber = {50: Color(0xfffffbeb), 100: Color(0xfffef3c7), 200: Color(0xfffde68a), 300: Color(0xfffcd34d), 400: Color(0xfffbbf24), 500: Color(0xfff59e0b), 600: Color(0xffd97706), 700: Color(0xffb45309), 800: Color(0xff92400e), 900: Color(0xff78350f), 950: Color(0xff451a03)};
  static const orange = {50: Color(0xfffff7ed), 100: Color(0xffffedd5), 200: Color(0xfffed7aa), 300: Color(0xfffdba74), 400: Color(0xfffb923c), 500: Color(0xfff97316), 600: Color(0xffea580c), 700: Color(0xffc2410c), 800: Color(0xff9a3412), 900: Color(0xff7c2d12), 950: Color(0xff431407)};
  static const rose = {50: Color(0xfffff1f2), 100: Color(0xffffe4e6), 200: Color(0xfffecdd3), 300: Color(0xfffda4af), 400: Color(0xfffb7185), 500: Color(0xfff43f5e), 600: Color(0xffe11d48), 700: Color(0xffbe123c), 800: Color(0xff9f1239), 900: Color(0xff881337), 950: Color(0xff4c0519)};
  static const red = {50: Color(0xfffef2f2), 100: Color(0xfffee2e2), 200: Color(0xfffecaca), 300: Color(0xfffca5a5), 400: Color(0xfff87171), 500: Color(0xffef4444), 600: Color(0xffdc2626), 700: Color(0xffb91c1c), 800: Color(0xff991b1b), 900: Color(0xff7f1d1d), 950: Color(0xff450a0a)};
  static const purple = {50: Color(0xfffaf5ff), 100: Color(0xfff3e8ff), 200: Color(0xffe9d5ff), 300: Color(0xffd8b4fe), 400: Color(0xffc084fc), 500: Color(0xffa855f7), 600: Color(0xff9333ea), 700: Color(0xff7e22ce), 800: Color(0xff6b21a8), 900: Color(0xff581c87), 950: Color(0xff3b0764)};
  static const pink = {50: Color(0xfffdf2f8), 100: Color(0xfffce7f3), 200: Color(0xfffbcfe8), 300: Color(0xfff472b6), 400: Color(0xfff472b6), 500: Color(0xffec4899), 600: Color(0xffdb2777), 700: Color(0xffbe185d), 800: Color(0xff9d174d), 900: Color(0xff831843), 950: Color(0xff500724)};
  static const teal = {50: Color(0xfff0fdfa), 100: Color(0xffccfbf1), 200: Color(0xff99f6e4), 300: Color(0xff5eead4), 400: Color(0xff2dd4bf), 500: Color(0xff14b8a6), 600: Color(0xff0d9488), 700: Color(0xff0f766e), 800: Color(0xff115e59), 900: Color(0xff134e4a), 950: Color(0xff042f2e)};
  static const white = Color(0xffffffff);
  static const black = Color(0xff000000);
}

class ThemeColors {
  final Color background, foreground, card, cardBorder, primary, primaryForeground, secondary, secondaryForeground, muted, mutedForeground, accent, destructive, border, input, inputBorder, success, warning, info, surface, surfaceElevated, tabBar, overlay;
  final List<Color> gradientPrimary, gradientSidebar;
  const ThemeColors({
    required this.background,
    required this.foreground,
    required this.card,
    required this.cardBorder,
    required this.primary,
    required this.primaryForeground,
    required this.secondary,
    required this.secondaryForeground,
    required this.muted,
    required this.mutedForeground,
    required this.accent,
    required this.destructive,
    required this.border,
    required this.input,
    required this.inputBorder,
    required this.success,
    required this.warning,
    required this.info,
    required this.surface,
    required this.surfaceElevated,
    required this.tabBar,
    required this.overlay,
    required this.gradientPrimary,
    required this.gradientSidebar,
  });
}

const lightColors = ThemeColors(
  background: Color(0xfff9fafb),
  foreground: Color(0xff0f172a),
  card: Color(0xffffffff),
  cardBorder: Color(0xffe2e8f0),
  primary: Color(0xff2563eb),
  primaryForeground: Color(0xffffffff),
  secondary: Color(0xffecf3f8),
  secondaryForeground: Color(0xff0f171f),
  muted: Color(0xffeaeff3),
  mutedForeground: Color(0xff64748b),
  accent: Color(0xff0891b2),
  destructive: Color(0xffdc2626),
  border: Color(0xffd7dfe5),
  input: Color(0xffffffff),
  inputBorder: Color(0xffcbd5e1),
  success: Color(0xff059669),
  warning: Color(0xffd97706),
  info: Color(0xff0891b2),
  surface: Color(0xfff1f5f9),
  surfaceElevated: Color(0xffffffff),
  tabBar: Color(0xffffffff),
  overlay: Color(0x990f172a),
  gradientPrimary: [Color(0xff06b6d4), Color(0xff2563eb)],
  gradientSidebar: [Color(0xfff8fafc), Color(0xffecfeff)],
);

const darkColors = ThemeColors(
  background: Color(0xff0b1220),
  foreground: Color(0xffeaeff3),
  card: Color(0xff111a2b),
  cardBorder: Color(0xff1e293b),
  primary: Color(0xff3b82f6),
  primaryForeground: Color(0xff0b1220),
  secondary: Color(0xff0f1923),
  secondaryForeground: Color(0xffeaeff3),
  muted: Color(0xff172033),
  mutedForeground: Color(0xff94a3b8),
  accent: Color(0xff22d3ee),
  destructive: Color(0xfff87171),
  border: Color(0xff1f2937),
  input: Color(0xff0f172a),
  inputBorder: Color(0xff334155),
  success: Color(0xff34d399),
  warning: Color(0xfffbbf24),
  info: Color(0xff22d3ee),
  surface: Color(0xff0f172a),
  surfaceElevated: Color(0xff1e293b),
  tabBar: Color(0xff0f172a),
  overlay: Color(0xb3000000),
  gradientPrimary: [Color(0xff0891b2), Color(0xff1d4ed8)],
  gradientSidebar: [Color(0xff020617), Color(0xff0f172a)],
);
