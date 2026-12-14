/// Native permission flow shared by camera, photo library and notifications:
/// granted → true · askable → system prompt · blocked ("Don't ask again") → alert with "Open Settings".
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

enum PermissionKind { camera, photos, notifications }

const _permission = <PermissionKind, Permission>{
  PermissionKind.camera: Permission.camera,
  PermissionKind.photos: Permission.photos,
  PermissionKind.notifications: Permission.notification,
};

const _copy = <PermissionKind, ({String title, String body})>{
  PermissionKind.camera: (title: 'Camera access needed', body: 'Allow SVR Tuition to use the camera in Settings to scan homework and answer sheets.'),
  PermissionKind.photos: (title: 'Photos access needed', body: 'Allow SVR Tuition to access photos in Settings to upload homework and answer sheets.'),
  PermissionKind.notifications: (title: 'Notifications are turned off', body: 'Enable notifications for SVR Tuition in Settings to get homework, exam and fee alerts.'),
};

bool _granted(PermissionStatus s) => s.isGranted || s.isLimited || s.isProvisional;

Future<bool> ensurePermission(BuildContext context, PermissionKind kind) async {
  // On Android, the system photo picker needs no runtime permissions
  if (Platform.isAndroid && kind == PermissionKind.photos) return true;
  final permission = _permission[kind]!;
  var p = await permission.status;
  if (_granted(p)) return true;
  if (!p.isPermanentlyDenied && !p.isRestricted) p = await permission.request();
  if (_granted(p)) return true;
  if (!context.mounted) return false;
  final c = _copy[kind]!;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(c.title),
      content: Text(c.body),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Not now')),
        TextButton(
          onPressed: () {
            Navigator.of(ctx).pop();
            openAppSettings().catchError((_) => false);
          },
          child: const Text('Open Settings'),
        ),
      ],
    ),
  );
  return false;
}
