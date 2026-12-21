import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// "Petrol & Diesel": deep petrol surfaces and one living material, the
/// amber fuel itself. The fuel gradient is identical in both brightnesses.
abstract final class AppColors {
  static const ink = Color(0xFF04191C);
  static const inkRaised = Color(0xFF072226);
  static const panel = Color(0xFF0B2B30);
  static const panelHigh = Color(0xFF123A40);
  static const line = Color(0xFF3A6A71);
  static const diesel = Color(0xFFFFB627);
  static const dieselSoft = Color(0xFF45330C);
  static const aqua = Color(0xFF74E4D3);
  static const aquaSoft = Color(0xFF0E4547);
  static const ice = Color(0xFFF0F8F5);
  static const muted = Color(0xFFA6C2C1);
  static const danger = Color(0xFFFF9080);

  static const petrol = Color(0xFF07515B);

  static const fuelSurface = Color(0xFFFFCB4D);
  static const fuelTop = Color(0xFFFFB627);
  static const fuelBottom = Color(0xFFF2711C);

  /// Text and icons on top of the fuel, in every theme.
  static const onFuel = Color(0xFF2A1500);
}

abstract final class AppSpacing {
  static const xxs = 4.0;
  static const xs = 8.0;
  static const sm = 12.0;
  static const md = 16.0;
  static const lg = 20.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const page = 20.0;
}

abstract final class AppRadii {
  static const small = 12.0;
  static const medium = 16.0;
  static const large = 24.0;
  static const hero = 36.0;
  static const pill = 999.0;
}

/// Durations and curves for the whole app. Movement always honours the
/// system's "remove animations" setting.
abstract final class AppMotion {
  static const quick = Duration(milliseconds: 160);
  static const base = Duration(milliseconds: 300);
  static const slow = Duration(milliseconds: 480);
  static const count = Duration(milliseconds: 700);

  static const enter = Cubic(0.05, 0.7, 0.1, 1);
  static const exit = Cubic(0.3, 0, 0.8, 0.15);
  static const move = Cubic(0.2, 0, 0, 1);

  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  static Duration of(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}

/// Condensed gauge numerals. Tabular, so counting values never jitter.
abstract final class AppNumerals {
  static const family = 'FiraCondensed';

  static TextStyle style(double size, {Color? color, double height = 1}) =>
      TextStyle(
        fontFamily: family,
        fontWeight: FontWeight.w700,
        fontSize: size,
        height: height,
        color: color,
        letterSpacing: size > 60 ? -1.5 : -0.2,
        fontFeatures: const [
          FontFeature.tabularFigures(),
          FontFeature.liningFigures(),
        ],
      );
}

abstract final class AppTheme {
  static ThemeData get dark => _build(Brightness.dark);
  static ThemeData get light => _build(Brightness.light);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.petrol,
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        ).copyWith(
          primary: isDark ? AppColors.diesel : AppColors.petrol,
          onPrimary: isDark ? AppColors.onFuel : Colors.white,
          primaryContainer: isDark
              ? AppColors.dieselSoft
              : const Color(0xFFBFE6E3),
          onPrimaryContainer: isDark
              ? const Color(0xFFFFE0A3)
              : const Color(0xFF03292E),
          secondary: isDark ? AppColors.aqua : const Color(0xFF9A4D00),
          onSecondary: isDark ? const Color(0xFF00302E) : Colors.white,
          secondaryContainer: isDark
              ? AppColors.aquaSoft
              : const Color(0xFFFFDCC0),
          onSecondaryContainer: isDark
              ? const Color(0xFFC6F7EF)
              : const Color(0xFF2D1600),
          surface: isDark ? AppColors.inkRaised : const Color(0xFFF7FBFA),
          surfaceContainerLowest: isDark ? AppColors.ink : Colors.white,
          surfaceContainerLow: isDark
              ? AppColors.inkRaised
              : const Color(0xFFF1F7F5),
          surfaceContainer: isDark ? AppColors.panel : Colors.white,
          surfaceContainerHigh: isDark
              ? AppColors.panelHigh
              : const Color(0xFFDDE9E7),
          surfaceContainerHighest: isDark
              ? const Color(0xFF1B4A51)
              : const Color(0xFFCFDFDD),
          onSurface: isDark ? AppColors.ice : const Color(0xFF06292E),
          onSurfaceVariant: isDark ? AppColors.muted : const Color(0xFF44646A),
          outline: isDark ? AppColors.line : const Color(0xFF6E8E93),
          outlineVariant: isDark
              ? const Color(0xFF17424A)
              : const Color(0xFFD0DFDD),
          error: isDark ? AppColors.danger : const Color(0xFFBA1A1A),
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      // Android knows its own Roboto, the web version brings it along.
      fontFamily: kIsWeb ? 'Roboto' : null,
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? AppColors.ink : const Color(0xFFE8F1EF),
      visualDensity: VisualDensity.standard,
    );

