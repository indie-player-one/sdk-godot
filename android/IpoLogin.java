package com.indieplayerone;

import android.app.Activity;
import android.app.Dialog;
import android.net.Uri;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.webkit.*;
import android.widget.*;
import java.util.concurrent.atomic.AtomicReference;

/** Godot calls the static methods on its render thread. Views belong to the UI thread. */
public final class IpoLogin {
    private static final String ORIGIN = "https://indieplayerone.com";
    private static final AtomicReference<IpoLogin> current = new AtomicReference<>();
    private final Activity activity;
    private Dialog dialog;
    private WebView web;

    private IpoLogin(Activity activity) {
        this.activity = activity;
    }

    public static boolean beginLogin(Activity activity, String request) {
        if (activity == null || !request.matches("(login|register|device):[A-Z0-9]{4}-[A-Z0-9]{4}")) return false;
        String path = request.startsWith("register:") ? "/player/register#ipo-device="
                : request.startsWith("login:") ? "/player#ipo-device=" : "/oidc/device?user_code=";
        IpoLogin login = new IpoLogin(activity);
        if (!current.compareAndSet(null, login)) return false;
        activity.runOnUiThread(() -> login.show(ORIGIN + path + request.substring(request.indexOf(':') + 1)));
        return true;
    }

    public static boolean loginActive() {
        return current.get() != null;
    }

    public static void endLogin() {
        IpoLogin login = current.getAndSet(null);
        if (login != null) login.activity.runOnUiThread(login::close);
    }

    private void close() {
        current.compareAndSet(this, null);
        if (dialog != null) {
            dialog.setOnDismissListener(null);
            dialog.dismiss();
            dialog = null;
        }
        if (web != null) {
            web.stopLoading();
            if (web.getParent() instanceof ViewGroup) ((ViewGroup) web.getParent()).removeView(web);
            web.destroy();
            web = null;
            clearPlayerCookie();
        }
    }

    private static void clearPlayerCookie() {
        CookieManager.getInstance().setCookie(ORIGIN, "ipo_player=; Path=/; Max-Age=0; Secure; HttpOnly");
    }

    private static boolean allowed(Uri url) {
        return "https".equals(url.getScheme()) && ("indieplayerone.com".equals(url.getEncodedAuthority())
                || "indieplayerone.com:443".equals(url.getEncodedAuthority()));
    }

    private void show(String url) {
        if (current.get() != this || activity.isFinishing() || activity.isDestroyed()) {
            close();
            return;
        }
        try {
            dialog = new Dialog(activity, android.R.style.Theme_Material_Light_NoActionBar);
            dialog.setOnDismissListener(ignored -> close());
            LinearLayout panel = new LinearLayout(activity);
            panel.setOrientation(LinearLayout.VERTICAL);
            panel.setFitsSystemWindows(true);
            Button cancel = new Button(activity);
            cancel.setText("indieplayerone.com     ×");
            cancel.setAllCaps(false);
            cancel.setOnClickListener(ignored -> close());
            panel.addView(cancel, -1, -2);
            web = new WebView(activity);
            clearPlayerCookie();
            CookieManager.getInstance().setAcceptThirdPartyCookies(web, false);
            WebSettings settings = web.getSettings();
            settings.setAllowFileAccess(false);
            settings.setAllowContentAccess(false);
            settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
            settings.setCacheMode(WebSettings.LOAD_NO_CACHE);
            settings.setJavaScriptEnabled(true);
            web.setWebViewClient(new WebViewClient() {
                @Override public boolean shouldOverrideUrlLoading(WebView view, String target) {
                    return !allowed(Uri.parse(target));
                }
                @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                    return !allowed(request.getUrl());
                }
                @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                    return allowed(request.getUrl()) ? null : new WebResourceResponse("text/plain", "utf-8", null);
                }
                @Override public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                    if (request.isForMainFrame()) view.post(IpoLogin.this::close);
                }
            });
            panel.addView(web, new LinearLayout.LayoutParams(-1, 0, 1));
            dialog.setContentView(panel);
            Window window = dialog.getWindow();
            window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
            dialog.show();
            web.requestFocus();
            web.loadUrl(url);
        } catch (RuntimeException unavailable) {
            close();
        }
    }
}
