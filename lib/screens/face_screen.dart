import 'dart:io';

import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../main.dart';
import '../services/face_service.dart';
import '../services/history_service.dart';

enum FaceCaptureMode { enroll, verify, enrollDelete, verifyDelete }

/// Lets the user save a 2-person delete confirmation image by uploading a photo
/// or taking one with the front camera. Saves only embeddings and head angles.
Future<bool> enrollDeleteConfirmationImage(BuildContext context) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('2-person delete confirmation'),
      content: const Text(
        'Upload a clear photo with exactly 2 people, or take one now. '
        'FileGuard saves only both face embeddings, never the photo.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        OutlinedButton.icon(
          onPressed: () => Navigator.pop(ctx, 'upload'),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Upload photo'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(ctx, 'camera'),
          icon: const Icon(Icons.camera_front_rounded),
          label: const Text('Take photo'),
        ),
      ],
    ),
  );

  if (choice == null || !context.mounted) return false;

  if (choice == 'camera') {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            const FaceCaptureScreen(mode: FaceCaptureMode.enrollDelete),
      ),
    );
    return ok == true;
  }

  // Upload photo via system picker (keep app unlocked while picker is open).
  PlatformFile? picked;
  pickingFiles = true;
  try {
    picked = await FilePicker.pickFile(type: FileType.image);
  } finally {
    pickingFiles = false;
  }
  if (picked == null || !context.mounted) {
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {}
    return false;
  }

  final pickedPath = picked.path;
  if (pickedPath == null || pickedPath.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Selected image file is missing.')),
      );
    }
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {}
    return false;
  }

  final file = File(pickedPath);
  try {
    final embeddings = await FaceService().extractTwoFacesEmbeddings(
      file,
      sourceLabel: 'saved_image',
    );
    await FaceService().saveDeleteFaces(embeddings);
    await HistoryService().add('2-person delete confirmation image saved');
    return true;
  } on FormatException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message)),
      );
    }
    return false;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not process photo: $e')),
      );
    }
    return false;
  } finally {
    try {
      await FilePicker.clearTemporaryFiles();
    } catch (_) {}
  }
}

class FaceCaptureScreen extends StatefulWidget {
  const FaceCaptureScreen({super.key, required this.mode});

  final FaceCaptureMode mode;

  @override
  State<FaceCaptureScreen> createState() => _FaceCaptureScreenState();
}

class _FaceCaptureScreenState extends State<FaceCaptureScreen> {
  final _faceService = FaceService();
  final _history = HistoryService();

  CameraController? _controller;
  FaceDetector? _streamDetector;

  bool _initializing = true;
  bool _processingFrame = false;
  bool _capturing = false;

  // Single-face blink state (owner enroll/verify)
  bool _sawEyesOpen = false;
  bool _sawEyesClosed = false;

  // Two-face state (delete enroll/verify)
  int _detectedCount = 0;
  bool _leftTooFar = false;
  bool _rightTooFar = false;
  final List<bool> _sawOpen = [false, false];
  final List<bool> _sawClosed = [false, false];
  final List<bool> _blinked = [false, false];

  String? _fatalError;
  String _status = 'Position your face in the frame';

