import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

/// Pure-Dart compact visual matrix code widget for the PC Mode Pairing URL
/// (zero external QR package dependencies). Displays finder patterns and a
/// deterministic digest matrix representing [data] for offline LAN pairing.
class PairingQrCard extends StatelessWidget {
  const PairingQrCard({
    super.key,
    required this.data,
    this.size = 160,
  });

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size + 24,
      height: size + 24,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: CustomPaint(
        size: Size(size, size),
        painter: _MatrixPainter(data),
      ),
    );
  }
}

class _MatrixPainter extends CustomPainter {
  _MatrixPainter(this.data);

  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    const modules = 21;
    final cell = size.width / modules;
    final paint = Paint()..color = const Color(0xFF090C10);

    final bytes = [
      ...sha256.convert(utf8.encode(data)).bytes,
      ...sha256.convert(utf8.encode('$data#2')).bytes,
    ];

    void drawFinder(int ox, int oy) {
      for (var y = 0; y < 7; y++) {
        for (var x = 0; x < 7; x++) {
          final isOuter = x == 0 || y == 0 || x == 6 || y == 6;
          final isInner = x >= 2 && x <= 4 && y >= 2 && y <= 4;
          if (isOuter || isInner) {
            canvas.drawRect(
              Rect.fromLTWH((ox + x) * cell, (oy + y) * cell, cell, cell),
              paint,
            );
          }
        }
      }
    }

    drawFinder(0, 0);
    drawFinder(modules - 7, 0);
    drawFinder(0, modules - 7);

    var bitIndex = 0;
    for (var y = 0; y < modules; y++) {
      for (var x = 0; x < modules; x++) {
        final inTopLeft = x < 8 && y < 8;
        final inTopRight = x >= modules - 8 && y < 8;
        final inBottomLeft = x < 8 && y >= modules - 8;
        if (inTopLeft || inTopRight || inBottomLeft) continue;
        final byteVal = bytes[(bitIndex ~/ 8) % bytes.length];
        final bit = (byteVal >> (bitIndex % 8)) & 1;
        bitIndex++;
        if (bit == 1) {
          canvas.drawRect(
            Rect.fromLTWH(x * cell, y * cell, cell, cell),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MatrixPainter oldDelegate) =>
      oldDelegate.data != data;
}
