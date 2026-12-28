import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import '../services/face_service.dart';
import '../services/history_service.dart';

enum FaceCaptureMode { enroll, verify }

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
  bool _sawEyesOpen = false;
  bool _sawEyesClosed = false;
  String? _fatalError;
  String _status = 'Position your face in the frame';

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
        final lockout = await _faceService.checkLockout();
        if (lockout != null) {
          if (mounted) {
            setState(() {
              _initializing = false;
              _fatalError = lockout;
            });
          }
          return;
        }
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
          minFaceSize: 0.2,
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
    } catch (_) {
      // Ignore transient frame errors while streaming.
    } finally {
      _processingFrame = false;
    }
  }

  void _resetBlink(String status) {
    _sawEyesOpen = false;
    _sawEyesClosed = false;
    _setStatus(status);
  }

  void _setStatus(String status) {
    if (mounted && _status != status) {
      setState(() => _status = status);
    }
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

      final result = await _faceService.verifyOwnerFace(tempFile);
      await _history.add(
        result.passed
            ? 'Face verification passed'
            : 'Face verification failed',
      );
      if (!mounted) return;
      if (result.passed) {
        Navigator.pop(context, true);
        return;
      }

      final lockout = await _faceService.checkLockout();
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
        _status = '${result.message} Blink to try again.';
      });
      await controller.startImageStream(_onFrame);
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() {
        _capturing = false;
        _sawEyesOpen = false;
        _sawEyesClosed = false;
        _status = '${e.message} Blink to try again.';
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

  @override
  Widget build(BuildContext context) {
    final title = widget.mode == FaceCaptureMode.enroll
        ? 'Enroll owner face'
        : 'Owner face check';

    return Scaffold(
      appBar: AppBar(title: Text(title)),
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
                                color: Theme.of(context).colorScheme.error,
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
                                : AspectRatio(
                                    aspectRatio:
                                        1 / _controller!.value.aspectRatio,
                                    child: CameraPreview(_controller!),
                                  ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                Icon(
                                  _capturing
                                      ? Icons.hourglass_top_rounded
                                      : Icons.face_retouching_natural_rounded,
                                  color: Theme.of(context).colorScheme.primary,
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
                      ],
                    ),
        ),
      ),
    );
  }
}
