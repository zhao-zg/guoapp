package com.guoapp.player

import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.view.InputDevice

internal object DeviceClassification {
    @Suppress("DEPRECATION")
    fun isTelevision(context: Context): Boolean {
        val configuration = context.resources.configuration
        val manager = context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        val mode = manager?.currentModeType ?: (configuration.uiMode and Configuration.UI_MODE_TYPE_MASK)
        val features = context.packageManager
        if (mode == Configuration.UI_MODE_TYPE_TELEVISION ||
            features.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            features.hasSystemFeature(PackageManager.FEATURE_LEANBACK_ONLY) ||
            features.hasSystemFeature(PackageManager.FEATURE_TELEVISION) ||
            features.hasSystemFeature("amazon.hardware.fire_tv")
        ) {
            return true
        }
        if (mode == Configuration.UI_MODE_TYPE_CAR ||
            mode == Configuration.UI_MODE_TYPE_WATCH ||
            mode == Configuration.UI_MODE_TYPE_VR_HEADSET ||
            configuration.touchscreen != Configuration.TOUCHSCREEN_NOTOUCH ||
            features.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN) ||
            features.hasSystemFeature(PackageManager.FEATURE_TELEPHONY) ||
            features.hasSystemFeature(PackageManager.FEATURE_SENSOR_ACCELEROMETER) ||
            features.hasSystemFeature(PackageManager.FEATURE_AUTOMOTIVE) ||
            features.hasSystemFeature(PackageManager.FEATURE_WATCH) ||
            features.hasSystemFeature(PackageManager.FEATURE_PC)
        ) {
            return false
        }
        val remoteNavigation = configuration.navigation == Configuration.NAVIGATION_DPAD ||
            InputDevice.getDeviceIds().any { id ->
                val device = InputDevice.getDevice(id)
                device != null && !device.isVirtual && device.supportsSource(InputDevice.SOURCE_DPAD)
            }
        return remoteNavigation || features.hasSystemFeature(PackageManager.FEATURE_LIVE_TV)
    }
}
