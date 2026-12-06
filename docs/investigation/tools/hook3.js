/*
 * Filter LENS_FACING_EXTERNAL cameras out of CameraManager.getCameraIdList().
 *
 * Tries several ways to read ANDROID_LENS_FACING (Frida 17 exposes the overloaded
 * CameraCharacteristics.get(Key) inconsistently across runtimes), and always keeps the
 * verified fallback id list for this device (6 and 7), so the filter works even if the
 * property read fails.
 *
 * Run: frida -U -f com.microsoft.appmanager -l hook3.js
 */
Java.perform(function () {
    var CM = Java.use('android.hardware.camera2.CameraManager');
    var CC = Java.use('android.hardware.camera2.CameraCharacteristics');
    var KEY_TYPE = 'android.hardware.camera2.CameraCharacteristics$Key';
    var FALLBACK_DROP = ['6', '7'];      // verified EXTERNAL on this device
    var key = null;
    var mode = 'fallback';

    try {
        var f = CC.class.getDeclaredField('LENS_FACING');
        f.setAccessible(true);
        key = f.get(null);
        mode = 'key';
    } catch (e) {
        console.log('[hook] no key: ' + e);
    }

    function facingOf(cm, id) {
        var ch = cm.getCameraCharacteristics(id);
        // 1) explicit overload binding
        try {
            var v = ch.get.overload(KEY_TYPE).call(ch, key);
            return v === null ? null : v.intValue();
        } catch (e1) { }
        // 2) plain call
        try {
            var v2 = ch.get(key);
            return v2 === null ? null : v2.intValue();
        } catch (e2) { }
        return null;
    }

    var orig = CM.getCameraIdList.overload();
    CM.getCameraIdList.implementation = function () {
        var ids = orig.call(this);
        var out = [], dropped = [], notes = [];
        for (var i = 0; i < ids.length; i++) {
            var id = String(ids[i]);
            var facing = null;
            if (key !== null) facing = facingOf(this, id);
            var drop = (facing === 2) || (facing === null && FALLBACK_DROP.indexOf(id) >= 0);
            if (drop) { dropped.push(id + (facing === null ? '(fallback)' : '')); continue; }
            out.push(id);
            if (facing !== null && facing !== 0 && facing !== 1) notes.push(id + '=' + facing);
        }
        console.log('[hook] ids ' + ids.join(',') + ' -> ' + out.join(',') +
                    ' | dropped: ' + (dropped.length ? dropped.join(',') : 'none') +
                    (notes.length ? ' | odd facings: ' + notes.join(',') : '') +
                    ' | mode=' + mode);
        return Java.array('java.lang.String', out);
    };
    console.log('[hook] installed, mode=' + mode + ', fallback drop=' + FALLBACK_DROP.join(','));
});