  bool get _isDeleteVerify => widget.mode == FaceCaptureMode.verifyDelete;
  bool get _isDeleteEnroll => widget.mode == FaceCaptureMode.enrollDelete;
  bool get _isTwoFaceMode => _isDeleteVerify || _isDeleteEnroll;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _controller?.dispose();
    _streamDetector?.close();
    super.dispose();
  }

  Future<void> _init() async {
    try {
      if (widget.mode == FaceCaptureMode.verify) {
        final lockout = await _faceService.checkLockout(isDelete: false);
        if (lockout != null) {
          if (mounted) {
            setState(() {
              _initializing = false;
              _fatalError = lockout;
            });
          }
          return;
        }
      } else if (_isDeleteVerify) {
        final lockout = await _faceService.checkLockout(isDelete: true);
        if (lockout != null) {
          if (mounted) {
            setState(() {
              _initializing = false;
              _fatalError = lockout;
            });
          }
          return;
        }
        final saved = await _faceService.getDeleteFaces();
        if (saved == null || saved.length != 2) {
          if (mounted) {
            setState(() {
              _initializing = false;
              _fatalError =
                  'No 2-person delete confirmation image set. Add one in Settings.';
            });
          }
          return;
        }
        _status = 'Fit both faces inside the guides';
      } else if (_isDeleteEnroll) {
        _status = 'Fit both faces inside the guides, then tap Capture';
      }

      final cameras = await availableCameras();
      final front = cameras.where(
        (c) => c.lensDirection == CameraLensDirection.front,
      );
      if (front.isEmpty) {
        throw StateError('No front camera found on this device.');
      }

      final controller = CameraController(
        front.first,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.nv21,
      );
      await controller.initialize();

      _streamDetector = FaceDetector(
        options: FaceDetectorOptions(
          enableClassification: true,
          performanceMode: FaceDetectorMode.fast,
          minFaceSize: _isTwoFaceMode ? 0.12 : 0.2,
        ),
      );

      _controller = controller;
      if (!mounted) return;
      setState(() => _initializing = false);
      await controller.startImageStream(_onFrame);
    } catch (e) {
      if (mounted) {
        setState(() {
          _initializing = false;
          _fatalError = 'Camera error: $e';
        });
      }
    }
  }

  InputImage? _toInputImage(CameraImage image, CameraDescription camera) {
    final rotation = InputImageRotationValue.fromRawValue(
      camera.sensorOrientation,
    );
    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (rotation == null || format == null || image.planes.isEmpty) {
      return null;
    }
    final allBytes = WriteBuffer();
    for (final plane in image.planes) {
      allBytes.putUint8List(plane.bytes);
    }
    return InputImage.fromBytes(
      bytes: allBytes.done().buffer.asUint8List(),
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes.first.bytesPerRow,
      ),
    );
  }

  Future<void> _onFrame(CameraImage image) async {
    if (_processingFrame || _capturing || !mounted) return;
    final controller = _controller;
    final detector = _streamDetector;
    if (controller == null || detector == null) return;

    _processingFrame = true;
    try {
      final inputImage = _toInputImage(image, controller.description);
      if (inputImage == null) return;

      final faces = await detector.processImage(inputImage);
      if (!mounted || _capturing) return;

      if (_isTwoFaceMode) {
        final rotation = inputImage.metadata?.rotation;
        final rotatedWidth = (rotation == InputImageRotation.rotation90deg ||
                rotation == InputImageRotation.rotation270deg)
            ? image.height.toDouble()
            : image.width.toDouble();
        await _handleTwoFaceFrame(faces, controller, rotatedWidth);
      } else {
        await _handleSingleFaceFrame(faces, controller);
      }
    } catch (_) {
      // Ignore transient frame errors while streaming.
    } finally {
      _processingFrame = false;
    }
  }

  Future<void> _handleSingleFaceFrame(
    List<Face> faces,
    CameraController controller,
  ) async {
    if (faces.isEmpty) {
      _resetBlink('No face detected. Look at the camera.');
      return;
    }
    if (faces.length > 1) {
      _resetBlink('Multiple faces detected. Only one person allowed.');
      return;
    }

    final face = faces.first;
    final left = face.leftEyeOpenProbability;
    final right = face.rightEyeOpenProbability;
    if (left == null || right == null) {
      _setStatus('Keep your face clearly visible');
      return;
    }

    if (left > 0.55 && right > 0.55) {
      if (_sawEyesClosed) {
        _capturing = true;
        _setStatus('Blink detected! Verifying...');
        await controller.stopImageStream();
        await _captureAndEvaluate();
        return;
      }
      _sawEyesOpen = true;
      _setStatus('Blink once to capture');
    } else if (_sawEyesOpen && left < 0.25 && right < 0.25) {
      _sawEyesClosed = true;
      _setStatus('Open your eyes...');
    }
  }

  Future<void> _handleTwoFaceFrame(
    List<Face> faces,
    CameraController controller,
    double rotatedWidth,
  ) async {
    if (_detectedCount != faces.length && mounted) {
      setState(() => _detectedCount = faces.length);
    }

    if (faces.isEmpty) {
      _setTwoDistanceFlags(false, false);
      _resetTwoBlinks('No faces detected. Both people must be in the frame.');
      return;
    }
    if (faces.length == 1) {
      _setTwoDistanceFlags(false, false);
      _resetTwoBlinks('Only 1 face detected. Both people must be visible.');
      return;
    }
    if (faces.length > 2) {
      _setTwoDistanceFlags(false, false);
      _resetTwoBlinks('${faces.length} faces detected. Only 2 people allowed.');
      return;
    }

    faces.sort((a, b) => a.boundingBox.left.compareTo(b.boundingBox.left));
    final leftRatio =
        rotatedWidth > 0 ? faces[0].boundingBox.width / rotatedWidth : 0.0;
    final rightRatio =
        rotatedWidth > 0 ? faces[1].boundingBox.width / rotatedWidth : 0.0;
    final leftTooFar = leftRatio < kMinTwoFaceWidthRatio;
    final rightTooFar = rightRatio < kMinTwoFaceWidthRatio;
    _setTwoDistanceFlags(leftTooFar, rightTooFar);

    if (leftTooFar && rightTooFar) {
      _resetTwoBlinks('Both people are too far away. Move closer.');
      return;
    }
    if (leftTooFar) {
      _resetTwoBlinks('Left person (Person 1) is too far away. Move closer.');
      return;
    }
    if (rightTooFar) {
      _resetTwoBlinks('Right person (Person 2) is too far away. Move closer.');
      return;
    }

    if (_isDeleteEnroll) {
      _setStatus('2 faces ready. Tap Capture when ready.');
      return;
    }

    // _isDeleteVerify: check independent blinks for both people.
    for (var i = 0; i < 2; i++) {
      final left = faces[i].leftEyeOpenProbability;
      final right = faces[i].rightEyeOpenProbability;
      if (left == null || right == null) continue;
      if (left > 0.55 && right > 0.55) {
        if (_sawClosed[i]) {
          _blinked[i] = true;
        } else {
          _sawOpen[i] = true;
        }
      } else if (_sawOpen[i] && left < 0.25 && right < 0.25) {
        _sawClosed[i] = true;
      }
    }

    if (_blinked[0] && _blinked[1]) {
      _capturing = true;
      _setStatus('Both blinked! Verifying faces...');
      await controller.stopImageStream();
      await _captureAndEvaluate();
      return;
    }

    if (!_blinked[0] && !_blinked[1]) {
      _setStatus('Both faces ready! Both people blink to verify');
    } else if (!_blinked[0]) {
      _setStatus('Right person blinked. Left person, blink now');
    } else {
      _setStatus('Left person blinked. Right person, blink now');
    }
  }

  void _resetBlink(String status) {
    _sawEyesOpen = false;
    _sawEyesClosed = false;
    _setStatus(status);
  }

  void _setTwoDistanceFlags(bool leftTooFar, bool rightTooFar) {
    if ((_leftTooFar != leftTooFar || _rightTooFar != rightTooFar) && mounted) {
      setState(() {
        _leftTooFar = leftTooFar;
        _rightTooFar = rightTooFar;
      });
    }
  }

  void _resetTwoBlinks(String status) {
    for (var i = 0; i < 2; i++) {
      _sawOpen[i] = false;
      _sawClosed[i] = false;
      _blinked[i] = false;
    }
    _setStatus(status);
  }

  void _setStatus(String status) {
    if (mounted && _status != status) {
      setState(() => _status = status);
    }
  }

  Future<void> _manualCaptureForTwoEnroll() async {
    final controller = _controller;
    if (controller == null || _capturing) return;
    setState(() {
      _capturing = true;
      _status = 'Checking 2 faces...';
    });
    await controller.stopImageStream();
    await _captureAndEvaluate();
  }

  Future<void> _captureAndEvaluate() async {
    final controller = _controller;
    if (controller == null) return;

    File? tempFile;
    try {
      final shot = await controller.takePicture();
      tempFile = File(shot.path);

      if (widget.mode == FaceCaptureMode.enroll) {
        final embedding = await _faceService.extractEmbedding(tempFile);
        await _faceService.saveEmbedding(embedding);
        await _history.add('Owner face enrolled');
        if (mounted) Navigator.pop(context, true);
        return;
      }

      if (_isDeleteEnroll) {
        final embeddings = await _faceService.extractTwoFacesEmbeddings(
          tempFile,
          sourceLabel: 'saved_image_camera',
        );
        await _faceService.saveDeleteFaces(embeddings);
        await _history.add('2-person delete confirmation image saved');
        if (mounted) Navigator.pop(context, true);
        return;
      }

      final result = _isDeleteVerify
          ? await _faceService.verifyDeleteFace(tempFile)
          : await _faceService.verifyOwnerFace(tempFile);
      await _history.add(
        _isDeleteVerify
            ? (result.passed
                ? 'Delete confirmation (2 faces) passed'
                : 'Delete confirmation failed: ${result.message}')
            : (result.passed
                ? 'Owner face verification passed'
                : 'Owner face verification failed'),
      );
      if (!mounted) return;
      if (result.passed) {
        Navigator.pop(context, true);
        return;
      }

      final lockout = await _faceService.checkLockout(
        isDelete: _isDeleteVerify,
      );
      if (!mounted) return;
      if (lockout != null) {
        setState(() {
          _fatalError = lockout;
          _capturing = false;
        });
        return;
      }

      setState(() {
        _capturing = false;
        _sawEyesOpen = false;
        _sawEyesClosed = false;
        for (var i = 0; i < 2; i++) {
          _sawOpen[i] = false;
          _sawClosed[i] = false;
          _blinked[i] = false;
        }
        _status = '${result.message} Try again.';
      });
      await controller.startImageStream(_onFrame);
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() {
        _capturing = false;
        _sawEyesOpen = false;
        _sawEyesClosed = false;
        for (var i = 0; i < 2; i++) {
          _sawOpen[i] = false;
          _sawClosed[i] = false;
          _blinked[i] = false;
        }
        _status = e.message;
      });
      await controller.startImageStream(_onFrame);
    } catch (e) {
      if (mounted) {
        setState(() {
          _capturing = false;
          _fatalError = 'Face check failed: $e';
        });
      }
    } finally {
      if (tempFile != null && await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  String _titleText() {
    switch (widget.mode) {
      case FaceCaptureMode.enroll:
        return 'Enroll owner face';
      case FaceCaptureMode.verify:
        return 'Owner face check';
      case FaceCaptureMode.enrollDelete:
        return 'Save 2-person image';
      case FaceCaptureMode.verifyDelete:
        return '2-person delete check';
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(_titleText())),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: _initializing
              ? const Center(child: CircularProgressIndicator())
              : _fatalError != null
                  ? Center(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                size: 48,
                                color: scheme.error,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                _fatalError!,
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 20),
                              FilledButton(
                                onPressed: () => Navigator.pop(context, false),
                                child: const Text('Back'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: _controller == null
                                ? const SizedBox.shrink()
                                : Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      AspectRatio(
                                        aspectRatio: 1 /
                                            _controller!.value.aspectRatio,
                                        child: CameraPreview(_controller!),
                                      ),
                                      if (_isTwoFaceMode)
                                        Positioned.fill(
                                          child: _TwoFaceGuideOverlay(
                                            detectedCount: _detectedCount,
                                            leftTooFar: _leftTooFar,
                                            rightTooFar: _rightTooFar,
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
                            child: Row(
                              children: [
                                Icon(
                                  _capturing
                                      ? Icons.hourglass_top_rounded
                                      : _isTwoFaceMode
                                          ? Icons.group_outlined
                                          : Icons.face_retouching_natural_rounded,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _status,
                                    style:
                                        Theme.of(context).textTheme.bodyLarge,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_isDeleteEnroll) ...[
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: (_capturing || _detectedCount != 2)
                                  ? null
                                  : _manualCaptureForTwoEnroll,
                              icon: const Icon(Icons.camera_front_rounded),
                              label: const Text('Capture 2-person photo'),
                            ),
                          ),
                        ],
                      ],
                    ),
        ),
      ),
    );
  }
}

class _TwoFaceGuideOverlay extends StatelessWidget {
  const _TwoFaceGuideOverlay({
    required this.detectedCount,
    required this.leftTooFar,
    required this.rightTooFar,
  });

  final int detectedCount;
  final bool leftTooFar;
  final bool rightTooFar;

  @override
  Widget build(BuildContext context) {
    final twoFound = detectedCount == 2;

    Widget guideBox(String label, bool tooFar) {
      final borderColor = !twoFound
          ? Colors.white70
          : tooFar
              ? Colors.amberAccent
              : Colors.greenAccent;
      final text = tooFar ? '$label • Move closer' : label;
      return Expanded(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 36),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: borderColor, width: 2.5),
          ),
          alignment: Alignment.bottomCenter,
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black54,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: tooFar ? Colors.amberAccent : Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        guideBox('Person 1', leftTooFar),
        guideBox('Person 2', rightTooFar),
      ],
    );
  }
}
