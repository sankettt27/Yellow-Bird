package com.yellowbird.app;

import android.os.Bundle;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    private static boolean launchShown;
    private android.widget.ImageView launchImage;

    public void dismissLaunchImage() {
        runOnUiThread(() -> {
            if (launchImage != null) {
                ((android.view.ViewGroup) launchImage.getParent()).removeView(launchImage);
                launchImage = null;
            }
        });
    }
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(BackgroundTrackingPlugin.class);
        registerPlugin(LaunchScreenPlugin.class);
        super.onCreate(savedInstanceState);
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
