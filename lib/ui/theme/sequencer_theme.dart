import 'package:material_ui/material_ui.dart';

@immutable
class SequencerColors extends ThemeExtension<SequencerColors> {
  final Color success;
  final Color successContainer;
  final Color onSuccessContainer;
  final Color warning;
  final Color warningContainer;
  final Color onWarningContainer;
  final Color skyTint;
  final Color onSkyTint;
  final Color mintTint;
  final Color onMintTint;
  final Color lavenderTint;
  final Color onLavenderTint;
  final Color indigoTint;
  final Color onIndigoTint;

  const SequencerColors({
    required this.success,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.skyTint,
    required this.onSkyTint,
    required this.mintTint,
    required this.onMintTint,
    required this.lavenderTint,
    required this.onLavenderTint,
    required this.indigoTint,
    required this.onIndigoTint,
  });

  static const light = SequencerColors(
    success: Color(0xFF15803D),
    successContainer: Color(0xFFDCFCE7),
    onSuccessContainer: Color(0xFF14532D),
    warning: Color(0xFFB45309),
    warningContainer: Color(0xFFFEF3C7),
    onWarningContainer: Color(0xFF78350F),
    skyTint: Color(0xFFE0F2FE),
    onSkyTint: Color(0xFF075985),
    mintTint: Color(0xFFCCFBF1),
    onMintTint: Color(0xFF115E59),
    lavenderTint: Color(0xFFEDE9FE),
    onLavenderTint: Color(0xFF5B21B6),
    indigoTint: Color(0xFFE0E7FF),
    onIndigoTint: Color(0xFF3730A3),
  );

  static const dark = SequencerColors(
    success: Color(0xFF4ADE80),
    successContainer: Color(0xFF14532D),
    onSuccessContainer: Color(0xFFDCFCE7),
    warning: Color(0xFFFBBF24),
    warningContainer: Color(0xFF78350F),
    onWarningContainer: Color(0xFFFEF3C7),
    skyTint: Color(0xFF0C4A6E),
    onSkyTint: Color(0xFFE0F2FE),
    mintTint: Color(0xFF134E4A),
    onMintTint: Color(0xFFCCFBF1),
    lavenderTint: Color(0xFF4C1D95),
    onLavenderTint: Color(0xFFEDE9FE),
    indigoTint: Color(0xFF312E81),
    onIndigoTint: Color(0xFFE0E7FF),
  );

  @override
  SequencerColors copyWith({
    Color? success,
    Color? successContainer,
    Color? onSuccessContainer,
    Color? warning,
    Color? warningContainer,
    Color? onWarningContainer,
    Color? skyTint,
    Color? onSkyTint,
    Color? mintTint,
    Color? onMintTint,
    Color? lavenderTint,
    Color? onLavenderTint,
    Color? indigoTint,
    Color? onIndigoTint,
  }) {
    return SequencerColors(
      success: success ?? this.success,
      successContainer: successContainer ?? this.successContainer,
      onSuccessContainer: onSuccessContainer ?? this.onSuccessContainer,
      warning: warning ?? this.warning,
      warningContainer: warningContainer ?? this.warningContainer,
      onWarningContainer: onWarningContainer ?? this.onWarningContainer,
      skyTint: skyTint ?? this.skyTint,
      onSkyTint: onSkyTint ?? this.onSkyTint,
      mintTint: mintTint ?? this.mintTint,
      onMintTint: onMintTint ?? this.onMintTint,
      lavenderTint: lavenderTint ?? this.lavenderTint,
      onLavenderTint: onLavenderTint ?? this.onLavenderTint,
      indigoTint: indigoTint ?? this.indigoTint,
      onIndigoTint: onIndigoTint ?? this.onIndigoTint,
    );
  }

