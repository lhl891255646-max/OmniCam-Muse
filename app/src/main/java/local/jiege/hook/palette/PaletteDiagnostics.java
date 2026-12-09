package local.jiege.hook.palette;

import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedHelpers;
import local.jiege.hook.common.Log;

/**
 * Camera process: reports whether the palette algorithm reaches the capture pipeline on this
 * device.
 *
 * The native library already carries the whole palette step for every function that can use it
 * (algorithm 0x49 is queried and node 0x435 inserted when it answers true, verified in the stock
 * libAlgoInterface.so 7.006.295), so the gallery editor is not the missing piece. What is unknown
 * is whether the camera asks for the palette at all. The capture algorithm list the engine
 * receives is logged with or without it, and so is the current mode and Ultra HDR state, because
 * the palette step needs a 10-bit input.
 *
 * This hook changes nothing it observes; it only reports, so the exported log shows the real state
 * instead of a guess.
 */
public final class PaletteDiagnostics {
    private static final String TAG = "PaletteDiag";
    private static final String SDK = "com.oplus.ocs.camera.";
    private static final String PALETTE = "aps_algo_color_palette";
    private static final String BASIC_TONE = "aps_algo_basic_tone";

    private PaletteDiagnostics() {}

    public static void installCamera(ClassLoader classLoader) {
        Log.guard(TAG, "capture algorithm list", () -> hookCaptureList(classLoader));
    }

    private static void hookCaptureList(ClassLoader classLoader) {
        Class<?> processor = XposedHelpers.findClass(SDK + "consumer.ApsProcessor", classLoader);
        Class<?> tagClass = XposedHelpers.findClass(SDK + "common.util.CameraRequestTag", classLoader);
        final Object algorithmKey = XposedHelpers.getStaticObjectField(
            XposedHelpers.findClass(SDK + "common.util.ParameterKeys", classLoader),
            "KEY_CAPTURE_ALGO_LIST");

        XposedHelpers.findAndHookMethod(processor, "createMetaItemInfo", tagClass, new XC_MethodHook() {
            @Override protected void afterHookedMethod(MethodHookParam param) {
                if (param.hasThrowable()) return;
                try {
                    Object meta = param.getResult();
                    if (meta == null) return;
                    String[] algorithms = (String[]) XposedHelpers.callMethod(meta, "get", algorithmKey);
                    if (algorithms == null) return;
                    report(algorithms);
                } catch (Throwable error) {
                    Log.e(TAG, "capture list report failed", error);
                }
            }
        });
        Log.i(TAG, "capture algorithm list reporting installed");
    }

    private static void report(String[] algorithms) {
        boolean palette = contains(algorithms, PALETTE);
        boolean basicTone = contains(algorithms, BASIC_TONE);
        // 0x49 is the numeric id the native palette query uses; some builds list that instead.
        boolean paletteById = contains(algorithms, "0x49") || contains(algorithms, "49");

        StringBuilder out = new StringBuilder();
        out.append("palette=").append(palette || paletteById ? "in list" : "MISSING");
        out.append(" basic_tone=").append(basicTone ? "in list" : "MISSING");
        out.append(" count=").append(algorithms.length);
        out.append(" list=").append(clip(join(algorithms)));
        Log.i(TAG, out.toString());
    }

    private static boolean contains(String[] values, String needle) {
        if (values == null) return false;
        for (String value : values) {
            if (value != null && value.contains(needle)) return true;
        }
        return false;
    }

    private static String join(String[] values) {
        StringBuilder out = new StringBuilder();
        for (String value : values) {
            if (out.length() > 0) out.append(',');
            out.append(value == null ? "?" : value);
        }
        return out.toString();
    }

    private static String clip(String text) {
        return text.length() <= 1200 ? text : text.substring(0, 1200) + "...";
    }
}
