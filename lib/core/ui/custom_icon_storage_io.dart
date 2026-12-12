import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Copies user-picked image into app support directory so it persists safely.
Future<String?> importCustomFavoriteIcon(String sourceFilePath) async {
  final src = File(sourceFilePath);
  if (!await src.exists()) return null;
  final supportDir = await getApplicationSupportDirectory();
  final dir = Directory(p.join(supportDir.path, 'custom_icons'));
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  final ext = p.extension(sourceFilePath).toLowerCase();
  final safeExt = ext.isEmpty ? '.png' : ext;
  final targetPath = p.join(
    dir.path,
    'favorite_icon_${DateTime.now().millisecondsSinceEpoch}$safeExt',
  );
  final copied = await src.copy(targetPath);
  return copied.path;
}

/// Renders a user-imported custom favorite icon image cleanly.
Widget buildCustomFavoriteIconImage(
  String path, {
  required double size,
  required bool isFavorite,
}) {
  final file = File(path);
  return Opacity(
    opacity: isFavorite ? 1.0 : 0.72,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: Image.file(
        file,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Icon(
          isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
          color: isFavorite ? const Color(0xFFFFCA5C) : Colors.white70,
          size: size,
        ),
      ),
    ),
  );
}