  @override
  SequencerColors lerp(ThemeExtension<SequencerColors>? other, double t) {
    if (other is! SequencerColors) return this;
    return SequencerColors(
      success: Color.lerp(success, other.success, t)!,
      successContainer:
          Color.lerp(successContainer, other.successContainer, t)!,
      onSuccessContainer:
          Color.lerp(onSuccessContainer, other.onSuccessContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer:
          Color.lerp(warningContainer, other.warningContainer, t)!,
      onWarningContainer:
          Color.lerp(onWarningContainer, other.onWarningContainer, t)!,
      skyTint: Color.lerp(skyTint, other.skyTint, t)!,
      onSkyTint: Color.lerp(onSkyTint, other.onSkyTint, t)!,
      mintTint: Color.lerp(mintTint, other.mintTint, t)!,
      onMintTint: Color.lerp(onMintTint, other.onMintTint, t)!,
      lavenderTint: Color.lerp(lavenderTint, other.lavenderTint, t)!,
      onLavenderTint: Color.lerp(onLavenderTint, other.onLavenderTint, t)!,
      indigoTint: Color.lerp(indigoTint, other.indigoTint, t)!,
      onIndigoTint: Color.lerp(onIndigoTint, other.onIndigoTint, t)!,
    );
  }
}

class SequencerTheme {
  static const TextStyle monoStyle = TextStyle(
    fontFamily: 'monospace',
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static ThemeData light() {
    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF004AC6),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFF2563EB),
      onPrimaryContainer: Color(0xFFEEEFFF),
      secondary: Color(0xFF006A61),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFF86F2E4),
      onSecondaryContainer: Color(0xFF005049),
      tertiary: Color(0xFF6A1EDB),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFF8343F4),
      onTertiaryContainer: Color(0xFFF7EDFF),
      error: Color(0xFFBA1A1A),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFFFDAD6),
      onErrorContainer: Color(0xFF93000A),
      surface: Color(0xFFF6FAFD),
      onSurface: Color(0xFF171C1F),
      surfaceDim: Color(0xFFD6DBDD),
      surfaceBright: Color(0xFFF6FAFD),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF0F4F7),
      surfaceContainer: Color(0xFFEAEEF1),
      surfaceContainerHigh: Color(0xFFE5E9EC),
      surfaceContainerHighest: Color(0xFFDFE3E6),
      onSurfaceVariant: Color(0xFF434655),
      outline: Color(0xFF737686),
      outlineVariant: Color(0xFFC3C6D7),
      inverseSurface: Color(0xFF2C3134),
      onInverseSurface: Color(0xFFEDF1F4),
      inversePrimary: Color(0xFFB4C5FF),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
    );
    return _buildTheme(scheme, SequencerColors.light);
  }

  static ThemeData dark() {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFB4C5FF),
      onPrimary: Color(0xFF002A78),
      primaryContainer: Color(0xFF2563EB),
      onPrimaryContainer: Color(0xFFEEEFFF),
      secondary: Color(0xFF6BD8CB),
      onSecondary: Color(0xFF003732),
      secondaryContainer: Color(0xFF29A195),
      onSecondaryContainer: Color(0xFF001D1A),
      tertiary: Color(0xFFD2BBFF),
      onTertiary: Color(0xFF3F008E),
      tertiaryContainer: Color(0xFF8343F4),
      onTertiaryContainer: Color(0xFFF7EDFF),
      error: Color(0xFFFFB4AB),
      onError: Color(0xFF690005),
      errorContainer: Color(0xFF93000A),
      onErrorContainer: Color(0xFFFFDAD6),
      surface: Color(0xFF0F1416),
      onSurface: Color(0xFFDFE3E6),
      surfaceDim: Color(0xFF0F1416),
      surfaceBright: Color(0xFF353A3C),
      surfaceContainerLowest: Color(0xFF0A0F11),
      surfaceContainerLow: Color(0xFF171C1F),
      surfaceContainer: Color(0xFF1B2023),
      surfaceContainerHigh: Color(0xFF262B2D),
      surfaceContainerHighest: Color(0xFF313538),
      onSurfaceVariant: Color(0xFFC3C6D7),
      outline: Color(0xFF8D90A0),
      outlineVariant: Color(0xFF434655),
      inverseSurface: Color(0xFFDFE3E6),
      onInverseSurface: Color(0xFF2C3134),
      inversePrimary: Color(0xFF0053DB),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
    );
    return _buildTheme(scheme, SequencerColors.dark);
  }

  static ThemeData _buildTheme(ColorScheme scheme, SequencerColors ext) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      extensions: [ext],
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

