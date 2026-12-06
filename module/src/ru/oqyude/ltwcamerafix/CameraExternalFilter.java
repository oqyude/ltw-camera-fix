package ru.oqyude.ltwcamerafix;

import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraManager;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

import de.robv.android.xposed.IXposedHookLoadPackage;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import de.robv.android.xposed.XposedHelpers;
import de.robv.android.xposed.callbacks.XC_LoadPackage;

/**
 * Link to Windows maps LENS_FACING to an enum with FRONT/BACK only and throws
 * UnsupportedOperationException on LENS_FACING_EXTERNAL, killing the process while it
 * enumerates cameras. This hook removes EXTERNAL cameras from CameraManager.getCameraIdList()
 * for that package only.
 */
public class CameraExternalFilter implements IXposedHookLoadPackage {

    private static final String TARGET = "com.microsoft.appmanager";
    private static final String TAG = "[LTWCameraFix] ";

    @Override
    public void handleLoadPackage(XC_LoadPackage.LoadPackageParam lpparam) throws Throwable {
        if (lpparam == null || !TARGET.equals(lpparam.packageName)) {
            return;
        }
        try {
            XposedHelpers.findAndHookMethod(
                    "android.hardware.camera2.CameraManager",
                    lpparam.classLoader,
                    "getCameraIdList",
                    new XC_MethodHook() {
                        @Override
                        protected void afterHookedMethod(MethodHookParam param) {
                            Object result = param.getResult();
                            if (!(result instanceof String[])) {
                                return;
                            }
                            String[] ids = (String[]) result;
                            List<String> kept = new ArrayList<String>();
                            List<String> dropped = new ArrayList<String>();
                            for (String id : ids) {
                                try {
                                    CameraManager cm = (CameraManager) param.thisObject;
                                    CameraCharacteristics ch = cm.getCameraCharacteristics(id);
                                    Integer facing = ch.get(CameraCharacteristics.LENS_FACING);
                                    if (facing != null
                                            && facing == CameraCharacteristics.LENS_FACING_EXTERNAL) {
                                        dropped.add(id);
                                        continue;
                                    }
                                } catch (Throwable ignored) {
                                    // keep the camera if its characteristics cannot be read
                                }
                                kept.add(id);
                            }
                            if (!dropped.isEmpty()) {
                                XposedBridge.log(TAG + "dropped EXTERNAL cameras " + dropped
                                        + " from " + Arrays.toString(ids));
                            }
                            param.setResult(kept.toArray(new String[0]));
                        }
                    });
            XposedBridge.log(TAG + "hook installed for " + TARGET);
        } catch (Throwable t) {
            XposedBridge.log(TAG + "hook failed: " + t);
        }
    }
}
