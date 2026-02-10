import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'dart:io';
import 'dart:async';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;

class CameraPreviewWidget extends StatefulWidget {
  final Function(String imagePath) onCapture;
  final VoidCallback onCancel;

  const CameraPreviewWidget({
    super.key,
    required this.onCapture,
    required this.onCancel,
  });

  @override
  State<CameraPreviewWidget> createState() => _CameraPreviewWidgetState();
}

enum CaptureQuality { poor, fair, good, excellent }

class _CameraPreviewWidgetState extends State<CameraPreviewWidget> with WidgetsBindingObserver {
  CameraController? _controller;
  Future<void>? _initializeControllerFuture;
  bool _isCapturing = false;
  String? _error;
  Offset? _focusPoint;
  
  // Auto-capture state
  CaptureQuality _currentQuality = CaptureQuality.poor;
  bool _isStable = false;
  int _stableFrameCount = 0;
  Timer? _analysisTimer;
  double? _lastSharpness;
  DateTime? _lastAnalysisTime;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeCamera();
  }

  @override
  void dispose() {
    _analysisTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }

    if (state == AppLifecycleState.inactive) {
      controller.dispose();
    } else if (state == AppLifecycleState.resumed) {
      _initializeCamera();
    }
  }

  Future<void> _initializeCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        setState(() {
          _error = 'No camera available';
        });
        return;
      }

      final camera = cameras.first;
      _controller = CameraController(
        camera,
        ResolutionPreset.max,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      _initializeControllerFuture = _controller!.initialize();
      await _initializeControllerFuture;

      // Set initial exposure mode
      try {
        await _controller!.setExposureMode(ExposureMode.auto);
      } catch (_) {
        // Exposure mode may not be supported on all devices
      }

      // Start real-time quality monitoring
      _startQualityMonitoring();

      if (mounted) {
        setState(() {});
      }
    } catch (e) {
      setState(() {
        _error = 'Camera initialization failed: $e';
      });
    }
  }

  Future<void> _onTapToFocus(TapDownDetails details, BoxConstraints constraints) async {
    if (_controller == null || !_controller!.value.isInitialized) {
      return;
    }

    try {
      // Convert screen coordinates to camera coordinates (0.0 to 1.0)
      final offset = Offset(
        details.localPosition.dx / constraints.maxWidth,
        details.localPosition.dy / constraints.maxHeight,
      );

      // Set focus and exposure point
      await _controller!.setFocusPoint(offset);
      await _controller!.setExposurePoint(offset);
      
      // Lock focus and exposure for stability
      await _controller!.setFocusMode(FocusMode.locked);
      await _controller!.setExposureMode(ExposureMode.locked);

      // Reset stability counter when user manually focuses
      _stableFrameCount = 0;

      // Show focus indicator
      setState(() {
        _focusPoint = details.localPosition;
        _currentQuality = CaptureQuality.fair;
      });

      // Clear focus indicator after 2 seconds
      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) {
          setState(() {
            _focusPoint = null;
          });
        }
      });
    } catch (e) {
      // Focus/exposure operations may not be supported
    }
  }

  void _startQualityMonitoring() {
    // Analyze frame quality every 2 seconds to reduce lag
    _analysisTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _analyzeFrameFromStream();
    });
  }

  Future<void> _analyzeFrameFromStream() async {
    if (_controller == null || 
        !_controller!.value.isInitialized || 
        _isCapturing) {
      return;
    }

    try {
      // Use a quick quality estimate without taking a full picture
      // We'll just update the UI based on camera state
      if (!mounted) return;

      // Simplified quality check - increment stability if camera is initialized
      _stableFrameCount++;
      
      // Determine quality based on stability (simplified)
      CaptureQuality newQuality;
      if (_stableFrameCount >= 3) {
        newQuality = CaptureQuality.excellent;
      } else if (_stableFrameCount >= 2) {
        newQuality = CaptureQuality.good;
      } else if (_stableFrameCount >= 1) {
        newQuality = CaptureQuality.fair;
      } else {
        newQuality = CaptureQuality.poor;
      }
      
      setState(() {
        _currentQuality = newQuality;
        _isStable = _stableFrameCount >= 2;
      });
      
      // Auto-capture if excellent quality is maintained
      if (newQuality == CaptureQuality.excellent && _stableFrameCount >= 3) {
        _autoCapture();
      }
    } catch (e) {
      // Frame analysis failed, skip this cycle
    }
  }

  Future<void> _autoCapture() async {
    // Stop monitoring to prevent multiple captures
    _analysisTimer?.cancel();
    
    // Trigger capture
    await _captureImage();
  }

  Future<void> _captureImage() async {
    if (_isCapturing || _controller == null || !_controller!.value.isInitialized) {
      return;
    }

    setState(() {
      _isCapturing = true;
    });

    try {
      await _initializeControllerFuture;
      
      // Brief pause to ensure focus is stable
      await Future.delayed(const Duration(milliseconds: 300));
      
      final capturedImage = await _controller!.takePicture();
      
      // Crop to card frame region
      final croppedPath = await _cropToCardFrame(capturedImage.path);
      
      if (mounted) {
        widget.onCapture(croppedPath);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error capturing image: $e'),
            backgroundColor: Colors.red,
          ),
        );
        setState(() {
          _isCapturing = false;
        });
      }
    }
  }

  Future<String> _cropToCardFrame(String imagePath) async {
    try {
      // Load the captured image
      final imageFile = File(imagePath);
      final bytes = await imageFile.readAsBytes();
      final image = img.decodeImage(bytes);
      
      if (image == null) {
        return imagePath; // Return original if decode fails
      }

      // Standard trading card aspect ratio is 2.5:3.5
      const cardAspectRatio = 2.5 / 3.5;
      
      // Calculate card frame (60% of width, centered)
      final frameWidth = (image.width * 0.6).round();
      final frameHeight = (frameWidth / cardAspectRatio).round();
      
      // Center the frame
      final frameLeft = ((image.width - frameWidth) / 2).round();
      final frameTop = ((image.height - frameHeight) / 2).round();
      
      // Ensure we don't exceed image bounds
      final actualFrameTop = frameTop.clamp(0, image.height - frameHeight);
      final actualFrameLeft = frameLeft.clamp(0, image.width - frameWidth);
      
      // Crop the image
      final cropped = img.copyCrop(
        image,
        x: actualFrameLeft,
        y: actualFrameTop,
        width: frameWidth,
        height: frameHeight,
      );
      
      // Save cropped image
      final tempDir = Directory.systemTemp;
      final croppedPath = path.join(
        tempDir.path,
        'cropped_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      
      final croppedFile = File(croppedPath);
      await croppedFile.writeAsBytes(img.encodeJpg(cropped, quality: 95));
      
      // Delete original uncropped image
      await imageFile.delete();
      
      return croppedPath;
    } catch (e) {
      // If cropping fails, return original image
      return imagePath;
    }
  }

  Color _getQualityColor() {
    switch (_currentQuality) {
      case CaptureQuality.excellent:
        return Colors.green;
      case CaptureQuality.good:
        return Colors.lightGreen;
      case CaptureQuality.fair:
        return Colors.orange;
      case CaptureQuality.poor:
        return Colors.red;
    }
  }

  IconData _getQualityIcon() {
    switch (_currentQuality) {
      case CaptureQuality.excellent:
        return Icons.check_circle;
      case CaptureQuality.good:
        return Icons.circle;
      case CaptureQuality.fair:
        return Icons.warning;
      case CaptureQuality.poor:
        return Icons.error;
    }
  }

  String _getQualityText() {
    switch (_currentQuality) {
      case CaptureQuality.excellent:
        return _stableFrameCount >= 3 ? 'Capturing...' : 'Hold steady';
      case CaptureQuality.good:
        return 'Almost ready';
      case CaptureQuality.fair:
        return 'Adjusting focus';
      case CaptureQuality.poor:
        return 'Position card in frame';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 64, color: Colors.red),
            const SizedBox(height: 16),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: widget.onCancel,
              child: const Text('Go Back'),
            ),
          ],
        ),
      );
    }

    if (_controller == null || !_controller!.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }

    final size = MediaQuery.of(context).size;
    // Calculate scale to fill screen
    var scale = size.aspectRatio * _controller!.value.aspectRatio;
    
    // Adjust scale depending on orientation
    if (scale < 1) scale = 1 / scale;

    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          fit: StackFit.expand,
          children: [
            // Camera preview - fill entire screen with tap-to-focus
            GestureDetector(
              onTapDown: (details) => _onTapToFocus(details, constraints),
              child: Transform.scale(
                scale: scale,
                child: Center(
                  child: CameraPreview(_controller!),
                ),
              ),
            ),

            // Focus indicator
            if (_focusPoint != null)
              Positioned(
                left: _focusPoint!.dx - 40,
                top: _focusPoint!.dy - 40,
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.yellow, width: 2),
                    borderRadius: BorderRadius.circular(40),
                  ),
                ),
              ),

            // Card-shaped overlay guide with quality indicator
            CustomPaint(
              painter: CardOverlayPainter(quality: _currentQuality),
            ),

            // Quality status indicator
            Positioned(
              top: 120,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: _getQualityColor().withOpacity(0.9),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _getQualityIcon(),
                        color: Colors.white,
                        size: 16,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _getQualityText(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

        // Top bar with cancel button
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withOpacity(0.6),
                    Colors.transparent,
                  ],
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: widget.onCancel,
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                  const Spacer(),
                  Text(
                    _currentQuality == CaptureQuality.excellent ? 'Hold steady...' : 'Frame the card',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  const SizedBox(width: 48), // Balance the close button
                ],
              ),
            ),
          ),
        ),

        // Bottom bar with capture button
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            child: Container(
              padding: const EdgeInsets.all(32),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withOpacity(0.6),
                    Colors.transparent,
                  ],
                ),
              ),
              child: Center(
                child: GestureDetector(
                  onTap: _isCapturing ? null : _captureImage,
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                      border: Border.all(
                        color: _isCapturing ? Colors.grey : Theme.of(context).colorScheme.primary,
                        width: 4,
                      ),
                    ),
                    child: _isCapturing
                        ? const Padding(
                            padding: EdgeInsets.all(16.0),
                            child: CircularProgressIndicator(strokeWidth: 3),
                          )
                        : const Icon(
                            Icons.camera_alt,
                            size: 32,
                            color: Colors.black87,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
        );
      },
    );
  }
}