    final textTheme = base.textTheme.copyWith(
      displayLarge: AppNumerals.style(112, color: scheme.onSurface),
      displayMedium: AppNumerals.style(64, color: scheme.onSurface),
      displaySmall: AppNumerals.style(40, color: scheme.onSurface),
      headlineLarge: base.textTheme.headlineLarge?.copyWith(
        fontSize: 30,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
        height: 1.08,
      ),
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontSize: 25,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontSize: 20,
        fontFeatures: const [FontFeature.tabularFigures()],
        fontWeight: FontWeight.w700,
        letterSpacing: -0.25,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        letterSpacing: -0.15,
        fontFeatures: const [FontFeature.tabularFigures()],
        fontWeight: FontWeight.w700,
      ),
      labelSmall: base.textTheme.labelSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: 0.35,
      ),
      labelLarge: base.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: 0.1,
      ),
      bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.45),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.42),
      bodySmall: base.textTheme.bodySmall?.copyWith(height: 1.35),
    );

    return base.copyWith(
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: base.scaffoldBackgroundColor,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 60,
        titleSpacing: AppSpacing.page,
        titleTextStyle: textTheme.headlineMedium?.copyWith(
          color: scheme.onSurface,
          fontWeight: FontWeight.w800,
        ),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.large),
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
          if (kIsWeb) ...{
            TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
            TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
            TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
            TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          },
        },
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        elevation: 0,
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          return IconThemeData(
            size: 24,
            color: states.contains(WidgetState.selected)
                ? scheme.primary
                : scheme.onSurfaceVariant,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          return textTheme.labelMedium?.copyWith(
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w800
                : FontWeight.w600,
            color: states.contains(WidgetState.selected)
                ? scheme.primary
                : scheme.onSurfaceVariant,
          );
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainer,
        selectedColor: scheme.primaryContainer,
        checkmarkColor: scheme.primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        side: BorderSide(color: scheme.outlineVariant),
        labelStyle: textTheme.labelLarge,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainer,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 10,
        ),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
        labelStyle: TextStyle(color: scheme.onSurfaceVariant),
        helperStyle: TextStyle(color: scheme.onSurfaceVariant),
        errorMaxLines: 2,
        border: FilledFieldBorder(
          borderRadius: BorderRadius.circular(AppRadii.medium),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: FilledFieldBorder(
          borderRadius: BorderRadius.circular(AppRadii.medium),
          borderSide: BorderSide(
            color: isDark ? Colors.transparent : scheme.outlineVariant,
          ),
        ),
        focusedBorder: FilledFieldBorder(
          borderRadius: BorderRadius.circular(AppRadii.medium),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        errorBorder: FilledFieldBorder(
          borderRadius: BorderRadius.circular(AppRadii.medium),
          borderSide: BorderSide(color: scheme.error),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 54),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          shape: const StadiumBorder(),
          textStyle: textTheme.labelLarge?.copyWith(fontSize: 15),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 54),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          side: BorderSide(color: scheme.outline),
          shape: const StadiumBorder(),
          textStyle: textTheme.labelLarge?.copyWith(fontSize: 15),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.small),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.medium),
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? AppColors.ice : AppColors.inkRaised,
        contentTextStyle: TextStyle(
          color: isDark ? AppColors.ink : AppColors.ice,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.medium),
        ),
        insetPadding: const EdgeInsets.all(AppSpacing.md),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHigh,
      ),
      tabBarTheme: TabBarThemeData(
        dividerColor: Colors.transparent,
        indicatorColor: scheme.primary,
        indicatorSize: TabBarIndicatorSize.tab,
        labelColor: scheme.onSurface,
        unselectedLabelColor: scheme.onSurfaceVariant,
        labelStyle: textTheme.labelLarge,
        unselectedLabelStyle: textTheme.labelLarge,
      ),
    );
  }
}

/// Lets a filled field keep its label inside while the focus ring closes
/// all the way round. Material offers only one or the other.
class FilledFieldBorder extends OutlineInputBorder {
  const FilledFieldBorder({super.borderSide, super.borderRadius});

  @override
  bool get isOutline => false;

  @override
  FilledFieldBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
  }) => FilledFieldBorder(
    borderSide: borderSide ?? this.borderSide,
    borderRadius: borderRadius ?? this.borderRadius,
  );

  static FilledFieldBorder _mix(
    FilledFieldBorder a,
    FilledFieldBorder b,
    double t,
  ) => FilledFieldBorder(
    borderRadius: BorderRadius.lerp(a.borderRadius, b.borderRadius, t)!,
    borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
  );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is FilledFieldBorder ? _mix(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is FilledFieldBorder ? _mix(this, b, t) : super.lerpTo(b, t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) => super.paint(canvas, rect, textDirection: textDirection);
}
