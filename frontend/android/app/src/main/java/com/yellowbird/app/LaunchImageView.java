package com.yellowbird.app;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.drawable.BitmapDrawable;
import android.widget.ImageView;

/** Fits the artwork while allocating more room to the lower whitespace. */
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
        setScaleType(ScaleType.MATRIX);
    }

    @Override
    protected void onSizeChanged(int width, int height, int oldWidth, int oldHeight) {
        super.onSizeChanged(width, height, oldWidth, oldHeight);
        if (getDrawable() == null || width <= 0 || height <= 0) return;
        float scale = Math.min(width / (float) getDrawable().getIntrinsicWidth(),
            height / (float) getDrawable().getIntrinsicHeight());
        float imageHeight = getDrawable().getIntrinsicHeight() * scale;
        float verticalOffset = (height - imageHeight) * 0.70f;
        android.graphics.Matrix matrix = new android.graphics.Matrix();
        matrix.setScale(scale, scale);
        matrix.postTranslate((width - getDrawable().getIntrinsicWidth() * scale) / 2f, verticalOffset);
        setImageMatrix(matrix);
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
        // Fill the remaining bottom gap with white, preserving the supplied artwork.
        canvas.drawColor(android.graphics.Color.WHITE);
        super.onDraw(canvas);
    }
}
