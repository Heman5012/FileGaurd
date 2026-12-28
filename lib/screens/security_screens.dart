import 'dart:io';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/face_service.dart';
import '../services/history_service.dart';
import '../services/vault_service.dart';
import 'browse_screens.dart';
import 'face_screen.dart';
import 'start_screens.dart';

enum _DeleteStep { colleaguePin, fingerprint, ownerPin, ownerFace }

class DeleteScreen extends StatefulWidget {
  const DeleteScreen({super.key, required this.item});
  final FileSystemEntity item;

  @override
  State<DeleteScreen> createState() => _DeleteScreenState();
}

class _DeleteScreenState extends State<DeleteScreen> {
  final colleaguePin = TextEditingController();
  final ownerPin = TextEditingController();
  _DeleteStep step = _DeleteStep.colleaguePin;
  String? error;
  bool busy = false;

  @override
  void dispose() {
    colleaguePin.dispose();
    ownerPin.dispose();
    super.dispose();
  }

  Future<void> verifyColleaguePin() async {
    setState(() {
      error = null;
      busy = true;
    });
    final name = nameOf(widget.item);
    final problem =
        await AuthService().checkPin(PinRole.colleague, colleaguePin.text);
    colleaguePin.clear();
    if (!mounted) return;
    if (problem != null) {
      await history.add('Delete refused (colleague PIN) for $name');
      if (mounted) {
        setState(() {
          error = problem;
          busy = false;
        });
      }
      return;
    }
    setState(() {
      step = _DeleteStep.fingerprint;
      busy = false;
    });
  }

  Future<void> verifyFingerprint() async {
    setState(() {
      error = null;
      busy = true;
    });
    final name = nameOf(widget.item);
    final ok = await AuthService().fingerprint(
      reason: 'Confirm fingerprint to continue deleting $name',
    );
    if (!mounted) return;
    if (!ok) {
      await history.add('Delete refused (fingerprint) for $name');
      if (mounted) {
        setState(() {
          error = 'Fingerprint verification failed. Try again.';
          busy = false;
        });
      }
      return;
    }
    setState(() {
      step = _DeleteStep.ownerPin;
      busy = false;
    });
  }

  Future<void> verifyOwnerPin() async {
    setState(() {
      error = null;
      busy = true;
    });
    final name = nameOf(widget.item);
    final problem = await AuthService().checkPin(PinRole.owner, ownerPin.text);
    ownerPin.clear();
    if (!mounted) return;
    if (problem != null) {
      await history.add('Delete refused (owner PIN) for $name');
      if (mounted) {
        setState(() {
          error = problem;
          busy = false;
        });
      }
      return;
    }
    final hasFace = await FaceService().hasFace();
    if (!mounted) return;
    if (!hasFace) {
      await history.add('Delete refused (no owner face enrolled) for $name');
      setState(() {
        error = 'No owner face is enrolled. Add an owner face in Settings '
            '(requires owner PIN) before deleting.';
        busy = false;
      });
      return;
    }
    setState(() {
      step = _DeleteStep.ownerFace;
      busy = false;
    });
  }

