import 'dart:io';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/face_service.dart';
import '../services/history_service.dart';
import '../services/vault_service.dart';
import 'browse_screens.dart';
import 'face_screen.dart';
import 'start_screens.dart';

enum _DeleteStep { ownerPin, deleteFace }

class DeleteScreen extends StatefulWidget {
  const DeleteScreen({super.key, required this.item});
  final FileSystemEntity item;

  @override
  State<DeleteScreen> createState() => _DeleteScreenState();
}

class _DeleteScreenState extends State<DeleteScreen> {
  final ownerPin = TextEditingController();
  _DeleteStep step = _DeleteStep.ownerPin;
  String? error;
  bool busy = false;

  @override
  void dispose() {
    ownerPin.dispose();
    super.dispose();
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
    final hasDeleteFace = await FaceService().hasDeleteFace();
    if (!mounted) return;
    if (!hasDeleteFace) {
      await history.add(
        'Delete refused (no delete confirmation image) for $name',
      );
      setState(() {
        error = 'No delete confirmation image is set. Add one in Settings '
            '(requires owner PIN) before deleting.';
        busy = false;
      });
      return;
    }
    setState(() {
      step = _DeleteStep.deleteFace;
      busy = false;
    });
  }

  Future<void> verifyDeleteFaceAndDelete() async {
    setState(() {
      error = null;
      busy = true;
    });
    final name = nameOf(widget.item);
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            const FaceCaptureScreen(mode: FaceCaptureMode.verifyDelete),
      ),
    );
    if (!mounted) return;
    if (ok != true) {
      await history.add('Delete refused (confirmation image) for $name');
      if (mounted) {
        setState(() {
          error = 'Delete confirmation selfie did not match.';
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
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (done) ...[
              Icon(Icons.check_circle, size: 14, color: fg),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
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
                '1. Owner PIN',
                step == _DeleteStep.ownerPin,
                step.index > _DeleteStep.ownerPin.index,
              ),
              const SizedBox(width: 8),
              _stepChip(
                '2. Confirmation selfie',
                step == _DeleteStep.deleteFace,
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
                    'Both checks must pass: Owner PIN, then a live 2-person selfie '
                    '(both people blinking) matching both saved faces.',
                    style: textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          if (step == _DeleteStep.ownerPin) ...[
            Text(
              'Step 1: Owner PIN',
              style:
                  textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            pinField(ownerPin, 'Owner PIN'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : verifyOwnerPin,
              child: Text(busy ? 'Checking...' : 'Verify owner PIN'),
            ),
          ] else ...[
            Text(
              'Step 2: Delete confirmation selfie',
              style:
                  textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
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
                      'Both people must appear in the front camera and blink '
                      'to permanently delete.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.error,
                        foregroundColor: Theme.of(context).colorScheme.onError,
                      ),
                      onPressed: busy ? null : verifyDeleteFaceAndDelete,
                      icon: const Icon(Icons.camera_front_rounded),
                      label: Text(
                        busy ? 'Checking...' : 'Verify selfie & delete',
                      ),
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
  final ownerOld = TextEditingController();
  final ownerNew = TextEditingController();
  final ownerRepeat = TextEditingController();
  final faceOwnerPin = TextEditingController();
  final deleteFaceOwnerPin = TextEditingController();

  String ownerName = '';
  bool hasFace = false;
  bool hasDeleteFace = false;
  String? ownerMsg;
  String? faceMsg;
  String? deleteFaceMsg;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    for (final c in [
      ownerOld,
      ownerNew,
      ownerRepeat,
      faceOwnerPin,
      deleteFaceOwnerPin,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    final auth = AuthService();
    final o = await auth.ownerName();
    final face = await FaceService().hasFace();
    final delFace = await FaceService().hasDeleteFace();
    if (mounted) {
      setState(() {
        ownerName = o;
        hasFace = face;
        hasDeleteFace = delFace;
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

  Future<void> updateDeleteConfirmationImage() async {
    setState(() {
      busy = true;
      deleteFaceMsg = null;
    });
    final problem = await AuthService()
        .checkPin(PinRole.owner, deleteFaceOwnerPin.text);
    deleteFaceOwnerPin.clear();
    if (!mounted) return;
    if (problem != null) {
      setState(() {
        busy = false;
        deleteFaceMsg = problem;
      });
      return;
    }

    if (hasDeleteFace) {
      final matched = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              const FaceCaptureScreen(mode: FaceCaptureMode.verifyDelete),
        ),
      );
      if (!mounted) return;
      if (matched != true) {
        await history.add('Change delete confirmation image refused');
        if (mounted) {
          setState(() {
            busy = false;
            deleteFaceMsg = 'Current delete confirmation selfie did not match.';
          });
        }
        return;
      }
    }

    final enrolled = await enrollDeleteConfirmationImage(context);
    if (!mounted) return;
    if (enrolled) {
      await history.add(
        hasDeleteFace
            ? 'Delete confirmation image updated'
            : 'Delete confirmation image added',
      );
      await load();
      if (mounted) {
        setState(() {
          busy = false;
          deleteFaceMsg = 'Delete confirmation image saved.';
        });
      }
    } else {
      setState(() {
        busy = false;
        deleteFaceMsg = 'Delete confirmation image not changed.';
      });
    }
  }

  Future<void> changeOwnerPin() async {
    if (ownerNew.text.length != 6 || ownerNew.text != ownerRepeat.text) {
      setState(() => ownerMsg = 'Enter the same new 6 digits twice.');
      return;
    }
    setState(() => busy = true);
    final auth = AuthService();
    var result = await auth.checkPin(PinRole.owner, ownerOld.text);
    if (!mounted) return;
    if (result == null) {
      await auth.setPin(PinRole.owner, ownerNew.text);
      await history.add('Owner PIN changed');
      result = 'PIN changed.';
    }
    if (!mounted) return;
    for (final c in [ownerOld, ownerNew, ownerRepeat]) {
      c.clear();
    }
    setState(() {
      busy = false;
      ownerMsg = result;
    });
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
              child: Row(
                children: [
                  const Icon(Icons.person_outline, size: 22),
                  const SizedBox(width: 10),
                  Text(
                    'Owner: $ownerName',
                    style: textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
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
                  pinField(faceOwnerPin, 'Owner PIN'),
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
                  Text(
                    hasDeleteFace
                        ? 'Change delete confirmation image'
                        : 'Add delete confirmation image',
                    style: textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    hasDeleteFace
                        ? 'Enter owner PIN and match the current 2-person '
                            'confirmation image to replace it.'
                        : 'Required before deleting files (2 people). Enter owner PIN to add one.',
                    style: textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  pinField(deleteFaceOwnerPin, 'Owner PIN'),
                  if (deleteFaceMsg != null) ...[
                    Text(deleteFaceMsg!),
                    const SizedBox(height: 8),
                  ],
                  FilledButton.icon(
                    onPressed: busy ? null : updateDeleteConfirmationImage,
                    icon: const Icon(Icons.face_retouching_natural_rounded),
                    label: Text(
                      hasDeleteFace
                          ? 'Update confirmation image'
                          : 'Add confirmation image',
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
                  Text(
                    'Change owner PIN',
                    style: textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  pinField(ownerOld, 'Current owner PIN'),
                  pinField(ownerNew, 'New owner PIN'),
                  pinField(ownerRepeat, 'Repeat new owner PIN'),
                  if (ownerMsg != null) ...[
                    Text(ownerMsg!),
                    const SizedBox(height: 8),
                  ],
                  FilledButton(
                    onPressed: busy ? null : changeOwnerPin,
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
