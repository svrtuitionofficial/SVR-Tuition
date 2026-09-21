import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../lib/avatar_gender.dart';
import '../lib/device_profile.dart';
import '../lib/images.dart';
import '../theme/theme.dart';

enum AvatarShape { circle, rounded }

String initialsOf(String? name, String? email) {
  var src = (name ?? '').trim();
  if (src.isEmpty) src = (email ?? '').trim();
  if (src.isEmpty) return '?';
  final parts = src.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.length >= 2) return (parts[0][0] + parts[1][0]).toUpperCase();
  return src.substring(0, src.length < 2 ? src.length : 2).toUpperCase();
}

/// Photo avatar with a gendered illustrated fallback (no theme colours: bg is a fixed indigo tint).
class Avatar extends StatelessWidget {
  final String? name;
  final String? email;
  final String? url;
  final String? gender;
  final double size;
  final AvatarShape shape;

  const Avatar({super.key, this.name, this.email, this.url, this.gender, this.size = 44, this.shape = AvatarShape.circle});

  @override
  Widget build(BuildContext context) {
    final radius = shape == AvatarShape.circle ? size / 2 : size / 3;
    final fallback = getDefaultAvatar(resolveAvatarGender(name, email, gender));
    final hasUrl = url != null && url!.trim().isNotEmpty;
    // Decode at the rendered size (budget-scaled): a 44 dp avatar never holds a 1080 px bitmap.
    final px = cacheWidthFor(context, size);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        width: size,
        height: size,
        color: Palette.indigo[50],
        child: hasUrl
            ? CachedNetworkImage(
                imageUrl: url!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                memCacheWidth: px,
                memCacheHeight: px,
                fadeInDuration: Duration(milliseconds: perfBudget.motionScale == 0 || perfBudget.level == PerfLevel.lite ? 0 : 150),
                placeholder: (_, _) => Image(image: fallback, fit: BoxFit.cover),
                errorWidget: (_, _, _) => Image(image: fallback, fit: BoxFit.cover),
              )
            : Image(image: fallback, width: size, height: size, fit: BoxFit.cover),
      ),
    );
  }
}
