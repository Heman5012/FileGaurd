import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

/// Cosine similarity threshold for MobileFaceNet L2-normalized embeddings.
/// Range is [-1.0, 1.0]; higher is stricter.
const double kFaceMatchThreshold = 0.72;

/// Minimum face width relative to upright image width for 2-person checks.
const double kMinTwoFaceWidthRatio = 0.18;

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

/// On-device face detection, eye-based alignment, MobileFaceNet embedding
/// extraction, secure embedding storage, and 5-failure lockout.
class FaceService {
  static const _storage = FlutterSecureStorage();
  static const _ownerEmbeddingKey = 'owner_face_embedding';
  static const _ownerTriesKey = 'face_tries';
  static const _ownerUntilKey = 'face_until';

  static const _deleteFacesKey = 'delete_faces_v2';
  static const _deleteAlignedKey = 'delete_faces_aligned_v1';
  static const _deleteTriesKey = 'delete_face_tries';
  static const _deleteUntilKey = 'delete_face_until';

  static const _maxTries = 5;
  static const _lockDuration = Duration(minutes: 5);
  static const _modelAsset = 'assets/models/mobilefacenet.tflite';
  static const _imageChannel = MethodChannel('com.example.fileguard/image_convert');

  Future<bool> hasFace() async =>
      await _storage.read(key: _ownerEmbeddingKey) != null;

  Future<bool> hasDeleteFace() async =>
      await _storage.read(key: _deleteFacesKey) != null;

  Future<bool> needsDeleteFaceReenroll() async {
    final has = await hasDeleteFace();
    if (!has) return false;
    return await _storage.read(key: _deleteAlignedKey) != 'true';
  }

  Future<String?> checkLockout({bool isDelete = false}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final untilKey = isDelete ? _deleteUntilKey : _ownerUntilKey;
    final until = int.parse(await _storage.read(key: untilKey) ?? '0');
    if (now < until) {
      final who = isDelete ? 'Delete confirmation' : 'Owner face';
      return '$who verification locked. Try again in '
          '${((until - now) / 60000).ceil()} min.';
    }
    return null;
  }

  Future<void> saveEmbedding(List<double> embedding) async {
    await _storage.write(
      key: _ownerEmbeddingKey,
      value: jsonEncode(embedding),
    );
    await _storage.write(key: _ownerTriesKey, value: '0');
    await _storage.write(key: _ownerUntilKey, value: '0');
  }

  Future<void> saveDeleteFaces(List<List<double>> embeddings) async {
    if (embeddings.length != 2) {
      throw const FormatException('Exactly 2 faces are required.');
    }
    await _storage.write(
      key: _deleteFacesKey,
      value: jsonEncode(embeddings),
    );
    await _storage.write(key: _deleteAlignedKey, value: 'true');
    await _storage.write(key: _deleteTriesKey, value: '0');
    await _storage.write(key: _deleteUntilKey, value: '0');
  }

  /// Reads saved delete embeddings. Supports both the new embedding-only list
  /// format and legacy `{embedding, angles}` maps so existing faces keep working.
  Future<List<List<double>>?> getDeleteFaces() async {
    final raw = await _storage.read(key: _deleteFacesKey);
    if (raw == null) return null;
    final decoded = jsonDecode(raw) as List<dynamic>;
    if (decoded.length != 2) return null;
    return decoded.map((item) {
      if (item is Map<String, dynamic>) {
        final emb = item['embedding'] as List<dynamic>;
        return emb.map((e) => (e as num).toDouble()).toList();
      }
      final emb = item as List<dynamic>;
      return emb.map((e) => (e as num).toDouble()).toList();
    }).toList();
  }

  Future<List<double>?> _loadEmbedding(String key) async {
    final raw = await _storage.read(key: key);
    if (raw == null) return null;
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded.map((e) => (e as num).toDouble()).toList();
  }

