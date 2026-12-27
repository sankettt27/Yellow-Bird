import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Preserved edge-to-edge Sapkal Knowledge Hub / YellowBird Splash Screen.
///
/// Renders `assets/images/splash_screen.jpeg` on a pure `#FFFFFF` canvas using
/// the exact proportional hero (`700/4096..2550/4096`) and bottom wave footer
/// (`3280/4096..4096/4096`) crop ratios of `LaunchImageView.kt`, preventing any
/// stretching across aspect ratios and eliminating blank white startup flashes.
class SplashScreen extends StatefulWidget {
  const SplashScreen({
    super.key = const ValueKey<String>('yellowbird_splash_screen'),
    this.assetPath = 'assets/images/splash_screen.jpeg',
    this.onFirstFrameReady,
  });

  final String assetPath;
  final VoidCallback? onFirstFrameReady;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  ui.Image? _splashImage;
  bool _notifiedReady = false;

  @override
  void initState() {
    super.initState();
    _loadSplashArtwork();
  }

  Future<void> _loadSplashArtwork() async {
    try {
      final data = await rootBundle.load(widget.assetPath);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _splashImage = frame.image;
      });
      _notifyReadyAfterFrame();
    } catch (_) {
      if (mounted) {
        _notifyReadyAfterFrame();
      }
    }
  }

  void _notifyReadyAfterFrame() {
    if (_notifiedReady) return;
    _notifiedReady = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.onFirstFrameReady?.call();
      }
    });
  }

  @override
  void dispose() {
    _splashImage?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Sapkal Knowledge Hub YellowBird Splash Screen',
      child: ColoredBox(
        color: Colors.white,
        child: SizedBox.expand(
          child: CustomPaint(
            painter: _SplashArtworkPainter(image: _splashImage),
          ),
        ),
      ),
    );
  }
}

class _SplashArtworkPainter extends CustomPainter {
  const _SplashArtworkPainter({required this.image});

  static const double _sourceHeight = 4096.0;
  static const double _heroTopRatio = 700.0 / _sourceHeight;
  static const double _heroBottomRatio = 2550.0 / _sourceHeight;
  static const double _footerTopRatio = 3280.0 / _sourceHeight;

  final ui.Image? image;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = Colors.white,
    );
    final img = image;
    if (img == null || size.width <= 0 || size.height <= 0) {
      return;
    }

    final bw = img.width.toDouble();
    final bh = img.height.toDouble();
    if (bw <= 0 || bh <= 0) {
      return;
    }

    final footerSrcTop = (bh * _footerTopRatio).roundToDouble();
    final footerSrcH = math.max(1.0, bh - footerSrcTop);

    var footerScale = size.width / bw;
    var footerHeight = footerSrcH * footerScale;
    if (footerHeight > size.height * 0.34) {
      footerScale = (size.height * 0.34) / footerSrcH;
      footerHeight = footerSrcH * footerScale;
    }
    final footerWidth = bw * footerScale;
    final footerLeft = (size.width - footerWidth) / 2.0;
    final footerTop = size.height - footerHeight;

    final footerSrc = Rect.fromLTWH(0, footerSrcTop, bw, footerSrcH);
    final footerDst = Rect.fromLTRB(footerLeft, footerTop, footerLeft + footerWidth, size.height);

    final heroSrcTop = (bh * _heroTopRatio).roundToDouble();
    final heroSrcBottom = (bh * _heroBottomRatio).roundToDouble();
    final heroSrcH = math.max(1.0, heroSrcBottom - heroSrcTop);

    final availableHeight = math.max(1.0, footerTop * 0.88);
    final heroScale = math.min(size.width / bw, availableHeight / heroSrcH);
    final heroDstW = bw * heroScale;
    final heroDstH = heroSrcH * heroScale;
    final heroLeft = (size.width - heroDstW) / 2.0;
    final heroTop = math.max(0.0, (footerTop - heroDstH) * 0.48);

    final heroSrc = Rect.fromLTWH(0, heroSrcTop, bw, heroSrcH);
    final heroDst = Rect.fromLTWH(heroLeft, heroTop, heroDstW, heroDstH);

    final paint = Paint()
      ..filterQuality = FilterQuality.high
      ..isAntiAlias = true;

    canvas.drawImageRect(img, heroSrc, heroDst, paint);
    canvas.drawImageRect(img, footerSrc, footerDst, paint);
  }

  @override
  bool shouldRepaint(covariant _SplashArtworkPainter oldDelegate) {
    return oldDelegate.image != image;
  }
}
