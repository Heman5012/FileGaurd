import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

/// Cosine similarity threshold for MobileFaceNet L2-normalized embeddings.
/// Range is [-1.0, 1.0]; higher is stricter.
const double kFaceMatchThreshold = 0.72;

class FaceVerificationResult {
  const FaceVerificationResult({
    required this.passed,
    required this.message,
    this.similarity,
  });

  final bool passed;
  final String message;
  final double? similarity;
}

/// On-device face detection, MobileFaceNet embedding extraction,
/// secure embedding storage, and 5-failure lockout.
class FaceService {
  static const _storage = FlutterSecureStorage();
  static const _embeddingKey = 'owner_face_embedding';
  static const _triesKey = 'face_tries';
  static const _untilKey = 'face_until';
  static const _maxTries = 5;
  static const _lockDuration = Duration(minutes: 5);
  static const _modelAsset = 'assets/models/mobilefacenet.tflite';

  Future<bool> hasFace() async =>
      await _storage.read(key: _embeddingKey) != null;

  Future<String?> checkLockout() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final until = int.parse(await _storage.read(key: _untilKey) ?? '0');
    if (now < until) {
      return 'Face verification locked. Try again in '
          '${((until - now) / 60000).ceil()} min.';
    }
    return null;
  }

  Future<void> saveEmbedding(List<double> embedding) async {
    await _storage.write(key: _embeddingKey, value: jsonEncode(embedding));
    await _storage.write(key: _triesKey, value: '0');
    await _storage.write(key: _untilKey, value: '0');
  }

  Future<List<double>?> _loadEmbedding() async {
    final raw = await _storage.read(key: _embeddingKey);
    if (raw == null) return null;
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded.map((e) => (e as num).toDouble()).toList();
  }

  /// Extracts a normalized MobileFaceNet embedding from [imageFile].
  /// Throws [FormatException] if zero or multiple faces are found, or if the
  /// face is not clear. Always deletes [imageFile] in the caller's finally.
  Future<List<double>> extractEmbedding(File imageFile) async {
    final detector = FaceDetector(
      options: FaceDetectorOptions(
        enableClassification: true,
        performanceMode: FaceDetectorMode.accurate,
        minFaceSize: 0.15,
      ),
    );
    Interpreter? interpreter;
    try {
      final inputImage = InputImage.fromFile(imageFile);
      final faces = await detector.processImage(inputImage);
      if (faces.isEmpty) {
        throw const FormatException('No face detected. Look at the camera.');
      }
      if (faces.length > 1) {
        throw const FormatException(
          'Multiple faces detected. Only one person is allowed.',
        );
      }
      final face = faces.first;
      final yaw = (face.headEulerAngleY ?? 0).abs();
      final roll = (face.headEulerAngleZ ?? 0).abs();
      if (yaw > 25 || roll > 25) {
        throw const FormatException(
          'Please look straight at the camera with your face clearly visible.',
        );
      }

      final bytes = await imageFile.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        throw const FormatException('Could not read captured image.');
      }
      final oriented = img.bakeOrientation(decoded);
      final cropped = _cropFace(oriented, face.boundingBox);

      interpreter = await Interpreter.fromAsset(_modelAsset);
      final inputShape = interpreter.getInputTensor(0).shape;
      final batchSize = inputShape[0];
      final height = inputShape[1];
      final width = inputShape[2];
      final resized = img.copyResize(cropped, width: width, height: height);

      List<List<List<double>>> toTensor(img.Image image) => List.generate(
        height,
        (y) => List.generate(width, (x) {
          final pixel = image.getPixel(x, y);
          return [
            (pixel.r - 127.5) / 128.0,
            (pixel.g - 127.5) / 128.0,
            (pixel.b - 127.5) / 128.0,
          ];
        }),
      );

      final normalTensor = toTensor(resized);
      final flippedTensor = batchSize > 1
          ? toTensor(img.flipHorizontal(resized.clone()))
          : null;
      final input = List.generate(
        batchSize,
        (i) => i == 1 && flippedTensor != null ? flippedTensor : normalTensor,
      );

      final outputShape = interpreter.getOutputTensor(0).shape;
      final outputBatch = outputShape[0];
      final embeddingSize = outputShape.last;
      final output = List.generate(
        outputBatch,
        (_) => List<double>.filled(embeddingSize, 0),
      );

      interpreter.run(input, output);
      final averaged = List<double>.filled(embeddingSize, 0);
      final count = min(batchSize, outputBatch);
      for (var i = 0; i < count; i++) {
        for (var j = 0; j < embeddingSize; j++) {
          averaged[j] += output[i][j] / count;
        }
      }
      return _l2Normalize(averaged);
    } finally {
      await detector.close();
      interpreter?.close();
    }
  }

  /// Verifies [imageFile] against the stored owner embedding.
  /// Tracks 5-failure 5-minute lockout.
  Future<FaceVerificationResult> verifyOwnerFace(File imageFile) async {
    final lockout = await checkLockout();
    if (lockout != null) {
      return FaceVerificationResult(passed: false, message: lockout);
    }

    final stored = await _loadEmbedding();
    if (stored == null) {
      return const FaceVerificationResult(
        passed: false,
        message: 'No owner face enrolled. Add one in Settings first.',
      );
    }

    try {
      final live = await extractEmbedding(imageFile);
      final sim = _cosineSimilarity(stored, live);
      if (sim >= kFaceMatchThreshold) {
        await _storage.write(key: _triesKey, value: '0');
        return FaceVerificationResult(
          passed: true,
          similarity: sim,
          message: 'Owner face verified.',
        );
      }

      final now = DateTime.now().millisecondsSinceEpoch;
      final tries = int.parse(await _storage.read(key: _triesKey) ?? '0') + 1;
      if (tries >= _maxTries) {
        await _storage.write(key: _triesKey, value: '0');
        await _storage.write(
          key: _untilKey,
          value: '${now + _lockDuration.inMilliseconds}',
        );
        return FaceVerificationResult(
          passed: false,
          similarity: sim,
          message: 'Face did not match. Too many failures — locked for 5 minutes.',
        );
      }
      await _storage.write(key: _triesKey, value: '$tries');
      return FaceVerificationResult(
        passed: false,
        similarity: sim,
        message:
            'Face did not match. ${_maxTries - tries} tries left.',
      );
    } on FormatException catch (e) {
      return FaceVerificationResult(passed: false, message: e.message);
    } catch (e) {
      return FaceVerificationResult(
        passed: false,
        message: 'Face verification error: $e',
      );
    }
  }

  img.Image _cropFace(img.Image source, Rect box) {
    final padX = box.width * 0.15;
    final padY = box.height * 0.15;
    final left = max(0, (box.left - padX).floor());
    final top = max(0, (box.top - padY).floor());
    final right = min(source.width, (box.right + padX).ceil());
    final bottom = min(source.height, (box.bottom + padY).ceil());
    final w = max(1, right - left);
    final h = max(1, bottom - top);
    return img.copyCrop(source, x: left, y: top, width: w, height: h);
  }

  List<double> _l2Normalize(List<double> vector) {
    var sumSq = 0.0;
    for (final v in vector) {
      sumSq += v * v;
    }
    final norm = sqrt(sumSq);
    if (norm == 0) return vector;
    return vector.map((v) => v / norm).toList();
  }

  double _cosineSimilarity(List<double> a, List<double> b) {
    final len = min(a.length, b.length);
    var dot = 0.0;
    for (var i = 0; i < len; i++) {
      dot += a[i] * b[i];
    }
    return dot;
  }
}