  Future<File> _convertToUprightJpeg(File imageFile) async {
    final path = imageFile.path;
    final dot = path.lastIndexOf('.');
    final ext = dot > 0 ? path.substring(dot + 1).toLowerCase() : '';
    final exists = await imageFile.exists();
    final size = exists ? await imageFile.length() : -1;

    if (!exists || size <= 0) {
      debugPrint(
        'FileGuardImage: missing/empty file path=$path ext=$ext size=$size',
      );
      throw const FormatException('Selected image file is missing or empty.');
    }

    if (!Platform.isAndroid) return imageFile;

    try {
      final convertedPath = await _imageChannel.invokeMethod<String>(
        'convertToUprightJpeg',
        {'path': path},
      );
      if (convertedPath == null || convertedPath.isEmpty) {
        throw const FormatException('Could not convert image to JPEG.');
      }
      return File(convertedPath);
    } on MissingPluginException {
      return imageFile;
    } on PlatformException catch (e) {
      debugPrint(
        'FileGuardImage: conversion failed path=$path ext=$ext size=$size '
        'code=${e.code} message=${e.message}',
      );
      throw FormatException(e.message ?? 'Could not read image.');
    } catch (e) {
      debugPrint(
        'FileGuardImage: unexpected conversion error path=$path ext=$ext '
        'size=$size error=$e',
      );
      throw FormatException('Could not read image: $e');
    }
  }

