import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.os.Looper;
import android.util.Base64;
import java.io.ByteArrayOutputStream;
import java.util.regex.Pattern;

/** One short-lived app_process for the main user. No app code is loaded. */
public final class AppLabels {
    private static final Pattern UNSAFE = Pattern.compile("[\\p{Cc}\\p{Zl}\\p{Zp}\u202a-\u202e\u2066-\u2069]+");

    private static Context systemContext() throws Exception {
        Looper.prepareMainLooper();
        Class<?> thread = Class.forName("android.app.ActivityThread");
        Object current = thread.getMethod("systemMain").invoke(null);
        Context system = (Context) thread.getMethod("getSystemContext").invoke(current);
        // A standalone system context can start with the framework default locale.
        try {
            Object am = Class.forName("android.app.ActivityManager").getMethod("getService").invoke(null);
            Configuration config = (Configuration) Class.forName("android.app.IActivityManager")
                    .getMethod("getConfiguration").invoke(am);
            return system.createConfigurationContext(config);
        } catch (ReflectiveOperationException | RuntimeException ignored) {
            return system;
        }
    }

    private static void printIcons(PackageManager pm, String[] packages) {
        if (packages.length > 24) throw new IllegalArgumentException("Too many packages");
        Bitmap bitmap = Bitmap.createBitmap(72, 72, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        ByteArrayOutputStream buffer = new ByteArrayOutputStream();
        for (String pkg : packages) {
            if (!pkg.matches("[a-zA-Z0-9_.]+")) continue;
            try {
                ApplicationInfo app = pm.getApplicationInfo(pkg, 0);
                if (app.uid < 0 || app.uid >= 100000) continue;
                Drawable icon = app.loadIcon(pm);
                if (icon == null) continue;
                bitmap.eraseColor(0);
                icon.setBounds(0, 0, bitmap.getWidth(), bitmap.getHeight());
                icon.draw(canvas);
                buffer.reset();
                if (bitmap.compress(Bitmap.CompressFormat.PNG, 100, buffer)) {
                    System.out.println(pkg + "\t" + Base64.encodeToString(buffer.toByteArray(), Base64.NO_WRAP));
                }
            } catch (PackageManager.NameNotFoundException | RuntimeException ignored) {
                // Missing or incompatible resources: keep the text fallback for this row.
            }
        }
    }

    public static void main(String[] args) throws Exception {
        PackageManager pm = systemContext().getPackageManager();
        if (args.length > 0) {
            printIcons(pm, args);
            return;
        }
        for (ApplicationInfo app : pm.getInstalledApplications(0)) {
            if (app.uid < 0 || app.uid >= 100000) continue;
            try {
                String label = UNSAFE.matcher(app.loadLabel(pm)).replaceAll(" ").trim();
                if (label.isEmpty() || label.equals(app.packageName)) continue;
                int end = label.offsetByCodePoints(0, Math.min(100, label.codePointCount(0, label.length())));
                System.out.println(app.packageName + "\t" + label.substring(0, end));
            } catch (RuntimeException ignored) {
                // A package may have disappeared since enumeration.
            }
        }
    }
}
