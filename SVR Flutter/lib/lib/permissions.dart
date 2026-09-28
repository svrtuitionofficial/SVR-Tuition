/// Native permission flow shared by camera, photo library and notifications:
/// granted → true · askable → system prompt · blocked ("Don't ask again") → alert with "Open Settings".
library;

import 'dart:io' show Platform;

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

/// Whether [kind] has a runtime permission to ask for on this platform. Picking a photo on Android does not:
/// image_picker opens the system picker (Photo Picker / ACTION_GET_CONTENT), which hands over only the chosen
/// image. Asking anyway made "Choose Photo" a dead button on Android 7-12, where `Permission.photos`
/// (READ_MEDIA_IMAGES, API 33+) always reports denied and Settings has no switch that changes it.
bool permissionRequired(PermissionKind kind, {required bool android}) => !(android && kind == PermissionKind.photos);

Future<bool> ensurePermission(BuildContext context, PermissionKind kind) async {
  if (!permissionRequired(kind, android: Platform.isAndroid)) return true;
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
