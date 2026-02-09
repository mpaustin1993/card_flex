import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:card_flex/services/logger.dart';

enum ImageQualityIssue {
  tooBlurry,
  tooDark,
  tooBright,
}

class ImageQualityResult {
  final bool isGoodQuality;
  final List<ImageQualityIssue> issues;
  final double blurScore;
  final double brightness;

  ImageQualityResult({
    required this.isGoodQuality,
    required this.issues,
    required this.blurScore,
    required this.brightness,
  });

  String get message {
    if (isGoodQuality) return 'Image quality is good';
    if (issues.contains(ImageQualityIssue.tooBlurry)) {
      return 'Image is too blurry. Hold your phone steady and try again.';
    }
    if (issues.contains(ImageQualityIssue.tooDark)) {
      return 'Image is too dark. Try scanning in better lighting.';
    }
    if (issues.contains(ImageQualityIssue.tooBright)) {
      return 'Image is too bright. Reduce glare or move to different lighting.';
    }
    return 'Image quality is poor. Please try again.';
  }
}

class ImageQualityChecker {
  // Thresholds (tuned for card scanning)
  static const double _minBlurScore = 100.0; // Laplacian variance threshold
  static const double _minBrightness = 40.0; // Too dark
  static const double _maxBrightness = 215.0; // Too bright

  /// Check if an image is good quality for OCR processing.
  /// Returns a result with quality assessment and specific issues.
  static Future<ImageQualityResult> checkQuality(String imagePath) async {
    try {
      final file = File(imagePath);
      if (!await file.exists()) {
        Logger.error('Image file not found: $imagePath');
        return ImageQualityResult(
          isGoodQuality: false,
          issues: [],
          blurScore: 0,
          brightness: 0,
        );
      }

      // Decode image
      final bytes = await file.readAsBytes();
      final image = img.decodeImage(bytes);
      if (image == null) {
        Logger.error('Failed to decode image: $imagePath');
        return ImageQualityResult(
          isGoodQuality: false,
          issues: [],
          blurScore: 0,
          brightness: 0,
        );
      }

      // Resize to speed up processing (maintain aspect ratio)
      final resized = image.width > 800 
          ? img.copyResize(image, width: 800) 
          : image;

      // Check blur using Laplacian variance
      final blurScore = _calculateBlurScore(resized);

      // Check brightness
      final brightness = _calculateBrightness(resized);

      Logger.debug('Image quality: blur=$blurScore, brightness=$brightness');

      // Determine issues
      final issues = <ImageQualityIssue>[];
      if (blurScore < _minBlurScore) {
        issues.add(ImageQualityIssue.tooBlurry);
      }
      if (brightness < _minBrightness) {
        issues.add(ImageQualityIssue.tooDark);
      }
      if (brightness > _maxBrightness) {
        issues.add(ImageQualityIssue.tooBright);
      }

      return ImageQualityResult(
        isGoodQuality: issues.isEmpty,
        issues: issues,
        blurScore: blurScore,
        brightness: brightness,
      );
    } catch (e, st) {
      Logger.error('Image quality check failed: $e\n$st');
      // On error, assume quality is okay to avoid blocking users
      return ImageQualityResult(
        isGoodQuality: true,
        issues: [],
        blurScore: 0,
        brightness: 0,
      );
    }
  }

  /// Calculate blur score using Laplacian variance.
  /// Higher values = sharper image. Lower values = blurrier.
  static double _calculateBlurScore(img.Image image) {
    // Convert to grayscale for faster processing
    final gray = img.grayscale(image);
    
    // Apply Laplacian kernel to detect edges
    // Simple 3x3 Laplacian kernel: [0, 1, 0; 1, -4, 1; 0, 1, 0]
    final laplacian = <double>[];
    
    for (var y = 1; y < gray.height - 1; y++) {
      for (var x = 1; x < gray.width - 1; x++) {
        final center = gray.getPixel(x, y).r.toDouble();
        final top = gray.getPixel(x, y - 1).r.toDouble();
        final bottom = gray.getPixel(x, y + 1).r.toDouble();
        final left = gray.getPixel(x - 1, y).r.toDouble();
        final right = gray.getPixel(x + 1, y).r.toDouble();
        
        final value = -4 * center + top + bottom + left + right;
        laplacian.add(value);
      }
    }
    
    // Calculate variance of Laplacian
    if (laplacian.isEmpty) return 0;
    
    final mean = laplacian.reduce((a, b) => a + b) / laplacian.length;
    final variance = laplacian
        .map((v) => (v - mean) * (v - mean))
        .reduce((a, b) => a + b) / laplacian.length;
    
    return variance;
  }

  /// Calculate average brightness of the image.
  /// Returns a value between 0 (black) and 255 (white).
  static double _calculateBrightness(img.Image image) {
    var totalBrightness = 0.0;
    var pixelCount = 0;
    
    // Sample every 4th pixel for speed
    for (var y = 0; y < image.height; y += 4) {
      for (var x = 0; x < image.width; x += 4) {
        final pixel = image.getPixel(x, y);
        // Calculate perceived brightness using luminosity formula
        final brightness = 0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b;
        totalBrightness += brightness;
        pixelCount++;
      }
    }
    
    return pixelCount > 0 ? totalBrightness / pixelCount : 0;
  }
}