  Future<void> verifyOwnerFaceAndDelete() async {
    setState(() {
      error = null;
      busy = true;
    });
    final name = nameOf(widget.item);
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const FaceCaptureScreen(mode: FaceCaptureMode.verify),
      ),
    );
    if (!mounted) return;
    if (ok != true) {
      await history.add('Delete refused (owner face) for $name');
      if (mounted) {
        setState(() {
          error = 'Owner face verification did not pass.';
          busy = false;
        });
      }
      return;
    }
    try {
      await vault.delete(widget.item);
      await history.add('Deleted $name');
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = 'Delete failed: $e';
          busy = false;
        });
      }
    }
  }

  Widget _stepChip(String label, bool active, bool done) {
    final scheme = Theme.of(context).colorScheme;
    final bg = done
        ? scheme.primary.withValues(alpha: 0.16)
        : active
            ? scheme.primary
            : scheme.surfaceContainerHighest;
    final fg = done
        ? scheme.primary
        : active
            ? scheme.onPrimary
            : scheme.onSurfaceVariant;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (done) ...[
              Icon(Icons.check_circle, size: 14, color: fg),
              const SizedBox(width: 3),
            ],
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.item is Directory ? ' and everything inside it' : '';
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Confirm deletion')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Row(
            children: [
              _stepChip(
                '1. Colleague',
                step == _DeleteStep.colleaguePin,
                step.index > _DeleteStep.colleaguePin.index,
              ),
              const SizedBox(width: 6),
              _stepChip(
                '2. Finger',
                step == _DeleteStep.fingerprint,
                step.index > _DeleteStep.fingerprint.index,
              ),
              const SizedBox(width: 6),
              _stepChip(
                '3. Owner',
                step == _DeleteStep.ownerPin,
                step.index > _DeleteStep.ownerPin.index,
              ),
              const SizedBox(width: 6),
              _stepChip(
                '4. Face',
                step == _DeleteStep.ownerFace,
                false,
              ),
            ],
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Permanently delete ${nameOf(widget.item)}$all?',
                          style: textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'All 4 checks must pass: Colleague PIN, Fingerprint, '
                    'Owner PIN, then live Owner selfie.',
                    style: textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          if (step == _DeleteStep.colleaguePin) ...[
            Text('Step 1: Colleague deletion PIN',
                style: textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            pinField(colleaguePin, 'Colleague deletion PIN'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : verifyColleaguePin,
              child: Text(busy ? 'Checking...' : 'Verify colleague PIN'),
            ),
          ] else if (step == _DeleteStep.fingerprint) ...[
            Text('Step 2: Fingerprint verification',
                style: textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(
                      Icons.fingerprint,
                      size: 64,
                      color: Theme.of(context).colorScheme.secondary,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Confirm your fingerprint to proceed to owner approval.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: busy ? null : verifyFingerprint,
                      icon: const Icon(Icons.fingerprint),
                      label:
                          Text(busy ? 'Checking...' : 'Verify fingerprint'),
                    ),
                  ],
                ),
              ),
            ),
          ] else if (step == _DeleteStep.ownerPin) ...[
            Text('Step 3: Owner approval PIN',
                style: textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            pinField(ownerPin, 'Owner approval PIN'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : verifyOwnerPin,
              child: Text(busy ? 'Checking...' : 'Verify owner PIN'),
            ),
          ] else ...[
            Text('Step 4: Live owner face check',
                style: textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  children: [
                    Icon(
                      Icons.face_retouching_natural_rounded,
                      size: 64,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Take a live selfie (with a blink) to confirm owner identity and delete.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.error,
                        foregroundColor: Theme.of(context).colorScheme.onError,
                      ),
                      onPressed: busy ? null : verifyOwnerFaceAndDelete,
                      icon: const Icon(Icons.camera_front_rounded),
                      label: Text(
                          busy ? 'Checking...' : 'Verify face & delete'),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 14),
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Activity history')),
      body: FutureBuilder<List<Activity>>(
        future: history.read(),
        builder: (context, snapshot) {
          final items = snapshot.data;
          if (items == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (items.isEmpty) {
            return const Center(child: Text('No activity recorded yet.'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, i) => Card(
              child: ListTile(
                leading: const Icon(Icons.history),
                title: Text(items[i].text),
                subtitle: Text(formatShortDate(items[i].time)),
              ),
            ),
          );
        },
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final colleagueOld = TextEditingController();
  final colleagueNew = TextEditingController();
  final colleagueRepeat = TextEditingController();
  final ownerOld = TextEditingController();
  final ownerNew = TextEditingController();
  final ownerRepeat = TextEditingController();
  final faceOwnerPin = TextEditingController();

  String ownerName = '';
  String colleagueName = '';
  bool hasFace = false;
  String? colleagueMsg;
  String? ownerMsg;
  String? faceMsg;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final c in [
      colleagueOld,
      colleagueNew,
      colleagueRepeat,
      ownerOld,
      ownerNew,
      ownerRepeat,
      faceOwnerPin,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    final auth = AuthService();
    final o = await auth.ownerName();
    final col = await auth.colleagueName();
    final face = await FaceService().hasFace();
    if (mounted) {
      setState(() {
        ownerName = o;
        colleagueName = col;
        hasFace = face;
      });
    }
  }

  Future<void> updateOwnerFace() async {
    setState(() {
      busy = true;
      faceMsg = null;
    });
    final problem =
        await AuthService().checkPin(PinRole.owner, faceOwnerPin.text);
    faceOwnerPin.clear();
    if (!mounted) return;
    if (problem != null) {
      setState(() {
        busy = false;
        faceMsg = problem;
      });
      return;
    }
    final enrolled = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const FaceCaptureScreen(mode: FaceCaptureMode.enroll),
      ),
    );
    if (!mounted) return;
    if (enrolled == true) {
      await history.add(
        hasFace ? 'Owner face updated' : 'Owner face added',
      );
      await load();
      if (mounted) {
        setState(() {
          busy = false;
          faceMsg = 'Owner face saved.';
        });
      }
    } else {
      setState(() {
        busy = false;
        faceMsg = 'Owner face not changed.';
      });
    }
  }

  Future<void> changePin({
    required PinRole role,
    required TextEditingController oldCtrl,
    required TextEditingController newCtrl,
    required TextEditingController repeatCtrl,
    required void Function(String msg) setMessage,
  }) async {
    if (newCtrl.text.length != 6 || newCtrl.text != repeatCtrl.text) {
      setMessage('Enter the same new 6 digits twice.');
      return;
    }
    setState(() => busy = true);
    final auth = AuthService();
    var result = await auth.checkPin(role, oldCtrl.text);
    if (!mounted) return;
    if (result == null) {
      await auth.setPin(role, newCtrl.text);
      await history.add(
        role == PinRole.colleague
            ? 'Colleague deletion PIN changed'
            : 'Owner approval PIN changed',
      );
      result = 'PIN changed.';
    }
    if (!mounted) return;
    for (final c in [oldCtrl, newCtrl, repeatCtrl]) {
      c.clear();
    }
    setState(() => busy = false);
    setMessage(result);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Vault members',
                      style: textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.person_outline, size: 20),
                      const SizedBox(width: 8),
                      Text('Owner: $ownerName'),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(Icons.badge_outlined, size: 20),
                      const SizedBox(width: 8),
                      Text('Colleague: $colleagueName'),
                    ],
                  ),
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
                  Text(
                    hasFace ? 'Change owner face' : 'Add owner face',
                    style: textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    hasFace
                        ? 'Owner face is enrolled. Enter owner PIN to replace it.'
                        : 'No owner face enrolled yet. Enter owner PIN to add one.',
                    style: textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  pinField(faceOwnerPin, 'Owner approval PIN'),
                  if (faceMsg != null) ...[
                    Text(faceMsg!),
                    const SizedBox(height: 8),
                  ],
                  FilledButton.icon(
                    onPressed: busy ? null : updateOwnerFace,
                    icon: const Icon(Icons.camera_front_rounded),
                    label: Text(
                      hasFace ? 'Update owner face' : 'Add owner face',
                    ),
                  ),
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
                  Text('Change colleague deletion PIN',
                      style: textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  pinField(colleagueOld, 'Current colleague PIN'),
                  pinField(colleagueNew, 'New colleague PIN'),
                  pinField(colleagueRepeat, 'Repeat new colleague PIN'),
                  if (colleagueMsg != null) ...[
                    Text(colleagueMsg!),
                    const SizedBox(height: 8),
                  ],
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => changePin(
                              role: PinRole.colleague,
                              oldCtrl: colleagueOld,
                              newCtrl: colleagueNew,
                              repeatCtrl: colleagueRepeat,
                              setMessage: (m) =>
                                  setState(() => colleagueMsg = m),
                            ),
                    child: const Text('Update colleague PIN'),
                  ),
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
                  Text('Change owner approval PIN',
                      style: textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 12),
                  pinField(ownerOld, 'Current owner PIN'),
                  pinField(ownerNew, 'New owner PIN'),
                  pinField(ownerRepeat, 'Repeat new owner PIN'),
                  if (ownerMsg != null) ...[
                    Text(ownerMsg!),
                    const SizedBox(height: 8),
                  ],
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => changePin(
                              role: PinRole.owner,
                              oldCtrl: ownerOld,
                              newCtrl: ownerNew,
                              repeatCtrl: ownerRepeat,
                              setMessage: (m) => setState(() => ownerMsg = m),
                            ),
                    child: const Text('Update owner PIN'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Files and face embeddings stay on this phone only. '
            'Uninstalling FileGuard or clearing its data deletes all of them.',
            style: textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}
