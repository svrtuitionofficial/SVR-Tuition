package com.svrtuition.app;

import android.app.ActivityManager;
import android.content.Context;
import android.content.Intent;
import android.os.BatteryManager;
import android.os.Build;
import android.os.PowerManager;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.webkit.JavascriptInterface;
import android.widget.Toast;

import org.json.JSONObject;

/**
 * JavaScript Bridge exposed to the Next.js Web App as window.AndroidBridge
 * Provides real-time device hardware capabilities (RAM, CPU, Battery, OS version)
 * and native helper functions.
 */
public class AndroidBridge {

    private final Context context;

    public AndroidBridge(Context context) {
        this.context = context;
    }

    /**
     * Returns device hardware stats as a JSON string
     */
    @JavascriptInterface
    public String getDeviceCapabilities() {
        try {
            JSONObject info = new JSONObject();

            // CPU Cores
            info.put("cpuCores", Runtime.getRuntime().availableProcessors());

            // Memory / RAM stats
            ActivityManager activityManager = (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
            if (activityManager != null) {
                ActivityManager.MemoryInfo memInfo = new ActivityManager.MemoryInfo();
                activityManager.getMemoryInfo(memInfo);
                info.put("totalRamMB", memInfo.totalMem / (1024 * 1024));
                info.put("availRamMB", memInfo.availMem / (1024 * 1024));
                info.put("isLowMemory", memInfo.lowMemory);
            }

            // Android OS Version
            info.put("androidVersion", Build.VERSION.RELEASE);
            info.put("sdkInt", Build.VERSION.SDK_INT);
            info.put("deviceModel", Build.MANUFACTURER + " " + Build.MODEL);

            // Power Saver Mode
            PowerManager powerManager = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
            if (powerManager != null) {
                info.put("isPowerSaveMode", powerManager.isPowerSaveMode());
            }

            info.put("isNativeApp", true);
            info.put("appVersion", "1.0.1");

            return info.toString();
        } catch (Exception e) {
            return "{\"error\":\"" + e.getMessage() + "\"}";
        }
    }

    /**
     * Native Toast notification helper
     */
    @JavascriptInterface
    public void showToast(String message) {
        Toast.makeText(context, message, Toast.LENGTH_SHORT).show();
    }

    /**
     * Native Haptic Feedback / Vibration helper (capped at 500ms for safety)
     */
    @JavascriptInterface
    public void vibrate(long milliseconds) {
        try {
            long duration = Math.max(1, Math.min(milliseconds, 500));
            Vibrator vibrator = (Vibrator) context.getSystemService(Context.VIBRATOR_SERVICE);
            if (vibrator != null && vibrator.hasVibrator()) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    vibrator.vibrate(VibrationEffect.createOneShot(duration, VibrationEffect.DEFAULT_AMPLITUDE));
                } else {
                    vibrator.vibrate(duration);
                }
            }
        } catch (Exception ignored) {
        }
    }

    /**
     * Native helper to save Base64 data (PDF receipts, reports, test papers) to Downloads
     */
    @JavascriptInterface
    public void downloadBase64File(String base64Data, String fileName, String mimeType) {
        try {
            if (base64Data == null || base64Data.isEmpty()) return;

            // Remove data URI prefix if present
            String cleanBase64 = base64Data;
            if (cleanBase64.contains(",")) {
                cleanBase64 = cleanBase64.substring(cleanBase64.indexOf(",") + 1);
            }

            byte[] decodedBytes = android.util.Base64.decode(cleanBase64, android.util.Base64.DEFAULT);

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                // Scoped Storage: Android 10+ MediaStore.Downloads API
                android.content.ContentValues values = new android.content.ContentValues();
                values.put(android.provider.MediaStore.Downloads.DISPLAY_NAME, fileName);
                values.put(android.provider.MediaStore.Downloads.MIME_TYPE, mimeType != null ? mimeType : "application/octet-stream");
                values.put(android.provider.MediaStore.Downloads.IS_PENDING, 1);

                android.content.ContentResolver resolver = context.getContentResolver();
                android.net.Uri uri = resolver.insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);

                if (uri != null) {
                    java.io.OutputStream os = resolver.openOutputStream(uri);
                    if (os != null) {
                        os.write(decodedBytes);
                        os.flush();
                        os.close();
                    }
                    values.clear();
                    values.put(android.provider.MediaStore.Downloads.IS_PENDING, 0);
                    resolver.update(uri, values, null, null);
                }
            } else {
                // Legacy Android: direct external files/downloads dir
                java.io.File downloadsDir = android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS);
                if (!downloadsDir.exists()) {
                    downloadsDir.mkdirs();
                }

                java.io.File file = new java.io.File(downloadsDir, fileName);
                java.io.FileOutputStream fos = new java.io.FileOutputStream(file);
                fos.write(decodedBytes);
                fos.flush();
                fos.close();

                android.media.MediaScannerConnection.scanFile(
                        context,
                        new String[]{file.getAbsolutePath()},
                        new String[]{mimeType},
                        null
                );
            }

            Toast.makeText(context, "Saved: " + fileName, Toast.LENGTH_LONG).show();
        } catch (Exception e) {
            Toast.makeText(context, "Failed to save file: " + e.getMessage(), Toast.LENGTH_SHORT).show();
        }
    }

    /**
     * Native helper to trigger the Android Share Sheet for homework links, test results, or announcements
     */
    @JavascriptInterface
    public void shareText(String title, String text, String url) {
        try {
            Intent shareIntent = new Intent(Intent.ACTION_SEND);
            shareIntent.setType("text/plain");
            shareIntent.putExtra(Intent.EXTRA_SUBJECT, title != null ? title : "SVR Tuition");

            StringBuilder shareBody = new StringBuilder();
            if (text != null && !text.isEmpty()) {
                shareBody.append(text);
            }
            if (url != null && !url.isEmpty()) {
                if (shareBody.length() > 0) shareBody.append("\n\n");
                shareBody.append(url);
            }
            shareIntent.putExtra(Intent.EXTRA_TEXT, shareBody.toString());

            Intent chooser = Intent.createChooser(shareIntent, title != null ? title : "Share with");
            chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(chooser);
        } catch (Exception e) {
            Toast.makeText(context, "Cannot share: " + e.getMessage(), Toast.LENGTH_SHORT).show();
        }
    }

    /**
     * Native helper to check if notification permissions are enabled
     */
    @JavascriptInterface
    public boolean areNotificationsEnabled() {
        try {
            androidx.core.app.NotificationManagerCompat manager = androidx.core.app.NotificationManagerCompat.from(context);
            return manager.areNotificationsEnabled();
        } catch (Exception e) {
            return false;
        }
    }

    /**
     * Native helper to explicitly request POST_NOTIFICATIONS permission or open notification settings on Android
     */
    @JavascriptInterface
    public void requestNotificationPermission() {
        try {
            if (context instanceof MainActivity) {
                ((MainActivity) context).requestNotificationPermissionExplicit();
            } else if (context instanceof android.app.Activity) {
                android.app.Activity activity = (android.app.Activity) context;
                activity.runOnUiThread(() -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        activity.requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS}, 101);
                    } else {
                        openNotificationSettings();
                    }
                });
            }
        } catch (Exception e) {
            openNotificationSettings();
        }
    }

    /**
     * Opens the native Android notification settings page for SVR Tuition
     */
    @JavascriptInterface
    public void openNotificationSettings() {
        try {
            Intent intent = new Intent();
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                intent.setAction(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS);
                intent.putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.getPackageName());
            } else {
                intent.setAction(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
                intent.setData(android.net.Uri.fromParts("package", context.getPackageName(), null));
            }
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            context.startActivity(intent);
        } catch (Exception e) {
            Toast.makeText(context, "Open Settings -> Apps -> SVR Tuition -> Notifications", Toast.LENGTH_LONG).show();
        }
    }
}

