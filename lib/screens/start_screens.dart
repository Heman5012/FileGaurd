import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../main.dart';
import '../services/auth_service.dart';
import '../services/history_service.dart';
import '../services/vault_service.dart';
import '../theme.dart';
import 'browse_screens.dart';
import 'face_screen.dart';

void go(BuildContext context, Widget screen) {
  Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => screen));
}

Widget pinField(TextEditingController controller, String label) => TextField(
      controller: controller,
      obscureText: true,
      maxLength: 6,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Icons.pin_outlined),
      ),
    );

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _next();
  }

  Future<void> _next() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final ready = await AuthService().isSetUp();
    if (!mounted) return;
    go(context, ready ? const AuthScreen() : const SetupScreen());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const FileGuardLogo(size: 88),
            const SizedBox(height: 16),
            Text(
              'FileGuard',
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final owner = TextEditingController();
  final ownerPin = TextEditingController();
  final ownerRepeat = TextEditingController();
  final colleague = TextEditingController();
  final colleaguePin = TextEditingController();
  final colleagueRepeat = TextEditingController();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    for (final c in [
      owner,
      ownerPin,
      ownerRepeat,
      colleague,
      colleaguePin,
      colleagueRepeat,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (owner.text.trim().isEmpty || colleague.text.trim().isEmpty) {
      setState(() => error = 'Enter both owner and colleague names.');
      return;
    }
    if (ownerPin.text.length != 6 || ownerPin.text != ownerRepeat.text) {
      setState(() => error = 'Enter the same 6-digit owner approval PIN twice.');
      return;
    }
    if (colleaguePin.text.length != 6 ||
        colleaguePin.text != colleagueRepeat.text) {
      setState(
          () => error = 'Enter the same 6-digit colleague deletion PIN twice.');
      return;
    }
    if (ownerPin.text == colleaguePin.text) {
      setState(() => error = 'Owner and colleague PINs must be different.');
      return;
    }
    setState(() {
      error = null;
      busy = true;
    });
    final enrolled = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const FaceCaptureScreen(mode: FaceCaptureMode.enroll),
      ),
    );
    if (!mounted) return;
    if (enrolled != true) {
      setState(() {
        busy = false;
        error = 'Owner face enrollment is required to finish setup.';
      });
      return;
    }
    await AuthService().setUp(
      owner: owner.text.trim(),
      colleague: colleague.text.trim(),
      ownerPin: ownerPin.text,
      colleaguePin: colleaguePin.text,
    );
    await HistoryService().add('Setup completed');
    if (mounted) go(context, const AuthScreen());
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            FileGuardLogo(size: 30),
            SizedBox(width: 10),
            Text('Set up FileGuard'),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Dual-approval protection',
            style:
                textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            'Files stay in private app storage. Deleting any file or folder '
            'requires the colleague PIN, a fingerprint, and the owner approval PIN.',
            style: textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Owner',
                      style: textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  TextField(
                    controller: owner,
                    decoration: const InputDecoration(
                      labelText: 'Owner name',
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                  ),
                  const SizedBox(height: 12),
                  pinField(ownerPin, 'Owner approval PIN (6 digits)'),
                  pinField(ownerRepeat, 'Repeat owner approval PIN'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Colleague',
                      style: textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(
                    'Hand the phone to your colleague to enter their private deletion PIN.',
                    style: textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: colleague,
                    decoration: const InputDecoration(
                      labelText: 'Colleague name',
                      prefixIcon: Icon(Icons.badge_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  pinField(colleaguePin, 'Colleague deletion PIN (6 digits)'),
                  pinField(colleagueRepeat, 'Repeat colleague deletion PIN'),
                ],
              ),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 14),
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: busy ? null : save,
            icon: const Icon(Icons.check_circle_outline),
            label: Text(busy ? 'Saving...' : 'Finish setup'),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> with WidgetsBindingObserver {
  String message = 'Unlock with your fingerprint or phone screen lock';
  bool busy = false;
  bool _prompted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoPrompt());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _prompted = false;
    } else if (state == AppLifecycleState.resumed) {
      _autoPrompt();
    }
  }

  void _autoPrompt() {
    if (!mounted || _prompted || busy) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    _prompted = true;
    unlock();
  }

  Future<void> unlock() async {
    if (busy) return;
    setState(() => busy = true);
    authenticating = true;
    final bool ok;
    try {
      ok = await AuthService().unlockApp();
    } finally {
      authenticating = false;
    }
    if (!mounted) return;
    if (!ok) {
      setState(() {
        busy = false;
        message =
            'Not unlocked. Tap the fingerprint icon or use your phone lock screen password.';
      });
      return;
    }
    await VaultService().clearTemp();
    await HistoryService().add('App unlocked');
    if (mounted) go(context, const DashboardScreen());
  }

  Future<void> unlockWithPassword() async {
    if (busy) return;
    setState(() => busy = true);
    authenticating = true;
    final bool ok;
    try {
      ok = await AuthService().unlockWithDeviceCredential();
    } finally {
      authenticating = false;
    }
    if (!mounted) return;
    if (!ok) {
      setState(() {
        busy = false;
        message = 'Phone lock screen password not verified. Try again.';
      });
      return;
    }
    await VaultService().clearTemp();
    await HistoryService().add('App unlocked (phone lock screen password)');
    if (mounted) go(context, const DashboardScreen());
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const FileGuardLogo(size: 76),
                const SizedBox(height: 20),
                Text(
                  'FileGuard',
                  style: textTheme.headlineMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 28),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.25),
                    ),
                  ),
                  child: Column(
                    children: [
                      InkWell(
                        borderRadius: BorderRadius.circular(48),
                        onTap: busy ? null : unlock,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Icon(
                            Icons.fingerprint,
                            size: 72,
                            color: Theme.of(context).colorScheme.secondary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: textTheme.bodyLarge,
                      ),
                      const SizedBox(height: 20),
                      OutlinedButton.icon(
                        onPressed: busy ? null : unlockWithPassword,
                        icon: const Icon(Icons.password_rounded),
                        label: const Text('Use phone password / PIN'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
