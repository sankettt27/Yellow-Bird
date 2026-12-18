package com.yellowbird.app;

import android.os.Bundle;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    private static boolean launchShown;
    private android.widget.ImageView launchImage;
    private boolean dismissingLaunch;

    private void enterFullscreen() {
        androidx.core.view.WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        androidx.core.view.WindowInsetsControllerCompat controller =
            androidx.core.view.WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        controller.setSystemBarsBehavior(
            androidx.core.view.WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
        controller.hide(androidx.core.view.WindowInsetsCompat.Type.systemBars());
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) enterFullscreen();
    }

    public void dismissLaunchImage() {
        runOnUiThread(() -> {
            if (launchImage != null && !dismissingLaunch) {
                dismissingLaunch = true;
                final android.widget.ImageView image = launchImage;
                image.animate().alpha(0f).setDuration(250)
                    .withEndAction(() -> {
                        if (image.getParent() instanceof android.view.ViewGroup) {
                            ((android.view.ViewGroup) image.getParent()).removeView(image);
                        }
                        launchImage = null;
                    }).start();
            }
        });
    }
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(LaunchScreenPlugin.class);
        super.onCreate(savedInstanceState);
        enterFullscreen();
        if (!launchShown) {
            launchShown = true;
            launchImage = new android.widget.ImageView(this);
            launchImage.setBackgroundColor(android.graphics.Color.WHITE);
            launchImage.setImageResource(R.drawable.splash_screen);
            launchImage.setScaleType(android.widget.ImageView.ScaleType.FIT_CENTER);
            addContentView(launchImage, new android.view.ViewGroup.LayoutParams(-1, -1));
        }
    }
}
