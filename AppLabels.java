import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.os.Looper;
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

    public static void main(String[] args) throws Exception {
        PackageManager pm = systemContext().getPackageManager();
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