class CardOverlayPainter extends CustomPainter {
  final CaptureQuality quality;

  CardOverlayPainter({required this.quality});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black.withOpacity(0.5)
      ..style = PaintingStyle.fill;

    // Standard trading card aspect ratio is 2.5:3.5 (or roughly 0.714)
    const cardAspectRatio = 2.5 / 3.5;
    
    // Calculate card frame dimensions (60% of screen width)
    final frameWidth = size.width * 0.6;
    final frameHeight = frameWidth / cardAspectRatio;
    
    final frameLeft = (size.width - frameWidth) / 2;
    final frameTop = (size.height - frameHeight) / 2;
    final frameRight = frameLeft + frameWidth;
    final frameBottom = frameTop + frameHeight;

    // Draw darkened areas outside the frame
    final path = Path()
      ..addRect(Rect.fromLTWH(0, 0, size.width, size.height))
      ..addRRect(RRect.fromRectAndRadius(
        Rect.fromLTRB(frameLeft, frameTop, frameRight, frameBottom),
        const Radius.circular(16),
      ))
      ..fillType = PathFillType.evenOdd;

    canvas.drawPath(path, paint);

    // Draw frame border with color based on quality
    Color borderColor;
    double strokeWidth;
    switch (quality) {
      case CaptureQuality.excellent:
        borderColor = Colors.green;
        strokeWidth = 4;
        break;
      case CaptureQuality.good:
        borderColor = Colors.lightGreen;
        strokeWidth = 3;
        break;
      case CaptureQuality.fair:
        borderColor = Colors.orange;
        strokeWidth = 3;
        break;
      case CaptureQuality.poor:
        borderColor = Colors.red;
        strokeWidth = 3;
        break;
    }

    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(frameLeft, frameTop, frameRight, frameBottom),
        const Radius.circular(16),
      ),
      borderPaint,
    );

    // Draw corner markers
    final cornerPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    const cornerLength = 30.0;

    // Top-left
    canvas.drawLine(
      Offset(frameLeft, frameTop + cornerLength),
      Offset(frameLeft, frameTop),
      cornerPaint,
    );
    canvas.drawLine(
      Offset(frameLeft, frameTop),
      Offset(frameLeft + cornerLength, frameTop),
      cornerPaint,
    );

    // Top-right
    canvas.drawLine(
      Offset(frameRight - cornerLength, frameTop),
      Offset(frameRight, frameTop),
      cornerPaint,
    );
    canvas.drawLine(
      Offset(frameRight, frameTop),
      Offset(frameRight, frameTop + cornerLength),
      cornerPaint,
    );

    // Bottom-left
    canvas.drawLine(
      Offset(frameLeft, frameBottom - cornerLength),
      Offset(frameLeft, frameBottom),
      cornerPaint,
    );
    canvas.drawLine(
      Offset(frameLeft, frameBottom),
      Offset(frameLeft + cornerLength, frameBottom),
      cornerPaint,
    );

    // Bottom-right
    canvas.drawLine(
      Offset(frameRight - cornerLength, frameBottom),
      Offset(frameRight, frameBottom),
      cornerPaint,
    );
    canvas.drawLine(
      Offset(frameRight, frameBottom),
      Offset(frameRight, frameBottom - cornerLength),
      cornerPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CardOverlayPainter oldDelegate) {
    return oldDelegate.quality != quality;
  }
}