  /// Extracts a normalized MobileFaceNet embedding from a single face in [imageFile].
  /// Aligns the face by eye positions before embedding.
  Future<List<double>> extractEmbedding(File imageFile) async {
    final detector = FaceDetector(
      options: FaceDetectorOptions(
        enableClassification: true,
        enableLandmarks: true,
        performanceMode: FaceDetectorMode.accurate,
        minFaceSize: 0.15,
      ),
    );
    Interpreter? interpreter;
    File? convertedFile;
    try {
      convertedFile = await _convertToUprightJpeg(imageFile);
      final inputImage = InputImage.fromFile(convertedFile);
      final faces = await detector.processImage(inputImage);
      if (faces.isEmpty) {
        throw const FormatException('No face detected. Use a clear photo.');
      }
      if (faces.length > 1) {
        throw const FormatException(
          'Multiple faces detected. Only one person is allowed.',
        );
      }
      final face = faces.first;
      if (face.boundingBox.width < 48 || face.boundingBox.height < 48) {
        throw const FormatException(
          'Face is too small or unclear. Use a closer, well-lit photo.',
        );
      }

      final bytes = await convertedFile.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        throw const FormatException('Could not read converted JPEG image.');
      }

      interpreter = await Interpreter.fromAsset(_modelAsset);
      final cropped = _cropAndAlignFace(decoded, face);
      return _runEmbedding(interpreter, cropped);
    } finally {
      await detector.close();
      interpreter?.close();
      if (convertedFile != null &&
          convertedFile.path != imageFile.path &&
          await convertedFile.exists()) {
        try {
          await convertedFile.delete();
        } catch (_) {}
      }
    }
  }

  /// Extracts eye-aligned embeddings for exactly 2 faces in [imageFile],
  /// sorted left-to-right.
  Future<List<List<double>>> extractTwoFacesEmbeddings(
    File imageFile, {
    String sourceLabel = 'image',
  }) async {
    final detector = FaceDetector(
      options: FaceDetectorOptions(
        enableClassification: true,
        enableLandmarks: true,
        performanceMode: FaceDetectorMode.accurate,
        minFaceSize: 0.12,
      ),
    );
    Interpreter? interpreter;
    File? convertedFile;
    try {
      convertedFile = await _convertToUprightJpeg(imageFile);
      final inputImage = InputImage.fromFile(convertedFile);
      final faces = await detector.processImage(inputImage);
      if (faces.isEmpty) {
        throw const FormatException(
          'No faces detected. Exactly 2 clear faces are required.',
        );
      }
      if (faces.length == 1) {
        throw const FormatException(
          'Only 1 face detected. Exactly 2 people are required.',
        );
      }
      if (faces.length > 2) {
        throw FormatException(
          '${faces.length} faces detected. Only 2 people are allowed.',
        );
      }

      faces.sort((a, b) => a.boundingBox.left.compareTo(b.boundingBox.left));

      final bytes = await convertedFile.readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        throw const FormatException('Could not read converted JPEG image.');
      }

      interpreter = await Interpreter.fromAsset(_modelAsset);
      final results = <List<double>>[];
      final uprightWidth = decoded.width.toDouble();
      for (var idx = 0; idx < faces.length; idx++) {
        final face = faces[idx];
        final side =
            idx == 0 ? 'Left person (Person 1)' : 'Right person (Person 2)';
        final widthRatio =
            uprightWidth > 0 ? face.boundingBox.width / uprightWidth : 0.0;
        debugPrint(
          'FileGuardFace [$sourceLabel] $side: '
          'faceWidth=${face.boundingBox.width.round()}px / '
          'imageWidth=${decoded.width}px (${(widthRatio * 100).toStringAsFixed(1)}%)',
        );

        if (widthRatio < kMinTwoFaceWidthRatio || face.boundingBox.width < 40) {
          throw FormatException(
            '$side is too far away (${(widthRatio * 100).toStringAsFixed(0)}% of width; need at least 18%). Move closer.',
          );
        }

        final cropped = _cropAndAlignFace(decoded, face);
        results.add(_runEmbedding(interpreter, cropped));
      }
      return results;
    } finally {
      await detector.close();
      interpreter?.close();
      if (convertedFile != null &&
          convertedFile.path != imageFile.path &&
          await convertedFile.exists()) {
        try {
          await convertedFile.delete();
        } catch (_) {}
      }
    }
  }

  List<double> _runEmbedding(Interpreter interpreter, img.Image cropped) {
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
  }

  /// Verifies [imageFile] against the stored owner embedding.
  /// Tracks 5-failure 5-minute lockout.
  Future<FaceVerificationResult> verifyOwnerFace(File imageFile) async {
    final lockout = await checkLockout(isDelete: false);
    if (lockout != null) {
      return FaceVerificationResult(passed: false, message: lockout);
    }

    final stored = await _loadEmbedding(_ownerEmbeddingKey);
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
        await _storage.write(key: _ownerTriesKey, value: '0');
        return FaceVerificationResult(
          passed: true,
          similarity: sim,
          message: 'Owner face verified.',
        );
      }
      return await _recordFailure(
        triesKey: _ownerTriesKey,
        untilKey: _ownerUntilKey,
        reason: 'Face did not match.',
        similarity: sim,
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

  /// Matches 2 live embeddings against 2 saved embeddings without allowing
  /// the same saved person to count twice. Returns null on success.
  String? matchTwoEmbeddings(
    List<List<double>> live,
    List<List<double>> saved,
  ) {
    if (live.length != 2 || saved.length != 2) {
      return 'Exactly 2 faces are required.';
    }

    final sim00 = _cosineSimilarity(live[0], saved[0]);
    final sim11 = _cosineSimilarity(live[1], saved[1]);
    if (sim00 >= kFaceMatchThreshold && sim11 >= kFaceMatchThreshold) {
      return null;
    }

    final sim01 = _cosineSimilarity(live[0], saved[1]);
    final sim10 = _cosineSimilarity(live[1], saved[0]);
    if (sim01 >= kFaceMatchThreshold && sim10 >= kFaceMatchThreshold) {
      return null;
    }

    return 'Wrong person: faces must match two different saved people.';
  }

  /// Verifies [imageFile] against the 2 stored delete confirmation embeddings.
  /// Tracks a separate 5-failure 5-minute lockout.
  Future<FaceVerificationResult> verifyDeleteFace(File imageFile) async {
    final lockout = await checkLockout(isDelete: true);
    if (lockout != null) {
      return FaceVerificationResult(passed: false, message: lockout);
    }

    final savedFaces = await getDeleteFaces();
    if (savedFaces == null) {
      return const FaceVerificationResult(
        passed: false,
        message: 'No 2-person delete confirmation image set. Add one in Settings.',
      );
    }

    try {
      final liveFaces = await extractTwoFacesEmbeddings(
        imageFile,
        sourceLabel: 'live_selfie',
      );
      final failure = matchTwoEmbeddings(liveFaces, savedFaces);
      if (failure == null) {
        await _storage.write(key: _deleteTriesKey, value: '0');
        return const FaceVerificationResult(
          passed: true,
          message: 'Both faces verified.',
        );
      }
      return await _recordFailure(
        triesKey: _deleteTriesKey,
        untilKey: _deleteUntilKey,
        reason: failure,
      );
    } on FormatException catch (e) {
      return FaceVerificationResult(passed: false, message: e.message);
    } catch (e) {
      return FaceVerificationResult(
        passed: false,
        message: 'Delete confirmation error: $e',
      );
    }
  }

  Future<FaceVerificationResult> _recordFailure({
    required String triesKey,
    required String untilKey,
    required String reason,
    double? similarity,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final tries = int.parse(await _storage.read(key: triesKey) ?? '0') + 1;
    if (tries >= _maxTries) {
      await _storage.write(key: triesKey, value: '0');
      await _storage.write(
        key: untilKey,
        value: '${now + _lockDuration.inMilliseconds}',
      );
      return FaceVerificationResult(
        passed: false,
        similarity: similarity,
        message: '$reason Too many failures — locked for 5 minutes.',
      );
    }
    await _storage.write(key: triesKey, value: '$tries');
    return FaceVerificationResult(
      passed: false,
      similarity: similarity,
      message: '$reason ${_maxTries - tries} tries left.',
    );
  }

  /// Aligns the face so the line between the eyes is horizontal, then crops.
  img.Image _cropAndAlignFace(img.Image source, Face face) {
    final leftEye = face.landmarks[FaceLandmarkType.leftEye]?.position;
    final rightEye = face.landmarks[FaceLandmarkType.rightEye]?.position;
    final box = face.boundingBox;

    if (leftEye == null || rightEye == null) {
      return _cropBox(source, box);
    }

    final pLeft = leftEye.x <= rightEye.x ? leftEye : rightEye;
    final pRight = leftEye.x <= rightEye.x ? rightEye : leftEye;
    final dx = (pRight.x - pLeft.x).toDouble();
    final dy = (pRight.y - pLeft.y).toDouble();
    if (dx <= 1) {
      return _cropBox(source, box);
    }

    final angleDeg = atan2(dy, dx) * 180.0 / pi;
    if (angleDeg.abs() < 2.0) {
      return _cropBox(source, box);
    }

    // Crop a generously padded square around the face, rotate to level eyes,
    // then take the centered face crop.
    final padX = box.width * 0.45;
    final padY = box.height * 0.45;
    final left = max(0, (box.left - padX).floor());
    final top = max(0, (box.top - padY).floor());
    final right = min(source.width, (box.right + padX).ceil());
    final bottom = min(source.height, (box.bottom + padY).ceil());
    final patch = img.copyCrop(
      source,
      x: left,
      y: top,
      width: max(1, right - left),
      height: max(1, bottom - top),
    );

    final rotated = img.copyRotate(patch, angle: -angleDeg);
    final targetW = min(rotated.width, (box.width * 1.25).round()).clamp(1, rotated.width);
    final targetH = min(rotated.height, (box.height * 1.25).round()).clamp(1, rotated.height);
    final cropX = max(0, (rotated.width - targetW) ~/ 2);
    final cropY = max(0, (rotated.height - targetH) ~/ 2);
    return img.copyCrop(
      rotated,
      x: cropX,
      y: cropY,
      width: targetW,
      height: targetH,
    );
  }

  img.Image _cropBox(img.Image source, Rect box) {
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
