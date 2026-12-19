package com.svrtuition.app;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.DownloadManager;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.provider.MediaStore;
import android.provider.Settings;
import android.view.View;
import android.webkit.CookieManager;
import android.webkit.DownloadListener;
import android.webkit.GeolocationPermissions;
import android.webkit.PermissionRequest;
import android.webkit.URLUtil;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.Toast;

import androidx.activity.OnBackPressedCallback;
import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.annotation.NonNull;
import androidx.appcompat.app.AppCompatActivity;
import androidx.browser.customtabs.CustomTabsIntent;
import androidx.core.content.ContextCompat;
import androidx.core.content.FileProvider;
import androidx.core.splashscreen.SplashScreen;
import androidx.core.view.WindowCompat;
import androidx.swiperefreshlayout.widget.SwipeRefreshLayout;

import java.io.File;
import java.io.IOException;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/**
 * Native Android Container for SVR Tuition
 * - Pure full-screen WebView for regular in-app navigation and dashboard.
 * - Hands off Google OAuth sign-in to the secure system browser/CustomTab (Google requirement),
 *   then seamlessly resumes session in the native app upon callback redirect.
 */
public class MainActivity extends AppCompatActivity {

    private static final String APP_URL = "https://svr-tuition.vercel.app/login";
    private static final String HOST_NAME = "svr-tuition.vercel.app";

    private WebView webView;
    private ProgressBar progressBar;
    private SwipeRefreshLayout swipeRefreshLayout;
    private LinearLayout errorLayout;
    private Button btnRetry;
    private boolean hasPageError = false;

    private ValueCallback<Uri[]> fileUploadCallback;
    private Uri cameraPhotoUri;
    private PermissionRequest pendingWebPermissionRequest;

    private final ActivityResultLauncher<String[]> permissionLauncher =
            registerForActivityResult(new ActivityResultContracts.RequestMultiplePermissions(), result -> {
                // Permissions handled by OS dialog
            });

    private final ActivityResultLauncher<String[]> webMediaPermissionLauncher =
            registerForActivityResult(new ActivityResultContracts.RequestMultiplePermissions(), result -> {
                PermissionRequest request = pendingWebPermissionRequest;
                pendingWebPermissionRequest = null;
                if (request == null) return;
                resolveWebPermissionRequest(request);
            });

    private final ActivityResultLauncher<Intent> fileChooserLauncher =
            registerForActivityResult(new ActivityResultContracts.StartActivityForResult(), result -> {
                if (fileUploadCallback == null) return;

                Uri[] results = null;
                if (result.getResultCode() == RESULT_OK) {
                    Intent data = result.getData();
                    if (data == null || data.getData() == null) {
                        // Camera capture result
                        if (cameraPhotoUri != null) {
                            results = new Uri[]{cameraPhotoUri};
                        }
                    } else {
                        // File picker / Gallery result
                        Uri dataUri = data.getData();
                        if (dataUri != null) {
                            results = new Uri[]{dataUri};
                        } else if (data.getClipData() != null) {
                            int count = data.getClipData().getItemCount();
                            results = new Uri[count];
                            for (int i = 0; i < count; i++) {
                                results[i] = data.getClipData().getItemAt(i).getUri();
                            }
                        }
                    }
                }

                fileUploadCallback.onReceiveValue(results);
                fileUploadCallback = null;
            });

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        // Modern Android 12+ Splash Screen
        SplashScreen.installSplashScreen(this);

        super.onCreate(savedInstanceState);
        WindowCompat.setDecorFitsSystemWindows(getWindow(), true);
        setContentView(R.layout.activity_main);

        webView = findViewById(R.id.webView);
        progressBar = findViewById(R.id.progressBar);
        swipeRefreshLayout = findViewById(R.id.swipeRefreshLayout);
        errorLayout = findViewById(R.id.errorLayout);
        btnRetry = findViewById(R.id.btnRetry);

