import 'package:flutter/material.dart';

import 'screens/start_screens.dart';
import 'theme.dart';

final navigatorKey = GlobalKey<NavigatorState>();

/// True while the system file picker is open, so it does not lock the app.
bool pickingFiles = false;

/// True while the startup authentication prompt is open.
bool authenticating = false;

void main() => runApp(const FileGuardApp());

void lockApp() {
  navigatorKey.currentState?.pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const SplashScreen()),
    (_) => false,
  );
}

class FileGuardApp extends StatefulWidget {
  const FileGuardApp({super.key});

  @override
  State<FileGuardApp> createState() => _FileGuardAppState();
}

class _FileGuardAppState extends State<FileGuardApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && !pickingFiles && !authenticating) {
      lockApp();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FileGuard',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: fileGuardLightTheme,
      darkTheme: fileGuardDarkTheme,
      themeMode: ThemeMode.system,
      home: const SplashScreen(),
    );
  }
}
