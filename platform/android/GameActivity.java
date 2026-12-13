package cc.hanxi.pvzonline;

import android.app.NativeActivity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.util.AtomicFile;
import android.util.Log;
import android.widget.Toast;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;

public final class GameActivity extends NativeActivity {
    @Override
    public void onCreate(Bundle state) {
        // mbedTLS 接收普通文件路径，其它资源直接由 Soluna 从 APK 读取。
        AtomicFile ca = new AtomicFile(new File(getFilesDir(), "cacert.pem"));
        FileOutputStream output = null;
        try (InputStream input = getAssets().open("tls/cacert.pem")) {
            output = ca.startWrite();
            byte[] buffer = new byte[8192];
            int length;
            while ((length = input.read(buffer)) != -1) {
                output.write(buffer, 0, length);
            }
            ca.finishWrite(output);
        } catch (IOException error) {
            if (output != null) {
                ca.failWrite(output);
            }
            Log.e("PVZ", "无法写入内置 CA", error);
        }
        super.onCreate(state);
    }

    public String nativeLibraryDirectory() {
        return getApplicationInfo().nativeLibraryDir;
    }

    public void openUrl(String url) {
        runOnUiThread(() -> {
            try {
                startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)));
            } catch (ActivityNotFoundException error) {
                Toast.makeText(this, "没有可打开此链接的应用", Toast.LENGTH_SHORT).show();
            }
        });
    }
}