        if (swipeRefreshLayout != null) {
            swipeRefreshLayout.setColorSchemeColors(ContextCompat.getColor(this, R.color.colorPrimary));
            swipeRefreshLayout.setOnRefreshListener(() -> {
                if (webView != null) {
                    hasPageError = false;
                    if (errorLayout != null) errorLayout.setVisibility(View.GONE);
                    webView.setVisibility(View.VISIBLE);
                    webView.reload();
                } else {
                    swipeRefreshLayout.setRefreshing(false);
                }
            });
        }

        if (btnRetry != null) {
            btnRetry.setOnClickListener(v -> retryLoading());
        }

        setupWebView();
        setupBackNavigation();
        requestNativePermissionsOnLaunch();

        handleIncomingIntent(getIntent());

        if (savedInstanceState == null && (getIntent() == null || getIntent().getData() == null)) {
            webView.loadUrl(APP_URL);
        }
    }

    private void retryLoading() {
        hasPageError = false;
        if (swipeRefreshLayout != null) swipeRefreshLayout.setRefreshing(false);
        if (errorLayout != null) errorLayout.setVisibility(View.GONE);
        if (webView != null) {
            webView.setVisibility(View.VISIBLE);
            if (progressBar != null) progressBar.setVisibility(View.VISIBLE);
            String currentUrl = webView.getUrl();
            if (currentUrl != null && !currentUrl.equals("about:blank")) {
                webView.reload();
            } else {
                webView.loadUrl(APP_URL);
            }
        }
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleIncomingIntent(intent);
    }

    private void handleIncomingIntent(Intent intent) {
        if (intent == null) return;
        Uri data = intent.getData();
        if (data != null) {
            handleIncomingUri(data);
        }
    }

    private void handleIncomingUri(Uri uri) {
        if (uri == null || webView == null) return;
        String url = uri.toString();
        if (url.startsWith("svrtuition://")) {
            url = url.replace("svrtuition://", "https://svr-tuition.vercel.app/");
        }
        if (url.contains("svr-tuition.vercel.app")) {
            hasPageError = false;
            if (errorLayout != null) errorLayout.setVisibility(View.GONE);
            webView.setVisibility(View.VISIBLE);
            webView.loadUrl(url);
            CookieManager.getInstance().flush();
        }
    }

    @SuppressLint({"SetJavaScriptEnabled", "JavascriptInterface"})
    private void setupWebView() {
        WebSettings settings = webView.getSettings();

        // Core JavaScript & Storage
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setDatabaseEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(true);
        settings.setJavaScriptCanOpenWindowsAutomatically(true);
        settings.setSupportMultipleWindows(false);

        // Conditional WebView debugging for security
        WebView.setWebContentsDebuggingEnabled(BuildConfig.DEBUG);

        // Hardware acceleration & Performance
        settings.setCacheMode(WebSettings.LOAD_DEFAULT);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setMediaPlaybackRequiresUserGesture(false);

        // Responsive viewport
        settings.setUseWideViewPort(true);
        settings.setLoadWithOverviewMode(true);
        settings.setSupportZoom(false);
        settings.setDisplayZoomControls(false);

        // Custom User-Agent tag to identify Native App (suppresses web PWA install prompts)
        String defaultUa = settings.getUserAgentString();
        settings.setUserAgentString(defaultUa + " SVRTuitionNative/1.0.1");

        // Cookie configuration
        CookieManager cookieManager = CookieManager.getInstance();
        cookieManager.setAcceptCookie(true);
        cookieManager.setAcceptThirdPartyCookies(webView, true);

        // Expose Native AndroidBridge to Next.js
        webView.addJavascriptInterface(new AndroidBridge(this), "AndroidBridge");

        // Coordinate SwipeRefreshLayout with WebView vertical scroll
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            webView.setOnScrollChangeListener((v, scrollX, scrollY, oldScrollX, oldScrollY) -> {
                if (swipeRefreshLayout != null) {
                    swipeRefreshLayout.setEnabled(scrollY == 0);
                }
            });
        }

        // Set WebViewClient
        webView.setWebViewClient(new CustomWebViewClient());

        // Set WebChromeClient
        webView.setWebChromeClient(new CustomWebChromeClient());

        // Native Download Manager integration
        webView.setDownloadListener(new CustomDownloadListener());
    }

    private void setupBackNavigation() {
        getOnBackPressedDispatcher().addCallback(this, new OnBackPressedCallback(true) {
            @Override
            public void handleOnBackPressed() {
                if (webView != null && webView.canGoBack()) {
                    webView.goBack();
                } else {
                    setEnabled(false);
                    getOnBackPressedDispatcher().onBackPressed();
                }
            }
        });
    }

    private void requestNativePermissionsOnLaunch() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
                    != PackageManager.PERMISSION_GRANTED) {
                permissionLauncher.launch(new String[]{
                        Manifest.permission.POST_NOTIFICATIONS
                });
            }
        }
    }

    public void requestNotificationPermissionExplicit() {
        runOnUiThread(() -> {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                permissionLauncher.launch(new String[]{
                        Manifest.permission.POST_NOTIFICATIONS
                });
            } else {
                try {
                    Intent intent = new Intent();
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        intent.setAction(Settings.ACTION_APP_NOTIFICATION_SETTINGS);
                        intent.putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName());
                    } else {
                        intent.setAction(Settings.ACTION_APPLICATION_DETAILS_SETTINGS);
                        intent.setData(Uri.fromParts("package", getPackageName(), null));
                    }
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    startActivity(intent);
                } catch (Exception e) {
                    Toast.makeText(this, "Enable Notifications in Android Settings", Toast.LENGTH_SHORT).show();
                }
            }
        });
    }

    private File createImageFile() throws IOException {
        String timeStamp = new SimpleDateFormat("yyyyMMdd_HHmmss", Locale.getDefault()).format(new Date());
        String imageFileName = "SVR_" + timeStamp + "_";
        File storageDir = getExternalFilesDir(Environment.DIRECTORY_PICTURES);
        return File.createTempFile(imageFileName, ".jpg", storageDir);
    }

    private static boolean isOAuthAuthorizationUrl(Uri uri) {
        if (uri == null) return false;
        String host = uri.getHost();
        if (host == null) return false;
        String lowerHost = host.toLowerCase();
        String path = uri.getPath() != null ? uri.getPath().toLowerCase() : "";

        // Detect Google OAuth or Supabase OAuth initiation
        return lowerHost.contains("accounts.google.com") ||
                lowerHost.contains("google.com/accounts") ||
                lowerHost.contains("oauth2.googleapis.com") ||
                (lowerHost.contains("supabase.co") && path.contains("/auth/v1/authorize"));
    }

    private void openInSecureBrowserForAuth(Uri uri) {
        CustomTabsIntent customTabsIntent = new CustomTabsIntent.Builder()
                .setShowTitle(true)
                .build();

        // Priority list of browsers to ensure we launch a browser (Chrome, Samsung Internet, Firefox, Edge)
        // and NEVER accidentally launch the Gmail or Google Search native apps.
        String[] preferredBrowsers = {
                "com.android.chrome",
                "com.chrome.beta",
                "com.sec.android.app.sbrowser", // Samsung Internet
                "org.mozilla.firefox",
                "com.microsoft.emmx",           // Microsoft Edge
                "com.brave.browser",
                "com.opera.browser"
        };

        boolean launched = false;
        PackageManager pm = getPackageManager();

        for (String pkg : preferredBrowsers) {
            try {
                pm.getPackageInfo(pkg, 0);
                customTabsIntent.intent.setPackage(pkg);
                customTabsIntent.launchUrl(this, uri);
                launched = true;
                break;
            } catch (Exception ignored) {
                // Package not installed, try next
            }
        }

        if (!launched) {
            try {
                // Standard fallback for any other default browser
                Intent intent = new Intent(Intent.ACTION_VIEW, uri);
                intent.addCategory(Intent.CATEGORY_BROWSABLE);
                startActivity(intent);
            } catch (Exception ex) {
                Toast.makeText(this, "Cannot launch browser for Google sign-in", Toast.LENGTH_SHORT).show();
            }
        }
    }

    private class CustomWebViewClient extends WebViewClient {
        @Override
        public void onPageStarted(WebView view, String url, Bitmap favicon) {
            super.onPageStarted(view, url, favicon);
            hasPageError = false;
            if (errorLayout != null) errorLayout.setVisibility(View.GONE);
            if (webView != null) webView.setVisibility(View.VISIBLE);
        }

        @Override
        public void onPageFinished(WebView view, String url) {
            super.onPageFinished(view, url);
            if (swipeRefreshLayout != null && swipeRefreshLayout.isRefreshing()) {
                swipeRefreshLayout.setRefreshing(false);
            }
            if (!hasPageError) {
                if (errorLayout != null) errorLayout.setVisibility(View.GONE);
                if (webView != null) webView.setVisibility(View.VISIBLE);
            }
            CookieManager.getInstance().flush();
        }

        @Override
        public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
            super.onReceivedError(view, request, error);
            if (swipeRefreshLayout != null && swipeRefreshLayout.isRefreshing()) {
                swipeRefreshLayout.setRefreshing(false);
            }
            if (request != null && request.isForMainFrame()) {
                hasPageError = true;
                if (webView != null) webView.setVisibility(View.GONE);
                if (errorLayout != null) errorLayout.setVisibility(View.VISIBLE);
                if (progressBar != null) progressBar.setVisibility(View.GONE);
            }
        }

        @Override
        public void onReceivedHttpError(WebView view, WebResourceRequest request, WebResourceResponse errorResponse) {
            super.onReceivedHttpError(view, request, errorResponse);
            if (swipeRefreshLayout != null && swipeRefreshLayout.isRefreshing()) {
                swipeRefreshLayout.setRefreshing(false);
            }
            if (request != null && request.isForMainFrame() && errorResponse != null && errorResponse.getStatusCode() >= 500) {
                hasPageError = true;
                if (webView != null) webView.setVisibility(View.GONE);
                if (errorLayout != null) errorLayout.setVisibility(View.VISIBLE);
                if (progressBar != null) progressBar.setVisibility(View.GONE);
            }
        }

        @Override
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            Uri uri = request.getUrl();
            String scheme = uri.getScheme();
            String host = uri.getHost();

            // 1. Handle non-web apps (tel:, mailto:, whatsapp:, upi:) or custom callback scheme
            if (scheme != null && !scheme.startsWith("http")) {
                if (scheme.equalsIgnoreCase("svrtuition")) {
                    handleIncomingUri(uri);
                    return true;
                }
                try {
                    Intent intent = new Intent(Intent.ACTION_VIEW, uri);
                    startActivity(intent);
                } catch (ActivityNotFoundException e) {
                    Toast.makeText(MainActivity.this, "No app available to handle this request", Toast.LENGTH_SHORT).show();
                }
                return true;
            }

            // 2. Google OAuth / Supabase Auth initiation: Launch in secure browser/CustomTab
            if (isOAuthAuthorizationUrl(uri)) {
                openInSecureBrowserForAuth(uri);
                return true;
            }

            // 3. Keep all internal SVR Tuition pages strictly inside the native full-screen WebView!
            if (host != null && (host.equalsIgnoreCase(HOST_NAME) || host.toLowerCase().endsWith("." + HOST_NAME))) {
                return false;
            }

            // 4. External web links open in system browser
            try {
                Intent intent = new Intent(Intent.ACTION_VIEW, uri);
                startActivity(intent);
                return true;
            } catch (Exception e) {
                return false;
            }
        }
    }

    private boolean isTrustedWebOrigin(Uri origin) {
        if (origin == null) return false;
        String scheme = origin.getScheme();
        String host = origin.getHost();
        return "https".equalsIgnoreCase(scheme)
                && host != null
                && (host.equalsIgnoreCase(HOST_NAME) || host.toLowerCase(Locale.ROOT).endsWith("." + HOST_NAME));
    }

    private void resolveWebPermissionRequest(PermissionRequest request) {
        List<String> grantedResources = new ArrayList<>();
        for (String resource : request.getResources()) {
            if (PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(resource)) {
                if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA)
                        == PackageManager.PERMISSION_GRANTED) {
                    grantedResources.add(resource);
                }
            } else if (PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(resource)) {
                if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
                        == PackageManager.PERMISSION_GRANTED) {
                    grantedResources.add(resource);
                }
            } else {
                grantedResources.add(resource);
            }
        }
        if (!grantedResources.isEmpty()) {
            request.grant(grantedResources.toArray(new String[0]));
        } else {
            request.deny();
        }
    }

    private class CustomWebChromeClient extends WebChromeClient {
        @Override
        public void onProgressChanged(WebView view, int newProgress) {
            if (newProgress < 100) {
                progressBar.setVisibility(View.VISIBLE);
                progressBar.setProgress(newProgress);
            } else {
                progressBar.setVisibility(View.GONE);
            }
        }

        @Override
        public boolean onShowFileChooser(WebView webView, ValueCallback<Uri[]> filePathCallback,
                                         FileChooserParams fileChooserParams) {
            if (fileUploadCallback != null) {
                fileUploadCallback.onReceiveValue(null);
            }
            fileUploadCallback = filePathCallback;

            // Intent 1: Camera Photo Capture
            Intent takePictureIntent = new Intent(MediaStore.ACTION_IMAGE_CAPTURE);
            try {
                File photoFile = createImageFile();
                cameraPhotoUri = FileProvider.getUriForFile(MainActivity.this,
                        "com.svrtuition.app.fileprovider", photoFile);
                takePictureIntent.putExtra(MediaStore.EXTRA_OUTPUT, cameraPhotoUri);
            } catch (Exception e) {
                cameraPhotoUri = null;
            }

            // Intent 2: Gallery & Document File Picker
            Intent contentSelectionIntent = new Intent(Intent.ACTION_GET_CONTENT);
            contentSelectionIntent.addCategory(Intent.CATEGORY_OPENABLE);
            contentSelectionIntent.setType("*/*");
            contentSelectionIntent.putExtra(Intent.EXTRA_MIME_TYPES, new String[]{"image/*", "application/pdf"});

            Intent[] intentArray = cameraPhotoUri != null ? new Intent[]{takePictureIntent} : new Intent[0];

            Intent chooserIntent = new Intent(Intent.ACTION_CHOOSER);
            chooserIntent.putExtra(Intent.EXTRA_INTENT, contentSelectionIntent);
            chooserIntent.putExtra(Intent.EXTRA_TITLE, "Select File or Take Photo");
            chooserIntent.putExtra(Intent.EXTRA_INITIAL_INTENTS, intentArray);

            try {
                fileChooserLauncher.launch(chooserIntent);
            } catch (ActivityNotFoundException e) {
                fileUploadCallback = null;
                Toast.makeText(MainActivity.this, "Cannot open file chooser", Toast.LENGTH_SHORT).show();
                return false;
            }

            return true;
        }

        @Override
        public void onPermissionRequest(final PermissionRequest request) {
            runOnUiThread(() -> {
                if (!isTrustedWebOrigin(request.getOrigin())) {
                    request.deny();
                    return;
                }

                List<String> missingPermissions = new ArrayList<>();
                for (String resource : request.getResources()) {
                    if (PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(resource)
                            && ContextCompat.checkSelfPermission(MainActivity.this, Manifest.permission.CAMERA)
                            != PackageManager.PERMISSION_GRANTED) {
                        if (!missingPermissions.contains(Manifest.permission.CAMERA)) {
                            missingPermissions.add(Manifest.permission.CAMERA);
                        }
                    } else if (PermissionRequest.RESOURCE_AUDIO_CAPTURE.equals(resource)
                            && ContextCompat.checkSelfPermission(MainActivity.this, Manifest.permission.RECORD_AUDIO)
                            != PackageManager.PERMISSION_GRANTED) {
                        if (!missingPermissions.contains(Manifest.permission.RECORD_AUDIO)) {
                            missingPermissions.add(Manifest.permission.RECORD_AUDIO);
                        }
                    }
                }

                if (missingPermissions.isEmpty()) {
                    resolveWebPermissionRequest(request);
                } else {
                    if (pendingWebPermissionRequest != null) {
                        pendingWebPermissionRequest.deny();
                    }
                    pendingWebPermissionRequest = request;
                    webMediaPermissionLauncher.launch(missingPermissions.toArray(new String[0]));
                }
            });
        }

        @Override
        public void onPermissionRequestCanceled(PermissionRequest request) {
            if (pendingWebPermissionRequest == request) {
                pendingWebPermissionRequest = null;
            }
        }

        @Override
        public void onGeolocationPermissionsShowPrompt(String origin, GeolocationPermissions.Callback callback) {
            callback.invoke(origin, false, false);
        }
    }

    private class CustomDownloadListener implements DownloadListener {
        @Override
        public void onDownloadStart(String url, String userAgent, String contentDisposition,
                                    String mimeType, long contentLength) {
            if (url == null) return;

            if (url.startsWith("blob:") || url.startsWith("data:")) {
                Toast.makeText(MainActivity.this, "Opening preview...", Toast.LENGTH_SHORT).show();
                return;
            }

            try {
                DownloadManager.Request request = new DownloadManager.Request(Uri.parse(url));
                String fileName = URLUtil.guessFileName(url, contentDisposition, mimeType);

                request.setMimeType(mimeType);
                String cookie = CookieManager.getInstance().getCookie(url);
                if (cookie != null) {
                    request.addRequestHeader("cookie", cookie);
                }
                request.addRequestHeader("User-Agent", userAgent);
                request.setDescription("Downloading file from SVR Tuition...");
                request.setTitle(fileName);
                request.allowScanningByMediaScanner();
                request.setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED);
                request.setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, fileName);

                DownloadManager dm = (DownloadManager) getSystemService(Context.DOWNLOAD_SERVICE);
                if (dm != null) {
                    dm.enqueue(request);
                    Toast.makeText(MainActivity.this, "Downloading: " + fileName, Toast.LENGTH_SHORT).show();
                }
            } catch (Exception e) {
                Toast.makeText(MainActivity.this, "Download failed: " + e.getMessage(), Toast.LENGTH_LONG).show();
            }
        }
    }

    @Override
    protected void onSaveInstanceState(@NonNull Bundle outState) {
        super.onSaveInstanceState(outState);
        if (webView != null) {
            webView.saveState(outState);
        }
    }

    @Override
    protected void onRestoreInstanceState(@NonNull Bundle savedInstanceState) {
        super.onRestoreInstanceState(savedInstanceState);
        if (webView != null) {
            webView.restoreState(savedInstanceState);
        }
    }

    @Override
    protected void onPause() {
        super.onPause();
        if (webView != null) {
            webView.onPause();
        }
        CookieManager.getInstance().flush();
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (webView != null) {
            webView.onResume();
        }
    }

    @Override
    protected void onDestroy() {
        if (pendingWebPermissionRequest != null) {
            pendingWebPermissionRequest.deny();
            pendingWebPermissionRequest = null;
        }
        if (webView != null) {
            webView.loadUrl("about:blank");
            webView.stopLoading();
            webView.setWebChromeClient(null);
            webView.setWebViewClient(null);
            webView.destroy();
            webView = null;
        }
        super.onDestroy();
    }
}
