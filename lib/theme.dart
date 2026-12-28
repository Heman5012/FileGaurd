import 'package:flutter/material.dart';

const electricBlue = Color(0xFF2979FF);
const cyan = Color(0xFF00E5FF);
const cyanLight = Color(0xFF0097A7);

const _lightBg = Color(0xFFF4F6FA);
const _lightSurface = Colors.white;
const _lightFill = Color(0xFFEDF1F7);
const _lightBorder = Color(0xFFE1E6EF);

const _darkBg = Color(0xFF0D1321);
const _darkSurface = Color(0xFF161F33);
const _darkFill = Color(0xFF1D2842);
const _darkBorder = Color(0xFF273452);

ThemeData _buildTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final bg = isDark ? _darkBg : _lightBg;
  final surface = isDark ? _darkSurface : _lightSurface;
  final fill = isDark ? _darkFill : _lightFill;
  final border = isDark ? _darkBorder : _lightBorder;
  final accent = isDark ? cyan : cyanLight;

  final baseScheme = ColorScheme.fromSeed(
    seedColor: electricBlue,
    brightness: brightness,
  );

  final scheme = baseScheme.copyWith(
    primary: electricBlue,
    onPrimary: Colors.white,
    secondary: accent,
    onSecondary: isDark ? Colors.black : Colors.white,
    surface: surface,
    surfaceContainerHighest: fill,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
        letterSpacing: -0.3,
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: border, width: 1),
      ),
      margin: EdgeInsets.zero,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: electricBlue,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: fill,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: border, width: 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: electricBlue, width: 1.5),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: electricBlue,
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
  );
}

final fileGuardLightTheme = _buildTheme(Brightness.light);
final fileGuardDarkTheme = _buildTheme(Brightness.dark);

/// Original FileGuard geometric shield-and-folder emblem.
class FileGuardLogo extends StatelessWidget {
  const FileGuardLogo({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _FileGuardLogoPainter(),
    );
  }
}

class _FileGuardLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final shieldPath = Path()
      ..moveTo(w * 0.5, h * 0.06)
      ..lineTo(w * 0.88, h * 0.2)
      ..lineTo(w * 0.88, h * 0.52)
      ..quadraticBezierTo(w * 0.88, h * 0.8, w * 0.5, h * 0.94)
      ..quadraticBezierTo(w * 0.12, h * 0.8, w * 0.12, h * 0.52)
      ..lineTo(w * 0.12, h * 0.2)
      ..close();

    final shieldPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [electricBlue, cyan],
      ).createShader(Rect.fromLTWH(0, 0, w, h));

    canvas.drawPath(shieldPath, shieldPaint);

    final innerPaint = Paint()..color = Colors.white.withValues(alpha: 0.92);
    final folderRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.28, h * 0.36, w * 0.44, h * 0.3),
      Radius.circular(w * 0.07),
    );
    canvas.drawRRect(folderRect, innerPaint);

    final tabRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.28, h * 0.30, w * 0.22, h * 0.12),
      Radius.circular(w * 0.05),
    );
    canvas.drawRRect(tabRect, innerPaint);

    final keyholePaint = Paint()..color = electricBlue;
    canvas.drawCircle(Offset(w * 0.5, h * 0.49), w * 0.055, keyholePaint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(w * 0.5, h * 0.56),
          width: w * 0.05,
          height: h * 0.09,
        ),
        Radius.circular(w * 0.02),
      ),
      keyholePaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
