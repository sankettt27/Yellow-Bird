package com.yellowbird.app;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.drawable.BitmapDrawable;
import android.widget.ImageView;

/** Fits the original artwork and continues its bottom edge into the lower gap. */
public class LaunchImageView extends ImageView {
    private final Paint edgePaint = new Paint(Paint.FILTER_BITMAP_FLAG);

    public LaunchImageView(Context context) {
        super(context);
        android.graphics.BitmapFactory.Options options = new android.graphics.BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        android.graphics.BitmapFactory.decodeResource(getResources(), R.drawable.splash_screen, options);
        int width = getResources().getDisplayMetrics().widthPixels;
        int height = getResources().getDisplayMetrics().heightPixels;
        options.inSampleSize = 1;
        while (options.outWidth / (options.inSampleSize * 2) >= width
                && options.outHeight / (options.inSampleSize * 2) >= height) {
            options.inSampleSize *= 2;
        }
        options.inJustDecodeBounds = false;
        options.inScaled = false;
        setImageBitmap(android.graphics.BitmapFactory.decodeResource(
            getResources(), R.drawable.splash_screen, options));
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        if (!(getDrawable() instanceof BitmapDrawable)) return;
        BitmapDrawable drawable = (BitmapDrawable) getDrawable();
        RectF bounds = new RectF(0, 0, drawable.getIntrinsicWidth(), drawable.getIntrinsicHeight());
        getImageMatrix().mapRect(bounds);
        bounds.offset(getPaddingLeft(), getPaddingTop());
        if (bounds.bottom >= getHeight()) return;
        android.graphics.Bitmap bitmap = drawable.getBitmap();
        // Repeat only the final pixel row; never resize the emblem or typography.
        Rect edge = new Rect(0, bitmap.getHeight() - 1, bitmap.getWidth(), bitmap.getHeight());
        RectF extension = new RectF(bounds.left, bounds.bottom, bounds.right, getHeight());
        canvas.drawBitmap(bitmap, edge, extension, edgePaint);
    }
}
