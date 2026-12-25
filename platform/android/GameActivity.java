package cc.hanxi.pvzonline;

import android.app.ActivityManager;
import android.app.NativeActivity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.net.Uri;
import android.os.Bundle;
import android.system.ErrnoException;
import android.system.Os;
import android.util.AtomicFile;
import android.util.Log;
import android.widget.Toast;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

public final class GameActivity extends NativeActivity {
    private String taskTitle;
    private Bitmap taskIcon;
    @Override
    public void onCreate(Bundle state) {
        // mbedTLS 接收普通文件路径，其它资源直接由 Soluna 从 APK 读取。
        File caFile = new File(getFilesDir(), "cacert.pem");
        AtomicFile ca = new AtomicFile(caFile);
        FileOutputStream output = null;
        try (InputStream input = getAssets().open("tls/cacert.pem")) {
            output = ca.startWrite();
            byte[] buffer = new byte[8192];
            int length;
            while ((length = input.read(buffer)) != -1) {
                output.write(buffer, 0, length);
            }
            ca.finishWrite(output);
            output = null;
            Os.setenv("PVZ_TLS_CA", caFile.getAbsolutePath(), true);
        } catch (IOException | ErrnoException error) {
            if (output != null) {
                ca.failWrite(output);
            }
            Log.e("PVZ", "无法写入内置 CA", error);
        }
        super.onCreate(state);
    }

    // 上游 JNI 接口传 UTF-8 字节，避免 Java modified UTF-8 改写 URL 和标题。
    public void openUrl(byte[] url) {
        runOnUiThread(() -> {
            String value = new String(url, StandardCharsets.UTF_8);
            if (value.equals("pvz-display://portrait") || value.equals("pvz-display://landscape")) {
                // 显示模式来自 Lua 存档，方向变化由 configChanges 保持当前 NativeActivity。
                setRequestedOrientation(value.endsWith("portrait")
                        ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                        : ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
                return;
            }
            try {
                startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(value)));
            } catch (ActivityNotFoundException | android.os.FileUriExposedException | SecurityException error) {
                Toast.makeText(this, "没有可打开此链接的应用", Toast.LENGTH_SHORT).show();
            }
        });
    }

    @SuppressWarnings("deprecation")
    private void updateTaskDescription() {
        setTaskDescription(new ActivityManager.TaskDescription(taskTitle, taskIcon, 0));
    }

    public void setTaskTitle(byte[] title) {
        runOnUiThread(() -> {
            taskTitle = new String(title, StandardCharsets.UTF_8);
            setTitle(taskTitle);
            updateTaskDescription();
        });
    }

    public void setTaskIcon(byte[] rgba, int width, int height) {
        runOnUiThread(() -> {
            int[] pixels = new int[width * height];
            for (int i = 0, p = 0; i < pixels.length; ++i, p += 4) {
                pixels[i] = Color.argb(rgba[p + 3] & 255, rgba[p] & 255, rgba[p + 1] & 255, rgba[p + 2] & 255);
            }
            taskIcon = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888);
            updateTaskDescription();
        });
    }
}
