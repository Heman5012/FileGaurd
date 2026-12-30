import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/auth_service.dart';
import '../services/face_service.dart';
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
    final auth = AuthService();
    await auth.removeLegacyColleagueData();
    final ready = await auth.isSetUp();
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
  String? error;
  bool busy = false;

  @override
  void dispose() {
    owner.dispose();
    ownerPin.dispose();
    ownerRepeat.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (owner.text.trim().isEmpty) {
      setState(() => error = 'Enter the owner name.');
      return;
    }
    if (ownerPin.text.length != 6 || ownerPin.text != ownerRepeat.text) {
      setState(() => error = 'Enter the same 6-digit owner PIN twice.');
      return;
    }
    setState(() {
      error = null;
      busy = true;
    });
    final ownerEnrolled = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const FaceCaptureScreen(mode: FaceCaptureMode.enroll),
      ),
    );
    if (!mounted) return;
    if (ownerEnrolled != true) {
      setState(() {
        busy = false;
        error = 'Owner face enrollment is required to finish setup.';
      });
      return;
    }
    final deleteEnrolled = await enrollDeleteConfirmationImage(context);
    if (!mounted) return;
    if (!deleteEnrolled) {
      setState(() {
        busy = false;
        error = 'Delete confirmation image is required to finish setup.';
      });
      return;
    }
    await AuthService().setUp(
      owner: owner.text.trim(),
      ownerPin: ownerPin.text,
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
            'Owner-only protection',
            style:
                textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            'Files stay in private app storage. Opening FileGuard requires the '
            'owner PIN and an owner face selfie. Deleting requires the owner '
            'PIN and matching the delete confirmation image.',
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
                  pinField(ownerPin, 'Owner PIN (6 digits)'),
                  pinField(ownerRepeat, 'Repeat owner PIN'),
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

class _AuthScreenState extends State<AuthScreen> {
  final pinController = TextEditingController();
  bool pinVerified = false;
  bool busy = false;
  String? error;

  @override
  void dispose() {
    pinController.dispose();
    super.dispose();
  }

  Future<void> verifyPin() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final problem =
        await AuthService().checkPin(PinRole.owner, pinController.text);
    pinController.clear();
    if (!mounted) return;
    if (problem != null) {
      await HistoryService().add('Unlock refused (owner PIN)');
      if (!mounted) return;
      setState(() {
        busy = false;
        error = problem;
      });
      return;
    }

    final hasOwnerFace = await FaceService().hasFace();
    if (!mounted) return;
    if (!hasOwnerFace) {
      await VaultService().clearTemp();
      await HistoryService().add('App unlocked (owner PIN only; face missing)');
      if (mounted) go(context, const DashboardScreen());
      return;
    }

    setState(() {
      pinVerified = true;
      busy = false;
    });
    await verifyFaceAndUnlock();
  }

  Future<void> verifyFaceAndUnlock() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const FaceCaptureScreen(mode: FaceCaptureMode.verify),
      ),
    );
    if (!mounted) return;
    if (ok != true) {
      await HistoryService().add('Unlock refused (owner face)');
      if (!mounted) return;
      setState(() {
        busy = false;
        error = 'Owner face verification did not pass.';
      });
      return;
    }

    await VaultService().clearTemp();
    await HistoryService().add('App unlocked');
    if (mounted) go(context, const DashboardScreen());
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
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
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: scheme.primary.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        pinVerified
                            ? Icons.face_retouching_natural_rounded
                            : Icons.pin_outlined,
                        size: 56,
                        color: scheme.secondary,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        pinVerified
                            ? 'Step 2: Take a live owner selfie (with a blink)'
                            : 'Step 1: Enter owner PIN',
                        textAlign: TextAlign.center,
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (!pinVerified) ...[
                        pinField(pinController, 'Owner PIN'),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton(
                            onPressed: busy ? null : verifyPin,
                            child: Text(busy ? 'Checking...' : 'Continue'),
                          ),
                        ),
                      ] else ...[
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: busy ? null : verifyFaceAndUnlock,
                            icon: const Icon(Icons.camera_front_rounded),
                            label: Text(
                              busy ? 'Checking...' : 'Verify owner face',
                            ),
                          ),
                        ),
                      ],
                      if (error != null) ...[
                        const SizedBox(height: 14),
                        Text(
                          error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.error),
                        ),
                      ],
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
